// The one connection to the TV.
//
// Phase 0 found that the TV shows one "Allow USB debugging?" prompt at a time: a dropped-and-retried connection makes
// Allow approve a connection that's already gone. So TvLink makes exactly one attempt and keeps that socket open for
// [approvalWindow] while it waits for Allow, and the same connection is used for everything afterwards.
//
// While connected and quiet, it sends one tiny command every [keepAliveEvery]. Some networks forget a TCP connection
// that carries nothing for a while (the Android emulator's Wi-Fi does after about 20 s, while the person reads Review
// changes); the next command then never gets an answer. The keepalive keeps such a path open, and finds a dead one
// before a step needs it.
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

  /// A quiet connection gets a keepalive this often.
  static const keepAliveEvery = Duration(seconds: 10);

  /// Set to false before [open] to only try whether the TV already trusts this key: nothing ever shows on a TV that
  /// doesn't, and [needsAllow] is true afterwards. Looking for a saved TV uses this, so no other TV is asked anything.
  bool mayAsk = true;

  /// The TV answered, but doesn't trust this key (only known after an [open] with [mayAsk] false).
  bool needsAllow = false;

  Timer? _keepAlive;
  DateTime _lastUse = DateTime.now();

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
  ///
  /// [within] shortens the wait: a reconnect to a TV that already trusts this key needs no Allow, so it gives up
  /// sooner and is tried again. If the TV does ask for Allow by then, the attempt waits the whole [approvalWindow]
  /// instead: cutting it off would leave a question on the TV that answers nothing.
  Future<bool> open({Duration within = approvalWindow}) async {
    if (_c != null) return isOpen;
    _set(LinkState.connecting);
    final c = AdbConnection(host, port, crypto, askApproval: mayAsk);
    _c = c;
    final awaiting = c.onAwaitingApproval.listen((_) => _set(LinkState.awaitingAllow));
    final answer = Completer<bool>();
    void end(bool ok) {
      if (!answer.isCompleted) answer.complete(ok);
    }

    void giveUp() {
      if (answer.isCompleted) return;
      _set(LinkState.timedOut);
      end(false);
    }

    late Timer deadline;
    deadline = Timer(within, () {
      if (_now != LinkState.awaitingAllow || within >= approvalWindow) return giveUp();
      deadline = Timer(approvalWindow - within, giveUp);
    });
    unawaited(c.connect().then(end, onError: (_) => end(false)));
    final ok = await answer.future;
    deadline.cancel();
    await awaiting.cancel();
    if (ok) {
      _set(LinkState.connected);
      c.onConnectionChanged.listen((up) {
        if (!up && _now == LinkState.connected) _set(LinkState.lost);
      });
      _lastUse = DateTime.now();
      _keepAlive = Timer.periodic(keepAliveEvery, (_) => _ping());
      return true;
    }
    needsAllow = c.needsApproval;
    if (_now == LinkState.awaitingAllow || needsAllow) {
      _set(LinkState.refused);
    } else if (_now != LinkState.timedOut) {
      _set(LinkState.unreachable);
    }
    await _disconnect(c);
    _c = null;
    return false;
  }

  AdbConnection get _open {
    final c = _c;
    if (c == null || !isOpen) throw const LinkDropped('not connected to the TV');
    _lastUse = DateTime.now();
    return c;
  }

  bool _pinging = false;

  /// One `true` on the TV when nothing else went over the connection for [keepAliveEvery]. No answer in 10 s means
  /// the connection is gone: it's reported lost now, not when the next step needs it.
  Future<void> _ping() async {
    if (_pinging || !isOpen || DateTime.now().difference(_lastUse) < keepAliveEvery) return;
    _pinging = true;
    try {
      await run('true', timeout: const Duration(seconds: 10));
    } catch (_) {
      if (_now == LinkState.connected) _set(LinkState.lost);
      _keepAlive?.cancel();
    } finally {
      _pinging = false;
    }
  }

  /// Every command goes through here: an answer is only returned when the connection was still up once it had all
  /// arrived. A stream that ends because the connection went (or was closed) gives [LinkDropped], never a part.
  Future<T> _whole<T>(Future<T> Function(AdbConnection c) f, Duration? timeout) async {
    final c = _open;
    try {
      final work = f(c);
      final r = await (timeout == null ? work : work.timeout(timeout));
      if (!isOpen) throw const LinkDropped();
      return r;
    } on LinkDropped {
      rethrow;
    } catch (e) {
      if (!isOpen) throw LinkDropped('$e');
      rethrow;
    }
  }

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) =>
      _whole((c) => adb.run(c, command), timeout);

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) =>
      _whole((c) => adb.runBytes(c, command), timeout);

  @override
  Future<void> push(Uint8List data, String remote) => _whole((c) => adb.push(c, data, remote), null);

  @override
  Future<Uint8List> pull(String remote) => _whole((c) => adb.pull(c, remote), null);

  @override
  Future<String> install(Uint8List apk) => _whole((c) => adb.streamInstall(c, apk), null);

  Future<void> close() async {
    _keepAlive?.cancel();
    final c = _c;
    _c = null;
    // Idle first, so the socket closing below isn't reported as a lost connection.
    _set(LinkState.idle);
    if (c != null) await _disconnect(c);
    await _state.close();
  }

  /// Closing never waits on a TV that has gone: a dead socket is dropped after a moment.
  static Future<void> _disconnect(AdbConnection c) =>
      c.disconnect().timeout(const Duration(seconds: 2), onTimeout: () => true).then((_) {}, onError: (_) {});

  /// Back from the background: the phone may have dropped the connection while the app was paused, and nothing has
  /// gone over it since. Checks now rather than at the next keepalive; a dead one is reported lost.
  Future<void> checkNow() async {
    if (!isOpen || _pinging) return;
    _lastUse = DateTime.fromMillisecondsSinceEpoch(0);
    await _ping();
  }
}
