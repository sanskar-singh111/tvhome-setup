// Waiting for Allow on the TV. A phone log (17 and 18 Nov) showed the wait ending 4 and 13 s in, the link closed
// ("link: idle", then "link: unreachable") and the app back on Find TV: Back at the bottom left had been tapped. Going
// back closes the connection the TV is asking about, so Allow there approves nothing. The rules tested here: one tap
// on Back while the TV asks only asks first, the wait carries on (and Allow still lands) meanwhile, and only Stop
// waiting closes the connection.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_adb/adb_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart' show shippedThemes, loadShippedTheme;
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'core_test.dart' show deviceDump;

/// A TV showing "Allow USB debugging?" until [allow] or [deny]; closing the link from the app ends the wait.
class AskingLink extends TvLink {
  AskingLink(super.host, super.port, super.crypto);
  final _states = StreamController<LinkState>.broadcast();
  final _answer = Completer<bool>();
  LinkState _now = LinkState.idle;
  bool closed = false;

  void _set(LinkState s) {
    _now = s;
    if (!_states.isClosed) _states.add(s);
  }

  @override
  Stream<LinkState> get states => _states.stream;
  @override
  LinkState get state => _now;
  @override
  bool get isOpen => _now == LinkState.connected;
  @override
  bool get encrypted => false;

  @override
  Future<bool> open({Duration within = TvLink.approvalWindow}) async {
    _set(LinkState.connecting);
    _set(LinkState.awaitingAllow);
    final ok = await _answer.future;
    if (ok) {
      _set(LinkState.connected);
    } else if (_now == LinkState.awaitingAllow) {
      _set(LinkState.refused);
    } else {
      _set(LinkState.unreachable);
    }
    return ok;
  }

  void allow() => _answer.complete(true);
  void deny() => _answer.complete(false);

  @override
  Future<void> close() async {
    closed = true;
    _set(LinkState.idle);
    if (!_answer.isCompleted) _answer.complete(false);
    await Future<void>.delayed(Duration.zero);
    await _states.close();
  }

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    if (command.contains('@@props')) return deviceDump(home: 'com.google.android.tvlauncher/.MainActivity');
    if (command == Playback.command) {
      return '@@front\n  mCurrentFocus=Window{1 u0 com.google.android.tvlauncher/.MainActivity}\n'
          '@@media\n  Sessions Stack - have 0 sessions:\n@@tvinput\n  sessionStateMap:\n  mCallbacks:\n';
    }
    return '';
  }

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) async => Uint8List(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<ThemePack> themes;
  setUpAll(() async => themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)]);

  /// Connects to a TV that is now asking; the connect future ends once the wait does.
  Future<(SetupController, AskingLink, Future<void>)> waiting() async {
    final links = <AskingLink>[];
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-allow'),
      secrets: MemorySecretStore(),
      launcher: LauncherInfo.current,
      launcherApk: Uint8List(1),
      themes: themes,
      openLink: (host, port, AdbCrypto crypto) => AskingLink(host, port, crypto)..also(links.add),
    );
    final c = SetupController(env);
    final connecting = c.connect(const FoundTv(host: '192.168.1.50', port: 5555, name: 'TV', by: FoundBy.typed));
    for (var i = 0; i < 20 && (links.isEmpty || c.linkState != LinkState.awaitingAllow); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(c.step, SetupStep.allow);
    expect(c.linkState, LinkState.awaitingAllow);
    return (c, links.single, connecting);
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('Back while the TV asks only asks first; Allow still lands', () async {
    final (c, link, connecting) = await waiting();
    await c.backFromAllow();
    await settle();
    expect(c.confirmingStop, isTrue);
    expect(link.closed, isFalse);
    expect(c.step, SetupStep.allow);
    expect(c.linkState, LinkState.awaitingAllow);

    link.allow();
    await connecting;
    expect(c.step, SetupStep.modelCheck);
    expect(c.confirmingStop, isFalse);
    expect(c.log.lines.where((l) => l.contains('step: Find TV')), isEmpty);
  });

  test('a second Back tap does not stop the wait either', () async {
    final (c, link, _) = await waiting();
    await c.backFromAllow();
    await c.backFromAllow();
    await settle();
    expect(link.closed, isFalse);
    expect(c.step, SetupStep.allow);
  });

  test('Keep waiting goes on waiting', () async {
    final (c, link, connecting) = await waiting();
    await c.backFromAllow();
    c.keepWaiting();
    expect(c.confirmingStop, isFalse);
    expect(link.closed, isFalse);
    link.allow();
    await connecting;
    expect(c.step, SetupStep.modelCheck);
  });

  test('Stop waiting closes the connection and goes back to Find TV, saying why in the log', () async {
    final (c, link, connecting) = await waiting();
    await c.backFromAllow();
    await c.stopWaiting();
    await connecting;
    expect(link.closed, isTrue);
    expect(c.step, SetupStep.findTv);
    expect(c.confirmingStop, isFalse);
    expect(c.log.lines.any((l) => l.endsWith('link: closed by Back on Allow on TV')), isTrue);
  });

  test('once the TV said no, Back goes straight back', () async {
    final (c, link, connecting) = await waiting();
    link.deny();
    await connecting;
    await settle();
    expect(c.linkState, LinkState.refused);
    await c.backFromAllow();
    expect(c.confirmingStop, isFalse);
    expect(c.step, SetupStep.findTv);
  });

  test('a question asked on Back clears when the TV answers', () async {
    final (c, link, connecting) = await waiting();
    await c.backFromAllow();
    link.deny();
    await connecting;
    await settle();
    expect(c.confirmingStop, isFalse);
    expect(c.step, SetupStep.allow);
  });

  test('Ask again while the TV is asking starts nothing', () async {
    final (c, link, connecting) = await waiting();
    await c.askAgain();
    await settle();
    expect(link.closed, isFalse);
    expect(c.linkState, LinkState.awaitingAllow);
    link.allow();
    await connecting;
    expect(c.step, SetupStep.modelCheck);
  });

  test('once the TV said no, Ask again opens one new question', () async {
    final (c, link, connecting) = await waiting();
    link.deny();
    await connecting;
    await settle();
    unawaited(c.askAgain());
    await settle();
    expect(link.closed, isTrue);
    expect(c.linkState, LinkState.awaitingAllow);
  });
}

extension<T> on T {
  T also(void Function(T) f) {
    f(this);
    return this;
  }
}
