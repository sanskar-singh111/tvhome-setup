// The Wallpaper page's Put on TV and Undo everything against an emulator (never a real TV), through the app's own
// controllers. The case that matters for Undo: the launcher is already on the TV with a theme of the person's own
// (Ruska here) before the app changes anything. Then the editor puts a photo on (cropped, 1920 x 1080, dimmed 30 %),
// and the test checks on the emulator that wallpaper.jpg is exactly the picture made, has no EXIF, and config.json
// has wallpaper_dim; takes screenshots of the launcher; then Undo everything must bring the old wallpaper back,
// checked file by file. At the end the launcher is removed again and Home and the other launcher are as they were.
// Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_wallpaper_test.dart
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
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/wallpaper_photo.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import '../test/support/photos.dart';
import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a photo as the wallpaper, Put on TV, and Undo everything brings the old one back', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('wallpaper-shots').path)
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
    Future<void> shot(String name) async {
      await check.run(
        'am start -n ${launcher.component} >/dev/null; sleep 5; screencap -p /data/local/tmp/wp-shot.png',
      );
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/wp-shot.png'));
      await check.run('rm -f /data/local/tmp/wp-shot.png; input keyevent KEYCODE_HOME');
      say('SHOT ${shots.path}/$name.png');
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
      backupFolder: Directory.systemTemp.createTempSync('wp-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);
    final own = await sums();
    expect(own['wallpaper.jpg'], md5.convert(ruska.files['wallpaper.jpg']!).toString());
    say('the launcher\'s own theme before the app: ${own.keys.toList()}');
    await shot('wallpaper-0-own-theme');

    // The app: connect, open the editor, use a photo.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-wallpaper'),
      secrets: secrets,
      launcher: launcher,
      launcherApk: apk,
      themes: themes,
    );
    final c = SetupController(env);
    await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
    expect(c.connected, isTrue);
    say('model check: ${c.profile!.capabilities.first.detail}');
    expect(c.profile!.capabilities.first.detail, startsWith('Already installed, version ${launcher.versionName}'));
    c.openEditor();
    final e = EditorController(c);
    e.showPage(EditorPage.wallpaper);
    expect(e.theme.manifest.id, 'dusk-peaks');

    final photo = testPhoto(width: 4032, height: 3024);
    var t0 = sw.elapsedMilliseconds;
    await e.usePhoto(photo);
    expect(e.photo, isNotNull, reason: e.photoProblem);
    while (!e.photo!.ready) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    say('photo opened and prepared in ${sw.elapsedMilliseconds - t0} ms');
    // Move the frame up a little and zoom in, as the page would.
    final size = e.photo!.source.size;
    e.setCrop(e.photo!.crop.zoomedTo(1.2, size).movedBy(const Offset(0, -200), size));
    e.setWallpaperDim(30);
    t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    final made = e.photo!.prepared!.jpeg;
    say('log: ${c.log.lines.where((l) => l.contains('wallpaper') || l.contains('send [')).join(' | ')}');

    final after = await sums();
    expect(after['wallpaper.jpg'], md5.convert(made).toString(), reason: 'the TV has exactly the picture made');
    final onTv = await check.pull('${launcher.themeDir}/wallpaper.jpg');
    expect(ThemePack.pictureSize(onTv), (PhotoRules.outWidth, PhotoRules.outHeight));
    expect(img.decodeJpgExif(onTv)?.isEmpty ?? true, isTrue, reason: 'no EXIF on the TV');
    expect(latin1.decode(onTv, allowInvalid: true), isNot(contains(testCameraMake)));
    final cfg = jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    expect(cfg['wallpaper_dim'], 30);
    say(
      'on the TV: wallpaper.jpg ${onTv.length ~/ 1024} KB, 1920 x 1080, no EXIF; wallpaper_dim ${cfg['wallpaper_dim']}',
    );
    await shot('wallpaper-1-photo-on-tv');

    // Undo everything: the launcher was there before, so it stays, and its theme comes back file by file.
    final plan = await c.undoPlan(removeLauncher: false);
    say('undo plan: ${plan.lines.join(' | ')}');
    final err = await c.undoEverything(removeLauncher: false);
    expect(err, isNull, reason: err);
    final restored = await sums();
    final differ = {
      for (final k in {...own.keys, ...restored.keys})
        if (k != 'theme_revision' && own[k] != restored[k]) k,
    };
    say('after Undo: ${restored.length} theme files, differing from before: $differ');
    expect(restored['wallpaper.jpg'], md5.convert(ruska.files['wallpaper.jpg']!).toString());
    expect(differ, isEmpty);
    await shot('wallpaper-2-after-undo');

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
