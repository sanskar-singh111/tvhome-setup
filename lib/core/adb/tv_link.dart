// The one connection to the TV.
//
// Phase 0 found that the TV shows one "Allow USB debugging?" prompt at a time: a dropped-and-retried connection makes
// Allow approve a connection that's already gone. So TvLink makes exactly one attempt and keeps that socket open for
// [approvalWindow] while it waits for Allow, and the same connection is used for everything afterwards.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_adb/adb_connection.dart';
import 'package:flutter_adb/adb_crypto.dart';

import '../tv_shell.dart';
import 'tv_adb.dart' as adb;

enum LinkState {
  idle,
  connecting,
  awaitingAllow,
  connected,

  /// Nothing answered at that address and port.
  unreachable,

  /// The TV showed the prompt and the connection closed: Deny was pressed, or the prompt was dismissed.
  refused,
  timedOut,
  lost,
}

class TvLink implements TvShell {
  TvLink(this.host, this.port, this.crypto);

  final String host;
  final int port;
  final AdbCrypto crypto;

  /// How long one attempt waits for someone to press Allow on the TV. At least two minutes (Phase 0).
  static const approvalWindow = Duration(minutes: 3);

  AdbConnection? _c;
  final _state = StreamController<LinkState>.broadcast();
  LinkState _now = LinkState.idle;

  Stream<LinkState> get states => _state.stream;
  LinkState get state => _now;
  bool get isOpen => _now == LinkState.connected;
  bool get encrypted => _c?.tlsEnabled ?? false;

  String get fingerprint => adb.keyFingerprint(crypto.getRawAdbPublicKey());

  void _set(LinkState s) {
    _now = s;
    if (!_state.isClosed) _state.add(s);
  }

  /// One attempt. Resolves true once the TV accepts this key (at once if it already trusts it, or when Allow is
  /// pressed), false if the TV refuses, the window runs out, or the TV can't be reached.
  Future<bool> open() async {
    if (_c != null) return isOpen;
    _set(LinkState.connecting);
    final c = AdbConnection(host, port, crypto);
    _c = c;
    final awaiting = c.onAwaitingApproval.listen((_) => _set(LinkState.awaitingAllow));
    final ok = await c.connect().timeout(
      approvalWindow,
      onTimeout: () {
        _set(LinkState.timedOut);
        return false;
      },
    );
    await awaiting.cancel();
    if (ok) {
      _set(LinkState.connected);
      c.onConnectionChanged.listen((up) {
        if (!up && _now == LinkState.connected) _set(LinkState.lost);
      });
      return true;
    }
    if (_now == LinkState.awaitingAllow) {
      _set(LinkState.refused);
    } else if (_now != LinkState.timedOut) {
      _set(LinkState.unreachable);
    }
    await c.disconnect();
    _c = null;
    return false;
  }

  AdbConnection get _open {
    final c = _c;
    if (c == null || !isOpen) throw StateError('Not connected to the TV');
    return c;
  }

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) =>
      adb.run(_open, command).timeout(timeout);

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) =>
      adb.runBytes(_open, command).timeout(timeout);

  @override
  Future<void> push(Uint8List data, String remote) => adb.push(_open, data, remote);

  @override
  Future<Uint8List> pull(String remote) => adb.pull(_open, remote);

  @override
  Future<String> install(Uint8List apk) => adb.streamInstall(_open, apk);

  Future<void> close() async {
    final c = _c;
    _c = null;
    // Idle first, so the socket closing below isn't reported as a lost connection.
    _set(LinkState.idle);
    if (c != null) await c.disconnect();
    await _state.close();
  }
}
