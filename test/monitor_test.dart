// TV Monitor: the reads and how they're parsed, the rules for the three actions, and the controller's polling, actions,
// screen and log, all against a pretend TV (test/support/monitor_tv.dart). Never a real TV.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/app.dart' show loadShippedTheme, shippedThemes;
import 'package:tvsetup/core/tv_monitor.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/editor/monitor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/monitor_tv.dart';

const launcher = LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26);

class MonitorSetup extends SetupController {
  MonitorSetup(super.env, this.tv);
  TvShell? tv;
  int reconnects = 0;
  @override
  TvShell? get monitorShell => demo ? null : tv;
  @override
  Future<void> reconnectIfLost() async => reconnects++;
}

/// Every name an app could be told by: none of them may reach the log.
const appNames = [
  'com.netflix.ninja', 'Netflix', 'in.startv.hotstar', 'JioHotstar', 'com.spotify.tv.android', 'Spotify',
  'com.google.android.youtube.tv', 'YouTube', 'com.xiaomi.mitv.x', 'netflix', 'hotstar', 'youtube', //
];

void main() {
  late SetupEnvironment env;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-monitor'),
      secrets: MemorySecretStore(),
      launcher: launcher,
      launcherApk: Uint8List(1),
      themes: [await loadShippedTheme(rootBundle, shippedThemes.first)],
    );
  });

  ({MonitorSetup c, MonitorTv tv, MonitorController m}) make({MonitorTv? tv, bool Function()? busy}) {
    final t = tv ?? MonitorTv();
    final c = MonitorSetup(env, t)
      ..appLabels = const {
        'com.netflix.ninja': 'Netflix',
        'in.startv.hotstar': 'JioHotstar',
        'com.spotify.tv.android': 'Spotify',
      };
    return (c: c, tv: t, m: MonitorController(setup: c, busy: busy));
  }

  group('reads', () {
    test('memory is summed from its parts; MemAvailable is never used', () {
      final m = MonitorParse.memory({
        'MemTotal': 2015580, 'MemFree': 342804, 'MemAvailable': 162000000000, 'Buffers': 36896, //
        'Cached': 781828, 'Mapped': 354516, 'SReclaimable': 65992,
      })!;
      expect(m.totalMB.round(), 1968);
      expect(m.freeMB.round(), 853);
      expect(m.usedMB.round(), 1116);
      expect(MonitorParse.memory({'MemTotal': 100}), isNull);
    });

    test('apps: memory per package, an app\'s own processes added in, only app users and safe names', () {
      final apps = MonitorParse.apps(
        '207208 u0_a57       com.google.android.gms\n'
        '180352 u0_a57       com.google.android.gms.unstable\n'
        '193700 u0_a58       com.android.vending\n'
        '162584 u0_a58       com.android.vending:background\n'
        '999999 system       system_server\n'
        '50000 u0_a9        not;a.name\n',
      );
      expect(apps.map((a) => a.package), [
        'com.android.vending',
        'com.google.android.gms',
        'com.google.android.gms.unstable',
      ]);
      expect(apps.first.mb.round(), 348);
    });

    test('storage, Wi-Fi (both Android ways, a cable, no signal yet), temperature, Home, installed apps', () {
      expect(MonitorParse.disk('/dev/block/dm-4  10167132 1353356   8666320  14% /data'), (
        freeKB: 8666320,
        totalKB: 10167132,
      ));
      expect(MonitorParse.disk(''), isNull);
      expect(MonitorParse.wifi('RSSI: -58\neth=\n'), (rssi: -58, wired: false));
      expect(MonitorParse.wifi('RSSI: -127\neth=up\n'), (rssi: null, wired: true));
      expect(MonitorParse.wifi('eth=\n'), (rssi: null, wired: false));
      expect(MonitorParse.temperature('0\n-40000\n47000\n'), 47);
      expect(MonitorParse.temperature('0\n'), isNull);
      expect(MonitorParse.home('com.gathin.tvhome/.MainActivity\n'), 'com.gathin.tvhome');
      expect(MonitorParse.home('No activity found\n'), isNull);
      expect(MonitorParse.installed('package:a.b\npackage:bad;rm\npackage:c.d\n'), {'a.b', 'c.d'});
      expect(MonitorParse.versionName('    versionName=2.9\n'), '2.9');
    });

    test('a cache is cleared with --cache-only only from Android 14 and only when pm lists it', () {
      expect(MonitorParse.cacheWay('sdk=34\ncacheonly=1\nshared=yes\n'), CacheWay.cacheOnly);
      // An older pm would read the option as nothing and clear the whole app: never offered there.
      expect(MonitorParse.cacheWay('sdk=33\ncacheonly=1\nshared=yes\n'), CacheWay.sharedFolder);
      expect(MonitorParse.cacheWay('sdk=34\ncacheonly=0\nshared=yes\n'), CacheWay.sharedFolder);
      expect(MonitorParse.cacheWay('sdk=30\ncacheonly=0\n'), CacheWay.none);
    });

    test('one command a tick: the quick reads every tick, the slower ones less often, the first one once', () {
      String at(int tick, [Set<MonitorPart> skip = const {}]) =>
          MonitorPlan.command(tick, launcher: launcher, skip: skip);
      expect(
        at(0),
        allOf(contains('@@proc'), contains('@@front'), contains('@@media'), contains('@@ps'), contains('@@wifi')),
      );
      expect(
        at(0),
        allOf(contains('@@temp'), contains('@@launcher'), contains('@@installed'), contains('@@cacheprobe')),
      );
      expect(
        at(1),
        allOf(contains('@@proc'), contains('@@front'), isNot(contains('@@media')), isNot(contains('@@ps'))),
      );
      expect(at(2), contains('@@media'));
      expect(at(5), allOf(contains('@@ps'), contains('@@df'), contains('@@wifi'), isNot(contains('@@installed'))));
      expect(at(20), contains('@@temp'));
      expect(at(5, {MonitorPart.wifi, MonitorPart.apps}), allOf(isNot(contains('@@wifi')), isNot(contains('@@ps'))));
      // Reads only: nothing that changes the TV, and no picture of its screen.
      for (var t = 0; t < 120; t++) {
        expect(
          at(t),
          isNot(matches(RegExp(r'screencap|force-stop|pm clear|settings put|content write|rm |-delete|am start'))),
        );
      }
      // The Wi-Fi read sends only the signal's number, never the network's name.
      expect(MonitorPlan.wifiCommand, contains("grep -m 1 -o -E 'RSSI: -?[0-9]+'"));
    });

    test('a part the TV leaves out twice is hidden and not asked for again', () {
      final t = MonitorTracker();
      final tv = MonitorTv()
        ..wifi = false
        ..temperature = false;
      for (var i = 0; i < 11; i++) {
        final cmd = t.nextCommand(launcher);
        final text = _answer(tv, cmd);
        t.add(MonitorReading(text), now: DateTime(2026));
      }
      expect(t.hidden, containsAll([MonitorPart.wifi, MonitorPart.temperature]));
      expect(t.hidden, isNot(contains(MonitorPart.memory)));
      expect(t.nextCommand(launcher), isNot(contains('@@wifi')));
    });
  });

  group('rules', () {
    final installed = {'com.netflix.ninja', 'com.xiaomi.mitv.x', 'com.google.android.tvlauncher', 'com.gathin.tvhome'};
    bool can(String p) => MonitorActions.canAct(p, installed: installed, launcher: launcher);

    test('only apps the person installed, never the system\'s, Google\'s or Xiaomi\'s parts, never the launcher', () {
      expect(can('com.netflix.ninja'), isTrue);
      expect(can('com.google.android.youtube.tv'), isFalse, reason: 'came with the TV');
      expect(can('com.xiaomi.mitv.x'), isFalse, reason: 'Xiaomi');
      expect(can('com.google.android.tvlauncher'), isFalse, reason: 'Google\'s Home');
      expect(can('com.gathin.tvhome'), isFalse, reason: 'the launcher has Restart Home');
      expect(MonitorActions.canAct('com.netflix.ninja', installed: null, launcher: launcher), isFalse);
      for (final p in [
        'com.android.systemui',
        'com.mitv.tvhome',
        'com.mediatek.wwtv.tvcenter',
        'com.miui.x',
        'android',
      ]) {
        expect(MonitorActions.isCore(p), isTrue, reason: p);
      }
    });

    test('a name goes into a command only when it is a plain package name', () {
      expect(MonitorActions.safeName('com.netflix.ninja'), isTrue);
      for (final bad in ['a.b; reboot', 'com.x b', 'noDots', r'a.b$(x)', '.a.b', 'a..b', '']) {
        expect(MonitorActions.safeName(bad), isFalse, reason: bad);
      }
    });

    test('Restart Home: only this app\'s launcher, only while it is Home and in front', () {
      final s = MonitorSnapshot()
        ..home = 'com.gathin.tvhome'
        ..front = 'com.gathin.tvhome'
        ..frontKnown = true;
      expect(MonitorActions.restartHomeBlock(s, launcher), isNull);
      expect(MonitorActions.restartHomeBlock(s..front = 'com.netflix.ninja', launcher), 'Go to Home on the TV first.');
      expect(MonitorActions.restartHomeBlock(s..home = 'com.google.android.tvlauncher', launcher), contains('isn\'t'));
      expect(MonitorActions.restartHome(launcher), contains('enabled_accessibility_services'));
    });
  });

  group('controller', () {
    testWidgets('reads every 3 seconds only while open and in front, and stops in the background', (t) async {
      final (:c, :tv, :m) = make();
      m.open();
      await t.pump();
      expect(tv.commands.length, 1);
      await t.pump(const Duration(seconds: 3));
      expect(tv.commands.length, 2);
      expect(m.status, MonitorStatus.live);
      expect(m.snapshot!.cpu, isNotNull);

      m.setForeground(false);
      await t.pump(const Duration(minutes: 1));
      expect(tv.commands.length, 2, reason: 'nothing in the background');
      expect(m.status, MonitorStatus.paused);

      m.setForeground(true);
      await t.pump();
      expect(tv.commands.length, 3);
      m.close();
      await t.pump(const Duration(minutes: 1));
      expect(tv.commands.length, 3, reason: 'nothing once closed');
      expect(c.log.lines.where((l) => l.contains('monitor: paused')), hasLength(1));
      expect(c.log.lines.last, contains('monitor: closed after 3 readings'));
      m.dispose();
    });

    testWidgets('waits while changes go to the TV, and reads nothing without a TV', (t) async {
      var busy = true;
      final (:c, :tv, :m) = make(busy: () => busy);
      m.open();
      await t.pump(const Duration(seconds: 5));
      expect(tv.commands, isEmpty);
      expect(m.pausedBecause, 'Waiting while changes go to the TV.');
      busy = false;
      await t.pump(const Duration(seconds: 1));
      expect(tv.commands, hasLength(1));
      m.dispose();

      final demo = make();
      demo.c.demo = true;
      demo.m.open();
      await t.pump(const Duration(seconds: 10));
      expect(demo.tv.commands, isEmpty);
      expect(demo.m.status, MonitorStatus.noTv);
      demo.m.dispose();
    });

    testWidgets('a lost link says so, asks the editor to reconnect, and tries again', (t) async {
      final (:c, :tv, :m) = make();
      tv.dead = true;
      m.open();
      await t.pump();
      expect(m.status, MonitorStatus.lost);
      tv.dead = false;
      await t.pump(const Duration(seconds: 15));
      expect(m.status, MonitorStatus.live);

      c.tv = null; // the link closed
      await t.pump(const Duration(seconds: 3));
      expect(m.status, MonitorStatus.lost);
      expect(c.reconnects, 1);
      m.dispose();
    });

    testWidgets('rows this TV doesn\'t give are hidden, logged by row only', (t) async {
      final tv = MonitorTv()
        ..wifi = false
        ..temperature = false
        ..sharedCache = false;
      final (:c, tv: _, :m) = make(tv: tv);
      m.open();
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 3));
      }
      expect(m.snapshot!.hidden, containsAll([MonitorPart.wifi, MonitorPart.temperature, MonitorPart.cache]));
      expect(tv.commands.last, isNot(contains('@@wifi')));
      expect(c.log.lines.where((l) => l.contains('not given by this TV')), hasLength(3));
      m.dispose();
    });

    Future<MonitorController> live(WidgetTester t, ({MonitorSetup c, MonitorTv tv, MonitorController m}) r) async {
      r.m.open();
      await t.pump();
      await t.pump(const Duration(seconds: 3));
      expect(r.m.status, MonitorStatus.live);
      return r.m;
    }

    Future<void> act(WidgetTester t, MonitorController m, MonitorAction a, [String? pkg]) async {
      final done = m.act(a, package: pkg);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await done;
    }

    for (final (what, set) in [
      ('playing', (MonitorTv tv) => tv.media = MediaKind.playing),
      ('paused', (MonitorTv tv) => tv.media = MediaKind.paused),
      ('on an input', (MonitorTv tv) => tv.inputSessions = 1),
      ('not saying what\'s in front', (MonitorTv tv) => tv.frontGiven = false),
    ]) {
      testWidgets('nothing is stopped or cleared while something is $what, even when it started after the reading', (
        t,
      ) async {
        final r = make();
        final m = await live(t, r);
        expect(m.actionBlock, isNull);
        set(r.tv); // starts between the last reading and the tap
        await act(t, m, MonitorAction.stop, 'com.netflix.ninja');
        await act(t, m, MonitorAction.clearCache, 'com.netflix.ninja');
        expect(r.tv.stopped, isEmpty);
        expect(r.tv.cacheCleared, isEmpty);
        expect(m.note, startsWith('Nothing was changed.'));
        m.dispose();
      });
    }

    testWidgets('the page holds its buttons while the last reading says something plays', (t) async {
      final r = make();
      r.tv.media = MediaKind.paused;
      final m = await live(t, r);
      expect(m.actionBlock, contains('paused'));
      m.dispose();
    });

    testWidgets('Stop: an app the person installed, then how much memory came free', (t) async {
      final r = make();
      final m = await live(t, r);
      await act(t, m, MonitorAction.stop, 'com.netflix.ninja');
      expect(r.tv.stopped, ['com.netflix.ninja']);
      expect(m.note, 'Stopped Netflix. About 120 MB more is free.');
      for (final p in [
        'com.google.android.youtube.tv',
        'com.xiaomi.mitv.x',
        'com.gathin.tvhome',
        'com.android.systemui',
      ]) {
        expect(m.canAct(p), isFalse, reason: p);
        await act(t, m, MonitorAction.stop, p);
      }
      expect(r.tv.stopped, ['com.netflix.ninja'], reason: 'no core app, even when asked directly');
      m.dispose();
    });

    testWidgets('Clear cache: the shared folder on Android 13 and older, --cache-only from 14, never all data', (
      t,
    ) async {
      final a = make();
      var m = await live(t, a);
      await act(t, m, MonitorAction.clearCache, 'in.startv.hotstar');
      expect(a.tv.commands.where((c) => c.contains('-delete')), [
        'find /sdcard/Android/data/in.startv.hotstar/cache -mindepth 1 -delete >/dev/null 2>&1; echo done',
      ]);
      expect(m.note, 'Cleared JioHotstar\'s cache, about 2 MB.');
      m.dispose();

      final b = make(
        tv: MonitorTv()
          ..sdk = 34
          ..cacheOnly = true,
      );
      m = await live(t, b);
      await act(t, m, MonitorAction.clearCache, 'in.startv.hotstar');
      final clears = b.tv.commands.where((c) => c.startsWith('pm clear')).toList();
      expect(clears, ['pm clear --cache-only in.startv.hotstar']);
      m.dispose();
    });

    testWidgets('Restart Home: only from Home, then checks Home is back in front', (t) async {
      final r = make();
      final m = await live(t, r);
      expect(m.restartHomeBlock, 'Go to Home on the TV first.');
      await act(t, m, MonitorAction.restartHome);
      expect(r.tv.stopped, isEmpty);
      expect(m.note, 'Home wasn\'t restarted. Go to Home on the TV first.');

      r.tv.front = 'com.gathin.tvhome';
      await t.pump(const Duration(seconds: 3));
      expect(m.restartHomeBlock, isNull);
      await act(t, m, MonitorAction.restartHome);
      expect(r.tv.stopped, ['restart:com.gathin.tvhome']);
      expect(m.note, 'Home closed and opened again.');
      m.dispose();
    });

    testWidgets('the screen is read only when asked, handed over, and never written anywhere', (t) async {
      final r = make();
      r.tv.screen = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, ...List.filled(5000, 7)]);
      final m = await live(t, r);
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(seconds: 3));
      }
      expect(r.tv.screencaps, 0, reason: 'never on its own');
      final before = _files(env.supportFolder);
      final png = await m.grabScreen();
      expect(png, r.tv.screen);
      expect(r.tv.screencaps, 1);
      expect(_files(env.supportFolder).where((f) => !before.contains(f) && !f.endsWith('.log')), isEmpty);
      expect(r.c.log.lines.last, matches(RegExp(r'monitor: screen shown, 4 KB in \d+ ms$')));

      r.tv.screen = null; // a model that won't give it
      expect(await m.grabScreen(), isNull);
      expect(m.snapshot!.hidden, contains(MonitorPart.screen));
      m.dispose();
    });

    testWidgets('the log has counts and timings, never an app\'s name', (t) async {
      final r = make();
      r.tv.media = MediaKind.playing;
      r.tv.screen = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4, 5]);
      final m = await live(t, r);
      await act(t, m, MonitorAction.stop, 'com.netflix.ninja'); // refused: playing
      r.tv.media = MediaKind.nothing;
      await t.pump(const Duration(seconds: 3));
      await act(t, m, MonitorAction.stop, 'com.netflix.ninja');
      await act(t, m, MonitorAction.clearCache, 'in.startv.hotstar');
      await m.grabScreen();
      r.tv.dead = true;
      await t.pump(const Duration(seconds: 3));
      m.setForeground(false);
      m.close();
      final logged = [...r.c.log.lines, File('${env.supportFolder.path}/logs/tv-setup.log').readAsStringSync()];
      for (final line in logged) {
        for (final name in appNames) {
          expect(line.toLowerCase().contains(name.toLowerCase()), isFalse, reason: '"$name" in: $line');
        }
      }
      final monitorLines = r.c.log.lines.where((l) => l.contains('monitor:')).toList();
      expect(monitorLines, hasLength(greaterThanOrEqualTo(6)));
      m.dispose();
    });
  });
}

/// The pretend TV's answer to [command], straight (the tracker tests run without the controller).
String _answer(MonitorTv tv, String command) => tv.answer(command);

Set<String> _files(Directory d) => {for (final f in d.listSync(recursive: true)) f.path};
