// The Weather page's Put on TV and Undo everything against an emulator (never a real TV), through the app's own
// controllers. The launcher is already on the TV with a theme of its own (Ruska) before the app changes anything. The
// editor then finds "Springfield" with Open-Meteo (the launcher's own lookup; a made-up place for nobody), picks the one
// in Oregon, and puts the weather on beside the small clock; then the big clock (placed clear of the top bar) with the
// weather on its line and under the screensaver's clock. Each time the test checks config.json on the TV, waits for the
// launcher to show its own reading, and takes a screenshot. Undo everything must then bring every theme file back.
// Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_weather_test.dart
//
// It refuses anything but the tv-preview emulator, and a TV that already has this app's backup or launcher.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/weather_places.dart';
import 'package:tvsetup/editor/clock_look.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the weather on the TV, beside the small clock and on the big clock\'s line, and Undo everything', () async {
    // flutter_test answers every HttpClient request with 400; the real place search needs the network.
    HttpOverrides.global = null;
    EditorController.placeSearch = OpenMeteoPlaces().search;
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('weather-shots').path)
      ..createSync(recursive: true);
    final sw = Stopwatch()..start();
    void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');

    final key = pemKey(env0['EMU_PEM']!);
    final check = TvLink(host, port, key);
    expect(await check.open(), isTrue);
    final model = await check.run('getprop ro.product.model');
    expect(model, contains('sdk_google_atv'), reason: 'not the tv-preview emulator: $model');

    final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
    final apk = File('assets/launcher/launcher.apk').readAsBytesSync();
    final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    final ruska = themes.firstWhere((t) => t.manifest.id == 'ruska');

    expect(
      (await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim(),
      isEmpty,
      reason: 'this app\'s backup is already on the emulator: run Undo everything first',
    );
    expect(
      (await check.run('pm path ${launcher.package}')).trim(),
      isEmpty,
      reason: 'the launcher is already on the emulator',
    );
    // Neither was there before, so if a check below fails, taking both away leaves the emulator as it was.
    var finished = false;
    addTearDown(() async {
      if (finished) return;
      say('a check failed: taking the launcher and the backup off the emulator');
      await check.run('pm uninstall ${launcher.package}; rm -f ${Backup.remotePath}; sync');
    });

    Future<Map<String, String>> sums([String? dir]) async {
      final out = await check.run('cd ${dir ?? launcher.themeDir} 2>/dev/null && find . -type f -exec md5sum {} +');
      return {
        for (final line in const LineSplitter().convert(out))
          if (line.length > 34) line.substring(34).replaceFirst('./', ''): line.substring(0, 32),
      };
    }

    Future<String> home() async => (await check.run(
      'cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN | tail -1',
    )).trim();
    Future<Map<String, dynamic>> tvConfig() async =>
        jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    Future<void> screencap(String name) async {
      await check.run('screencap -p /data/local/tmp/weather-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/weather-shot.png'));
      await check.run('rm -f /data/local/tmp/weather-shot.png');
      say('SHOT ${shots.path}/$name.png');
    }

    /// Opens the launcher and gives it time to look the place up and read the weather (it does so on resume).
    Future<String> showHome(String name) async {
      await check.run('logcat -c; am start -n ${launcher.component} >/dev/null; sleep 12');
      await screencap(name);
      final log = await check.run('logcat -d -s TvHome.Weather:W');
      return log;
    }

    final home0 = await home();
    const otherDir = '/sdcard/Android/data/com.gathin.tvhome/files';
    final other0 = await sums(otherDir);
    say('Home $home0; the other launcher has ${other0.length} theme files');

    // Before the app: the launcher is on the TV with a theme of its own (Ruska), and Home stays where it is.
    final before = Installer(
      tv: check,
      profile: DeviceProfile(DeviceInfo.parse(await check.run(DeviceInfo.command(launcher.package))), launcher),
      launcher: launcher,
      apk: apk,
      theme: ruska,
      backupFolder: Directory.systemTemp.createTempSync('weather-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);
    final own = await sums();
    expect((await tvConfig()).containsKey('weather_city'), isFalse);

    // The app: connect, open the editor, find the place with Open-Meteo as the launcher will.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-weather'),
      secrets: secrets,
      launcher: launcher,
      launcherApk: apk,
      themes: themes,
    );
    final c = SetupController(env);
    await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
    expect(c.connected, isTrue);
    c.openEditor();
    final e = EditorController(c);
    e.chooseTheme(ruska);
    e.showPage(EditorPage.weather);
    expect(e.setWeatherOn(true), isFalse, reason: 'Ruska has no place');
    e.searchPlaces('Springfield');
    while (e.searching) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(e.placeProblem, isNull);
    say('search: ${e.places.length} places');
    await e.choosePlace(e.places.firstWhere((p) => p.admin1 == 'Oregon'));
    expect(e.weatherLook.city, 'Springfield, Oregon, United States');

    var t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    // The first send after connecting has nothing on record to compare with, so it logs the whole theme.
    expect(c.log.lines.any((l) => l.contains('editor: config.json changes: ')), isTrue);
    expect(c.log.lines.any((l) => l.toLowerCase().contains('springfield')), isFalse, reason: 'no place in the log');
    final cfg1 = await tvConfig();
    expect(cfg1['weather_city'], 'Springfield, Oregon, United States');
    final changed = {
      for (final k in {...own.keys, ...(await sums()).keys})
        if (k != 'theme_revision' && own[k] != (await sums())[k]) k,
    };
    say('files that changed: $changed');
    expect(changed, {'config.json'});
    final log1 = await showHome('weather-1-small-clock');
    say('launcher weather log: ${log1.trim().isEmpty ? 'nothing went wrong' : log1.trim()}');
    expect(log1, isNot(contains('no place found')));

    // The big clock: it starts clear of the top bar and the app's name, with the weather on its line, and under the screensaver's clock.
    e.showPage(EditorPage.clock);
    e.setBigClock(true);
    expect(e.clockNotClear, isFalse);
    say('big clock at ${e.clockLook.top} %, size ${e.clockLook.size} %');
    e.showPage(EditorPage.screensaver);
    e
      ..setSaverOn(true)
      ..setSaverMinutes(1)
      ..setSaverShows(SaverShows.clock)
      ..setSaverWeather(true);
    t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    final cfg2 = await tvConfig();
    expect(cfg2['big_clock'], isTrue);
    expect(cfg2['big_clock_top'], e.clockLook.top);
    expect(cfg2['screensaver'], 'clock_weather');
    final log2 = await showHome('weather-2-big-clock');
    expect(log2, isNot(contains('no place found')));
    // The screensaver with its weather row: the app's own Preview on TV (the playback check, then the launcher's idle
    // action), with a screenshot while it shows.
    final preview = c.previewScreensaver();
    await Future<void>.delayed(const Duration(seconds: 5));
    await screencap('weather-3-screensaver');
    expect(await preview, isNull);
    await check.run('input keyevent KEYCODE_HOME');

    // Undo everything: the launcher was there before, so it stays, and its theme comes back file by file.
    final err = await c.undoEverything(removeLauncher: false);
    expect(err, isNull, reason: err);
    final restored = await sums();
    final differ = {
      for (final k in {...own.keys, ...restored.keys})
        if (k != 'theme_revision' && own[k] != restored[k]) k,
    };
    say('after Undo: ${restored.length} theme files, differing from before: $differ');
    expect(differ, isEmpty);
    expect((await tvConfig()).containsKey('weather_city'), isFalse);

    // Leave the emulator as it was: the launcher off it again, Home and the other launcher untouched.
    await check.run('pm uninstall ${launcher.package}');
    final home1 = await home();
    final other1 = await sums(otherDir);
    final otherDiff = {
      for (final k in {...other0.keys, ...other1.keys})
        if (other0[k] != other1[k]) k,
    };
    say('end: Home $home1; other launcher differs in $otherDiff');
    expect(home1, home0);
    expect(otherDiff, isEmpty);
    expect((await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim(), isEmpty);
    await check.run('sync');
    finished = true;
    await check.close();
    e.dispose();
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
