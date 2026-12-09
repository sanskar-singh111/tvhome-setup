// TV Monitor against an emulator (never a real TV), through the app's own controller: the readings over a real link,
// how long each takes and how big it is, nothing read in the background, Stop and Clear cache on apps the person
// installed (the cache a throwaway file this test puts there), the screen read once when asked, and a log with no
// app's name in it. Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> flutter test tool/emulator_monitor_test.dart
//
// It refuses anything but the tv-preview emulator, and changes nothing there but the throwaway cache file and a
// force-stop of an app that isn't open.
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/tv_monitor.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/editor/monitor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

/// The link, counting what goes over it.
class _Counted implements TvShell {
  _Counted(this.link);
  final TvLink link;
  final commands = <String>[];
  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) {
    commands.add(command);
    return link.run(command, timeout: timeout);
  }

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) {
    commands.add(command);
    return link.runBytes(command, timeout: timeout);
  }

  @override
  Future<void> push(Uint8List data, String remote) => throw UnimplementedError();
  @override
  Future<String> install(Uint8List apk) => throw UnimplementedError();
  @override
  Future<Uint8List> pull(String remote) => throw UnimplementedError();
}

class _Setup extends SetupController {
  _Setup(super.env, this.tv);
  final TvShell tv;
  @override
  TvShell? get monitorShell => tv;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('TV Monitor on the emulator', () async {
    final e = Platform.environment;
    final host = e['EMU_HOST'] ?? '127.0.0.1', port = int.parse(e['EMU_PORT'] ?? '5561');
    final link = TvLink(host, port, pemKey(e['EMU_PEM']!));
    expect(await link.open(), isTrue);
    final model = await link.run('getprop ro.product.model');
    expect(model, contains('sdk_google_atv'), reason: 'not the tv-preview emulator: $model');
    final sw = Stopwatch()..start();
    void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');

    final tv = _Counted(link);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-monitor'),
      secrets: MemorySecretStore(),
      launcher: LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync()),
      launcherApk: Uint8List(1),
      themes: [await loadShippedTheme(rootBundle, shippedThemes.first)],
    );
    final c = _Setup(env, tv);
    final m = MonitorController(setup: c);

    // Nothing may be playing on the emulator for the actions below.
    final p = Playback.parse(await link.run(Playback.command));
    expect(p.block, isNull, reason: 'something is on the emulator: ${p.block}');

    m.open();
    await Future<void>.delayed(const Duration(seconds: 17)); // six readings
    final s = m.snapshot!;
    expect(m.status, MonitorStatus.live);
    say(
      'memory ${s.memory!.usedMB.round()} of ${s.memory!.totalMB.round()} MB, cpu ${s.cpu?.round()} %, '
      'up ${s.uptime!.round()} s, front ${s.front}, playback ${s.playback?.media}, ${s.apps.length} apps, '
      'storage ${s.diskFreeKB} of ${s.diskTotalKB} KB, rssi ${s.rssi}, launcher ${s.launcherVersion}, '
      'home ${s.home}, ${s.installed?.length} installed, cache ${s.cache.name}, hidden ${s.hidden.map((p) => p.name)}',
    );
    expect(s.memory, isNotNull);
    expect(s.cpu, isNotNull);
    expect(s.frontKnown, isTrue);
    expect(s.playback?.media, MediaKind.nothing);
    expect(s.apps, isNotEmpty);
    expect(s.diskFreeKB, greaterThan(0));
    expect(s.rssi, isNotNull, reason: 'the emulator has Wi-Fi');
    expect(s.downMbit, isNotNull);
    expect(s.installed, isNotEmpty);
    expect(s.cache, isNot(CacheWay.none));
    // The emulator has no thermal sensor: that row is hidden, not an error.
    expect(s.hidden, contains(MonitorPart.temperature));
    // TV Studio's launcher is Home there, not this app's: no Restart Home.
    expect(m.restartHomeBlock, isNotNull);

    // In the background: nothing read.
    m.setForeground(false);
    var sent = tv.commands.length;
    await Future<void>.delayed(const Duration(seconds: 8));
    expect(tv.commands.length, sent);
    m.setForeground(true);
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(tv.commands.length, greaterThan(sent));

    // Stop: an app the person installed that isn't in front. Never one of the system's.
    final installed = s.installed!;
    final stoppable = installed.where(m.canAct).where((a) => a != s.front).toList()..sort();
    say('can act on ${stoppable.length} of ${installed.length} installed apps');
    expect(m.canAct('com.google.android.youtube.tv'), isFalse);
    expect(m.canAct('com.android.systemui'), isFalse);
    expect(stoppable, isNotEmpty);
    final victim = stoppable.first;
    await m.act(MonitorAction.stop, package: victim);
    say('stop: ${m.note}');
    expect(m.note, startsWith('Stopped '));

    // Clear cache: a throwaway file in that app's shared cache folder, then cleared by the page's own command.
    final dir = MonitorActions.sharedCacheDir(victim);
    final existed = (await link.run('[ -d ${dir.substring(0, dir.lastIndexOf('/'))} ] && echo yes')).contains('yes');
    await link.run('mkdir -p $dir/sub && dd if=/dev/zero of=$dir/sub/test.bin bs=1024 count=3072 2>/dev/null');
    try {
      if (s.cache == CacheWay.sharedFolder) {
        await m.act(MonitorAction.clearCache, package: victim);
        say('clear cache: ${m.note}');
        expect(m.note, contains('about 3 MB'));
        expect((await link.run('ls -A $dir')).trim(), isEmpty);
      }
    } finally {
      await link.run('rm -rf $dir/sub');
      if (!existed) await link.run('rmdir $dir ${dir.substring(0, dir.lastIndexOf('/'))}');
    }

    // The screen: read once, when asked.
    final caps = tv.commands.where((c) => c.contains('screencap')).length;
    expect(caps, 0);
    final png = await m.grabScreen();
    expect(png, isNotNull);
    final picture = img.decodePng(png!)!;
    say('screen ${picture.width} x ${picture.height}, ${png.length ~/ 1024} KB');
    expect(tv.commands.where((c) => c.contains('screencap')), hasLength(1));

    m.close();
    sent = tv.commands.length;
    await Future<void>.delayed(const Duration(seconds: 7));
    expect(tv.commands.length, sent);
    m.dispose();

    // The log: counts and timings, never an app's name.
    final log = c.log.lines.where((l) => l.contains('monitor:')).toList();
    log.forEach(say);
    for (final line in c.log.lines) {
      for (final name in [...installed, ...s.apps.map((a) => a.package), ?s.front]) {
        expect(line.contains(name), isFalse, reason: '$name in: $line');
      }
    }
    await link.close();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
