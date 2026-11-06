// ADB helpers on top of our flutter_adb copy: one-shot commands, file copy with the sync protocol and a streamed
// install. Carried over from the Phase 0 spike (phase0-adb/lib/tvadb.dart), where they were measured on the TV.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:flutter_adb/adb_connection.dart';
import 'package:flutter_adb/adb_protocol.dart';
import 'package:flutter_adb/adb_stream.dart';

/// Largest payload one WRTE may carry on this connection.
int chunkSize(AdbConnection c) => min(AdbProtocol.CONNECT_MAXDATA, c.maxData ?? AdbProtocol.CONNECT_MAXDATA);

/// Collects everything a stream sends until the TV closes it.
Future<Uint8List> readAll(AdbStream s) {
  final out = BytesBuilder(copy: false);
  final done = Completer<Uint8List>();
  s.onPayload.listen(out.add, onDone: () => done.complete(out.takeBytes()));
  return done.future;
}

/// Runs a command with `exec:` (no terminal, so binary-safe and no \r\n) and returns its output.
Future<String> run(AdbConnection c, String command) async {
  final s = await c.open('exec:$command');
  return utf8.decode(await readAll(s), allowMalformed: true);
}

Future<void> writeAll(AdbConnection c, AdbStream s, Uint8List data) async {
  final n = chunkSize(c);
  for (var i = 0; i < data.length; i += n) {
    final ok = await s.write(Uint8List.sublistView(data, i, min(i + n, data.length)), false);
    if (!ok) throw Exception('the TV closed the stream after ${i ~/ 1024} KB');
  }
}

Uint8List _syncHeader(String id, int value) {
  final b = ByteData(8);
  for (var i = 0; i < 4; i++) {
    b.setUint8(i, id.codeUnitAt(i));
  }
  b.setUint32(4, value, Endian.little);
  return b.buffer.asUint8List();
}

/// Copies a file to the TV with adb's sync protocol (SEND, DATA, DONE), the same thing `adb push` does.
Future<void> push(AdbConnection c, Uint8List data, String remote, {int mode = 420}) async {
  final s = await c.open('sync:');
  final reply = BytesBuilder(copy: false);
  final replyDone = Completer<void>();
  final sub = s.onPayload.listen(
    (p) {
      reply.add(p);
      if (reply.length >= 8 && !replyDone.isCompleted) replyDone.complete();
    },
    onDone: () {
      if (!replyDone.isCompleted) replyDone.complete();
    },
  );
  final spec = utf8.encode('$remote,${0x8000 | mode}');
  final out = BytesBuilder(copy: false)
    ..add(_syncHeader('SEND', spec.length))
    ..add(spec);
  const dataMax = 64 * 1024;
  for (var i = 0; i < data.length; i += dataMax) {
    final end = min(i + dataMax, data.length);
    out
      ..add(_syncHeader('DATA', end - i))
      ..add(Uint8List.sublistView(data, i, end));
  }
  out.add(_syncHeader('DONE', DateTime.now().millisecondsSinceEpoch ~/ 1000));
  await writeAll(c, s, out.takeBytes());
  await replyDone.future.timeout(const Duration(seconds: 60));
  final r = reply.takeBytes();
  final id = r.length >= 4 ? String.fromCharCodes(r.sublist(0, 4)) : '(nothing)';
  if (id != 'OKAY') {
    final msg = r.length > 8 ? utf8.decode(r.sublist(8), allowMalformed: true) : '';
    throw Exception('push of $remote failed: $id $msg');
  }
  await s.write(_syncHeader('QUIT', 0), true);
  await sub.cancel();
}

/// Installs an APK by streaming it into `cmd package install -S`, with no copy left on the TV.
Future<String> streamInstall(AdbConnection c, Uint8List apk, {String flags = '-r'}) async {
  final s = await c.open('exec:cmd package install $flags -S ${apk.length}');
  final answer = readAll(s);
  await writeAll(c, s, apk);
  return utf8.decode(await answer.timeout(const Duration(minutes: 3)), allowMalformed: true).trim();
}

/// The fingerprint the TV shows under "Allow USB debugging?": MD5 of the 524-byte public key, as colon-separated hex.
String keyFingerprint(Uint8List rawAdbPublicKey) =>
    md5.convert(rawAdbPublicKey).bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(':');
