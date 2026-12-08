// The Clock and Screensaver pages' Put on TV, Preview on TV and Undo everything against an emulator (never a real TV),
// through the app's own controllers. The launcher is already on the TV with a theme of its own (Ruska) before the app
// changes anything. The editor then puts on: the clock digits as the small clock's font (sent from the app as
// fonts/clock_digits.ttf), no greeting or date, the screensaver after 2 minutes showing a photo of my own (1920 x 1080,
// no EXIF, screensaver/photo.jpg), dimmed, with the wake animation, and the other 12 or 24-hour setting. The test checks
// each on the emulator, previews the screensaver (playback check, the launcher's idle screen, a screenshot while it
// shows, Home woken after it), then Undo everything must bring every theme file and the time setting back.
// Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_clock_test.dart
//
// It refuses anything but the tv-preview emulator, and a TV that already has this app's backup or launcher.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/clock_look.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/font_look.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import '../test/support/photos.dart';
import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('clock and screensaver on the TV, a preview, and Undo everything brings it all back', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('clock-shots').path)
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
    Future<String> timeSetting() async => (await check.run('settings get system time_12_24')).trim();
    Future<void> screencap(String name) async {
      await check.run('screencap -p /data/local/tmp/clock-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/clock-shot.png'));
      await check.run('rm -f /data/local/tmp/clock-shot.png');
      say('SHOT ${shots.path}/$name.png');
    }

    Future<void> shot(String name) async {
      await check.run('am start -n ${launcher.component} >/dev/null; sleep 5');
      await screencap(name);
      await check.run('input keyevent KEYCODE_HOME');
    }

    final home0 = await home(), time0 = await timeSetting();
    const otherDir = '/sdcard/Android/data/com.gathin.tvhome/files';
    final other0 = await sums(otherDir);
    say('Home $home0; time_12_24 $time0; the other launcher has ${other0.length} theme files');

    // Before the app: the launcher is on the TV with a theme of its own (Ruska), and Home stays where it is.
    final before = Installer(
      tv: check,
      profile: DeviceProfile(DeviceInfo.parse(await check.run(DeviceInfo.command(launcher.package))), launcher),
      launcher: launcher,
      apk: apk,
      theme: ruska,
      backupFolder: Directory.systemTemp.createTempSync('clock-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);
    final own = await sums();
    say('the launcher\'s own theme before the app: ${own.keys.toList()}');

    // The app: connect, open the editor, change the clock and the screensaver.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-clock'),
      secrets: secrets,
      launcher: launcher,
      launcherApk: apk,
      themes: themes,
    );
    final c = SetupController(env);
    await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
    expect(c.connected, isTrue);
    say('model check: ${c.profile!.capabilities.first.detail}; TV time format ${c.profile!.info.timeFormat}');
    expect(c.profile!.idleButton, isNull, reason: 'the emulator\'s remote has no known spare button');
    c.openEditor();
    final e = EditorController(c);
    e.showPage(EditorPage.clock);
    final want24 = !(e.use24h ?? false);
    e
      ..setClockFont(TvFont.clockDigits)
      ..setGreetingAndDate(false)
      ..setUse24h(want24);
    e.showPage(EditorPage.screensaver);
    e
      ..setSaverOn(true)
      ..setSaverMinutes(2)
      ..setSaverDim(25)
      ..setWakeAnimation(true);
    await e.usePhoto(testPhoto(width: 4032, height: 3024), slot: PhotoSlot.screensaver);
    final p = e.photoIn(PhotoSlot.screensaver);
    expect(p, isNotNull, reason: e.photoProblem);
    while (!p!.ready) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(e.saverLook.mode, 'slideshow');
    expect(e.unsent, isTrue);

    var t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    expect(e.unsent, isFalse, reason: 'the time setting counts as sent too');

    final after = await sums();
    final font = File('assets/fonts/ClockDigits.ttf').readAsBytesSync();
    expect(after['fonts/clock_digits.ttf'], md5.convert(font).toString(), reason: 'the font from the app');
    expect(after[SaverKeys.photoFile], md5.convert(p.prepared!.jpeg).toString(), reason: 'exactly the photo made');
    final onTv = await check.pull('${launcher.themeDir}/${SaverKeys.photoFile}');
    expect(ThemePack.pictureSize(onTv), (1920, 1080));
    expect(img.decodeJpgExif(onTv)?.isEmpty ?? true, isTrue, reason: 'no EXIF on the TV');
    expect(latin1.decode(onTv, allowInvalid: true), isNot(contains(testCameraMake)));
    final cfg = jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    expect(cfg['fonts'], {
      'clock': {'file': 'fonts/clock_digits.ttf'},
    });
    expect(cfg['clock_only'], isTrue);
    expect(cfg['idle_fade_minutes'], 2);
    expect(cfg['screensaver'], 'slideshow');
    expect(cfg['screensaver_dim'], 25);
    expect(cfg['wake_animation'], isTrue);
    expect(await timeSetting(), want24 ? '24' : '12');
    say(
      'on the TV: clock_digits.ttf, ${SaverKeys.photoFile} ${onTv.length ~/ 1024} KB 1920 x 1080 no EXIF, '
      'time_12_24 ${await timeSetting()}',
    );
    await shot('clock-1-home');

    // Preview on TV: the playback check, the idle screen for a few seconds, then Home woken.
    await check.run('am start -n ${launcher.component} >/dev/null; sleep 3');
    t0 = sw.elapsedMilliseconds;
    final preview = c.previewScreensaver();
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(c.previewing, isTrue);
    await screencap('clock-2-preview');
    final problem = await preview;
    say('preview: ${problem ?? 'done'} in ${sw.elapsedMilliseconds - t0} ms');
    expect(problem, isNull);
    expect(c.log.lines.any((l) => l.contains('guard before screensaver preview: clear')), isTrue);
    expect(c.log.lines.any((l) => l.contains('preview: ended, Home woken')), isTrue);
    expect(Playback.parse(await check.run(Playback.command)).front, launcher.package);
    await Future<void>.delayed(const Duration(seconds: 2));
    await screencap('clock-3-after-preview');
    await check.run('input keyevent KEYCODE_HOME');

    // Undo everything: the launcher was there before, so it stays, and its theme comes back file by file.
    final plan = await c.undoPlan(removeLauncher: false);
    say('undo plan: ${plan.lines.join(' | ')}');
    expect(plan.lines.join(' '), contains('12 or 24-hour setting'));
    final err = await c.undoEverything(removeLauncher: false);
    expect(err, isNull, reason: err);
    final restored = await sums();
    final differ = {
      for (final k in {...own.keys, ...restored.keys})
        if (k != 'theme_revision' && own[k] != restored[k]) k,
    };
    say(
      'after Undo: ${restored.length} theme files, differing from before: $differ; time_12_24 ${await timeSetting()}',
    );
    expect(differ, isEmpty);
    expect(await timeSetting(), time0);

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
    await check.close();
    e.dispose();
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
