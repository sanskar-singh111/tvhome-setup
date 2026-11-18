// The connection to the TV dropping while the app counts what is on it, or while setup takes its backup. Found on a
// real phone: Continue tapped again while a slow count ran started a count per tap, and when the connection closed
// each one took the part of the listing that had arrived (133, 44, ... 12 of 315 pictures) and entered Review changes.
//
// The rules tested here: a count is whole or not used; a step is never entered twice at once; a drop part way
// reconnects and counts again from the start; going Back meanwhile stops the count without moving on; the backup
// checks the full list before setup goes on.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_adb/adb_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart' show shippedThemes, loadShippedTheme;
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'core_test.dart' show deviceDump;

/// How the next listings end.
enum Cut {
  /// The text stops part way and the connection still looks up (the end marker never arrives).
  partial,

  /// The connection goes: the answer never completes.
  dropped,
}

/// One TV, shared by every connection the app opens to it.
class ScriptedTv {
  ScriptedTv({required this.home, this.launcherInstalled = false});
  final String home;
  final bool launcherInstalled;

  /// Folder on the TV to its files (name to contents).
  final folders = <String, Map<String, Uint8List>>{};

  /// What happens to the next listings, in order; once empty, listings arrive whole.
  final cuts = <Cut>[];

  /// While set, a listing waits for it before answering (to go Back meanwhile).
  Completer<void>? hold;

  int opens = 0;
  final listings = <String>[];

  /// The next this many connection attempts fail (the TV is off or away).
  int unreachable = 0;

  /// The next this many connection attempts get no answer at all, until the attempt's time runs out.
  int silent = 0;

  /// While set, the next attempt shows Allow on the TV and waits for it.
  Completer<bool>? asks;

  /// The phone closed the connection while the app was in the background; nothing has noticed yet.
  bool droppedQuietly = false;

  /// The connection each attempt made, newest last.
  final links = <DropLink>[];

  void addFiles(String dir, Iterable<String> names) =>
      (folders[dir] ??= {}).addAll({for (final n in names) n: Uint8List.fromList(utf8.encode('picture $n'))});

  String listing(String dir) {
    final files = folders[dir];
    if (files == null) return '@end unreadable\n';
    return [
      'LISTED',
      for (final e in files.entries) '${md5.convert(e.value)}  ./${e.key}',
      '@end ${files.length}',
      '',
    ].join('\n');
  }
}

class DropLink extends TvLink {
  DropLink(this.tv, super.host, super.port, super.crypto);
  final ScriptedTv tv;
  final _states = StreamController<LinkState>.broadcast();
  LinkState _now = LinkState.idle;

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
    tv.opens++;
    tv.links.add(this);
    final asks = tv.asks;
    if (asks != null) {
      tv.asks = null;
      _set(LinkState.awaitingAllow);
      if (!await asks.future) {
        _set(LinkState.refused);
        return false;
      }
      _set(LinkState.connected);
      return true;
    }
    if (tv.silent > 0) {
      tv.silent--;
      _set(LinkState.connecting);
      await Future<void>.delayed(within);
      _set(LinkState.timedOut);
      return false;
    }
    if (tv.unreachable > 0) {
      tv.unreachable--;
      _set(LinkState.unreachable);
      return false;
    }
    _set(LinkState.connected);
    return true;
  }

  /// The network drops the connection (the keepalive finds it gone).
  void drop() => _set(LinkState.lost);

  @override
  Future<void> checkNow() async {
    if (isOpen && tv.droppedQuietly) {
      tv.droppedQuietly = false;
      _set(LinkState.lost);
    }
  }

  @override
  Future<void> close() async {
    _set(LinkState.idle);
    await _states.close();
  }

  void _check() {
    if (!isOpen) throw const LinkDropped('not connected');
  }

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    _check();
    if (command.contains('echo LISTED')) {
      final dir = RegExp(r'cd (\S+)').firstMatch(command)![1]!;
      tv.listings.add(dir);
      final hold = tv.hold;
      if (hold != null) await hold.future;
      _check();
      final whole = tv.listing(dir);
      if (tv.cuts.isEmpty) return whole;
      switch (tv.cuts.removeAt(0)) {
        case Cut.partial:
          return whole.substring(0, whole.length ~/ 3);
        case Cut.dropped:
          _set(LinkState.lost);
          throw const LinkDropped();
      }
    }
    if (command.contains('@@props')) {
      return deviceDump(home: tv.home, launcherLine: tv.launcherInstalled ? '    versionName=2.5' : '');
    }
    if (command == Playback.command) {
      return '@@front\n  mCurrentFocus=Window{1 u0 com.google.android.tvlauncher/.MainActivity}\n'
          '@@media\n  Sessions Stack - have 0 sessions:\n@@tvinput\n  sessionStateMap:\n  mCallbacks:\n';
    }
    return '';
  }

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    _check();
    return Uint8List(0);
  }

  @override
  Future<void> push(Uint8List data, String remote) async => _check();

  @override
  Future<Uint8List> pull(String remote) async {
    _check();
    final name = remote.substring(Backup.themeRemoteDir.length + 1);
    return tv.folders[LauncherInfo.current.themeDir]![name]!;
  }

  @override
  Future<String> install(Uint8List apk) async => 'Success';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const gathin = 'com.gathin.tvhome';
  late List<ThemePack> themes;
  setUpAll(() async => themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)]);

  Future<(SetupController, ScriptedTv)> atModelCheck(ScriptedTv tv) async {
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-drop'),
      secrets: MemorySecretStore(),
      launcher: LauncherInfo.current,
      launcherApk: Uint8List(1),
      themes: themes,
      openLink: (host, port, AdbCrypto crypto) => DropLink(tv, host, port, crypto),
    );
    final c = SetupController(env);
    await c.connect(const FoundTv(host: '192.168.1.50', port: 5555, name: 'TV', by: FoundBy.typed));
    expect(c.step, SetupStep.modelCheck);
    expect(c.canContinueFromModel, isTrue);
    return (c, tv);
  }

  /// A TV whose Home is the older launcher, with [n] pictures in its theme.
  ScriptedTv gathinTv(int n) =>
      ScriptedTv(home: '$gathin/.MainActivity')
        ..addFiles(Installer.themeDirOf(gathin), [for (var i = 0; i < n; i++) 'logos/app$i.png']);

  int stepEntries(SetupController c, String label) => c.log.lines.where((l) => l.endsWith('step: $label')).length;

  test('a listing without its end marker is never used as a partial count', () {
    final tv = gathinTv(315);
    final whole = tv.listing(Installer.themeDirOf(gathin));
    expect(Installer.parseSums(whole, 'd')!.length, 315);
    expect(() => Installer.parseSums(whole.substring(0, 2000), 'd'), throwsA(isA<IncompleteListing>()));
    final fewer = whole.replaceFirst(RegExp(r'^[0-9a-f]{32}  \./logos/app7\.png\n', multiLine: true), '');
    expect(() => Installer.parseSums(fewer, 'd'), throwsA(isA<IncompleteListing>()));
    expect(Installer.parseSums('@end unreadable\n', 'd'), isNull);
    expect(() => Installer.parseSums('', 'd'), throwsA(isA<IncompleteListing>()));
  });

  test('a count cut off part way reconnects and counts again from the start', () async {
    final (c, tv) = await atModelCheck(gathinTv(315));
    tv.cuts.add(Cut.partial);
    await c.goReview();
    expect(c.step, SetupStep.review);
    expect(c.existingPictures!.count, 315);
    expect(tv.opens, 2);
    expect(c.log.lines.where((l) => l.contains('counting again from the start')), hasLength(1));
    expect(c.log.lines.where((l) => l.contains('pictures of its own')), [endsWith('315 pictures of its own')]);
  });

  test('a connection that drops mid-count is opened again, and the count starts over', () async {
    final (c, tv) = await atModelCheck(gathinTv(315));
    tv.cuts.addAll([Cut.dropped, Cut.dropped]);
    await c.goReview();
    expect(c.step, SetupStep.review);
    expect(c.existingPictures!.count, 315);
    expect(tv.opens, 3);
    expect(c.failure, isNull);
  });

  test('when it keeps dropping, it stays on Model check and says so, with no count', () async {
    final (c, tv) = await atModelCheck(gathinTv(315));
    tv.cuts.addAll(List.filled(SetupController.countAttempts, Cut.dropped));
    await c.goReview();
    expect(c.step, SetupStep.modelCheck);
    expect(c.existingPictures, isNull);
    expect(c.plan, isEmpty);
    expect(c.checkError, contains('dropped while counting'));
    expect(stepEntries(c, 'Review changes'), 0);
    expect(c.preparingReview, isFalse);
  });

  test('Continue tapped again and again while counting counts once and enters Review changes once', () async {
    final (c, tv) = await atModelCheck(gathinTv(315));
    tv.hold = Completer();
    final taps = [for (var i = 0; i < 11; i++) c.goReview()];
    expect(c.preparingReview, isTrue);
    tv.hold!.complete();
    tv.hold = null;
    await Future.wait(taps);
    expect(stepEntries(c, 'Review changes'), 1);
    expect(tv.listings.where((d) => d == Installer.themeDirOf(gathin)), hasLength(1));
    expect(c.existingPictures!.count, 315);
  });

  test('going Back while it counts stops the count and stays on Find TV', () async {
    final (c, tv) = await atModelCheck(gathinTv(315));
    tv.hold = Completer();
    final counting = c.goReview();
    await pumpEventQueue();
    await c.backToFind();
    tv.hold!.complete();
    await counting;
    expect(c.step, SetupStep.findTv);
    expect(stepEntries(c, 'Review changes'), 0);
    expect(c.existingPictures, isNull);
    expect(tv.opens, 1, reason: 'no reconnect after the person went Back');
  });

  test('a connect tapped twice makes one attempt (one Allow prompt on the TV)', () async {
    final tv = gathinTv(3);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-drop'),
      secrets: MemorySecretStore(),
      launcher: LauncherInfo.current,
      launcherApk: Uint8List(1),
      themes: themes,
      openLink: (host, port, AdbCrypto crypto) => DropLink(tv, host, port, crypto),
    );
    final c = SetupController(env);
    const t = FoundTv(host: '192.168.1.50', port: 5555, name: 'TV', by: FoundBy.typed);
    await Future.wait([c.connect(t), c.connect(t)]);
    expect(tv.opens, 1);
    expect(stepEntries(c, 'Allow on TV'), 1);
  });

  test('the backup starts again after a drop, and setup goes on only with the full list checked', () async {
    final tv = ScriptedTv(home: 'com.google.android.tvlauncher/.MainActivity', launcherInstalled: true)
      ..addFiles(LauncherInfo.current.themeDir, [for (var i = 0; i < 40; i++) 'watchlist/w$i.jpg']);
    final (c, _) = await atModelCheck(tv);
    await c.goReview();
    expect(c.step, SetupStep.review);
    c.plan = c.plan.where((p) => p.id == 'backup').toList();
    tv.cuts.addAll([Cut.dropped, Cut.partial]);
    await c.makeChanges();
    expect(c.failure, isNull);
    expect(c.step, SetupStep.done);
    expect(c.log.lines.where((l) => l.contains('backup: the connection dropped')), hasLength(2));
    expect(c.log.lines.where((l) => l.contains('backup: saved 40 theme files')), hasLength(1));
  });

  test('the backup gives up after repeated drops, and setup stops there', () async {
    final tv = ScriptedTv(home: 'com.google.android.tvlauncher/.MainActivity', launcherInstalled: true)
      ..addFiles(LauncherInfo.current.themeDir, [for (var i = 0; i < 40; i++) 'watchlist/w$i.jpg']);
    final (c, _) = await atModelCheck(tv);
    await c.goReview();
    tv.cuts.addAll(List.filled(SetupController.countAttempts, Cut.dropped));
    await c.makeChanges();
    expect(c.step, SetupStep.installing);
    expect(c.failure, isNotNull);
    expect(c.progress['backup'], TaskStatus.failed);
    expect(c.log.lines.where((l) => l.contains('backup: saved')), isEmpty);
  });

  group('quiet reconnect before any change', () {
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await pumpEventQueue();
      }
    }

    test('on Model check a lost connection is opened again, and the step stays', () async {
      final (c, tv) = await atModelCheck(gathinTv(315));
      tv.links.last.drop();
      await settle();
      expect(c.step, SetupStep.modelCheck);
      expect(c.connected, isTrue);
      expect(tv.opens, 2);
      expect(c.failure, isNull);
      expect(c.reconnectError, isNull);
      await c.goReview();
      expect(c.step, SetupStep.review);
      expect(c.existingPictures!.count, 315);
    });

    test('on Review changes it is opened again too, keeping the plan', () async {
      final (c, tv) = await atModelCheck(gathinTv(315));
      await c.goReview();
      final plan = c.plan.map((p) => p.id).toList();
      tv.links.last.drop();
      await settle();
      expect(c.step, SetupStep.review);
      expect(c.connected, isTrue);
      expect(c.plan.map((p) => p.id), plan);
      expect(c.log.lines.where((l) => l.endsWith('link: reconnected')), hasLength(1));
    });

    test('when it can\'t reconnect, the step stays with Try again, and Try again connects', () async {
      final (c, tv) = await atModelCheck(gathinTv(315));
      await c.goReview();
      tv.unreachable = SetupController.reconnectAttempts;
      tv.links.last.drop();
      await settle();
      expect(c.step, SetupStep.review);
      expect(c.connected, isFalse);
      expect(c.reconnectError, "Couldn't reach the TV.");
      await c.reconnectIfLost(); // Try again
      expect(c.connected, isTrue);
      expect(c.reconnectError, isNull);
      expect(c.step, SetupStep.review);
    });

    test('Continue after a failed reconnect counts on a new connection, never with none', () async {
      final (c, tv) = await atModelCheck(gathinTv(315));
      tv.unreachable = SetupController.reconnectAttempts;
      tv.links.last.drop();
      await settle();
      expect(c.reconnectError, isNotNull);
      await c.goReview(); // not connected: the count reconnects first
      expect(c.step, SetupStep.review);
      expect(c.existingPictures!.count, 315);
    });

    test('a drop while setup makes changes is not quietly reconnected: setup says so', () async {
      final tv = ScriptedTv(home: 'com.google.android.tvlauncher/.MainActivity', launcherInstalled: true)
        ..addFiles(LauncherInfo.current.themeDir, ['watchlist/w.jpg']);
      final (c, _) = await atModelCheck(tv);
      await c.goReview();
      c.step = SetupStep.installing;
      tv.links.last.drop();
      await settle();
      expect(c.failure, contains('lost'));
      expect(tv.opens, 1);
    });
  });

  group('quiet reconnect', () {
    setUp(() => SetupController.reconnectTimeout = const Duration(milliseconds: 50));
    tearDown(() => SetupController.reconnectTimeout = const Duration(seconds: 10));

    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    Future<(SetupController, ScriptedTv)> atReview() async {
      final (c, tv) = await atModelCheck(gathinTv(5));
      await c.goReview();
      expect(c.step, SetupStep.review);
      return (c, tv);
    }

    test('a drop while counting holds the guard is reconnected once the count lets go', () async {
      final (c, tv) = await atModelCheck(gathinTv(5));
      tv.hold = Completer();
      final counting = c.goReview();
      await settle();
      expect(c.preparingReview, isTrue);
      tv.unreachable = 2; // the count's own reopen fails, and so does the first quiet attempt
      tv.links.last.drop();
      await settle();
      expect(c.log.lines.any((l) => l.endsWith('link: reconnect waits for counting')), isTrue);
      tv.hold!.complete();
      tv.hold = null;
      await counting;
      await settle();
      expect(c.log.lines.any((l) => l.endsWith('link: reconnecting, attempt 2')), isTrue);
      expect(c.connected, isTrue);
      expect(c.reconnecting, isFalse);
      expect(c.step, SetupStep.modelCheck);
    });

    test('back after a long background: a connection the phone closed is found and opened again', () async {
      final (c, tv) = await atReview();
      final opens = tv.opens;
      c.backgrounded();
      tv.droppedQuietly = true; // nothing notices while paused
      await settle();
      await c.resumed();
      await settle();
      expect(c.log.lines.any((l) => l.contains('app: back in front on Review changes')), isTrue);
      expect(c.log.lines.any((l) => l.endsWith('link: reconnecting, attempt 1')), isTrue);
      expect(tv.opens, opens + 1);
      expect(c.connected, isTrue);
      expect(c.step, SetupStep.review);
      expect(c.reconnectError, isNull);
    });

    test('three attempts that get no answer end with Try again, and Try again connects', () async {
      final (c, tv) = await atReview();
      tv.silent = 3;
      tv.links.last.drop();
      await settle();
      for (final n in [1, 2, 3]) {
        expect(c.log.lines.any((l) => l.endsWith('link: reconnecting, attempt $n')), isTrue);
      }
      expect(c.reconnecting, isFalse);
      expect(c.reconnectError, "Couldn't reach the TV.");
      expect(c.step, SetupStep.review);
      await c.reconnectIfLost();
      expect(c.connected, isTrue);
      expect(c.reconnectError, isNull);
    });

    test('a drop in the background uses no tries: reconnecting starts once the app is in front', () async {
      final (c, tv) = await atReview();
      final opens = tv.opens;
      c.backgrounded();
      tv.unreachable = 5; // a paused app's network is cut off
      tv.links.last.drop();
      await settle();
      expect(tv.opens, opens);
      expect(c.reconnectError, isNull);
      expect(c.log.lines.any((l) => l.endsWith('link: reconnect waits for the app to be in front')), isTrue);
      tv.unreachable = 0;
      await c.resumed();
      await settle();
      expect(tv.opens, opens + 1);
      expect(c.connected, isTrue);
      expect(c.log.lines.any((l) => l.endsWith('link: reconnecting, attempt 1')), isTrue);
    });

    test('a reconnect the TV asks Allow for says so, and waits for it', () async {
      final (c, tv) = await atReview();
      final allow = tv.asks = Completer<bool>();
      tv.links.last.drop();
      await settle();
      expect(c.reconnectNeedsAllow, isTrue);
      expect(c.log.lines.where((l) => l.contains('link: reconnecting, attempt')), hasLength(1));
      allow.complete(true);
      await settle();
      expect(c.connected, isTrue);
      expect(c.reconnectNeedsAllow, isFalse);
    });
  });
}
