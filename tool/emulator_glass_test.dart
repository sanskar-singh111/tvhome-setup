// The glass dock and the Glass theme: Put on TV, a change on the Dock page, and Undo everything against an emulator
// (never a real TV), through the app's own controllers. The launcher is already on the TV with a theme of its own
// (Ruska) before the app changes anything. The editor puts on the shipped Glass theme: its config (icon_dock with
// glass, no buttons at the top, no app name above the dock, the big clock in Roboto Flex Tall), its glass pictures
// and the variable Roboto Flex arrive byte for byte, and the launcher logs no glass panel or font it couldn't use.
// Then the glass is made clearer and shinier on the Dock page: the pictures the editor made for that go instead. Then
// the wallpaper is dimmed just before Put on TV: the dock's and the clock's glass arrive made for the dimmed wallpaper.
// Screenshots of each; then Undo everything must bring every theme file back.
// Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_glass_test.dart
//
// It refuses anything but the tv-preview emulator, and a TV that already has this app's backup or launcher.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/glass.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/font_look.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the Glass theme and a glass change on the TV, and Undo everything brings the theme back', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('glass-shots').path)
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
      await check.run(
        'pm uninstall ${launcher.package}; rm -f ${Backup.remotePath}; rm -rf ${Backup.themeRemoteDir}; sync',
      );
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
    Future<void> screencap(String name) async {
      await check.run('screencap -p /data/local/tmp/glass-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/glass-shot.png'));
      await check.run('rm -f /data/local/tmp/glass-shot.png');
      say('SHOT ${shots.path}/$name.png');
    }

    Future<void> shot(String name) async {
      await check.run('am start -n ${launcher.component} >/dev/null; sleep 5');
      await screencap(name);
      await check.run('input keyevent KEYCODE_HOME');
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
      backupFolder: Directory.systemTemp.createTempSync('glass-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);
    final own = await sums();
    say('the launcher\'s own theme before the app: ${own.keys.toList()}');

    // The app: connect, open the editor, choose Glass.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-glass'),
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
    final glass = themes.firstWhere((t) => t.manifest.id == 'glass');
    e.chooseTheme(glass);
    e.showPage(EditorPage.dock);
    expect(e.glassLook.panel, isTrue);
    expect(e.unsent, isTrue);

    String md5Of(List<int> b) => md5.convert(b).toString();
    Future<String> logs(String tags) async {
      final pid = (await check.run('pidof ${launcher.package}')).trim();
      expect(pid, isNotEmpty, reason: 'the launcher is running');
      return (await check.run('logcat -d --pid=$pid -s $tags')).trim();
    }

    await check.run('logcat -c');
    var t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on Glass: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    var files = await sums();
    expect(files[GlassLook.stripFile], md5Of(glass.files[GlassLook.stripFile]!));
    expect(files[GlassLook.rimFile], md5Of(glass.files[GlassLook.rimFile]!));
    expect(files[RobotoFlexAxes.file], md5Of(File('assets/fonts/RobotoFlexVariable.ttf').readAsBytesSync()));
    expect(files[ClockGlass.file], md5Of(glass.files[ClockGlass.file]!));
    var cfg = jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    for (final k in [
      'icon_dock',
      'plain_focus',
      'top_buttons',
      'dock_title',
      'more_apps',
      'library_button',
      'glass_strip',
      'glass_rim',
      'big_clock_glass',
      'fonts',
    ]) {
      expect(jsonEncode(cfg[k]), jsonEncode(glass.config[k]), reason: k);
    }
    say('on the TV: ${files.length} theme files; clock ${jsonEncode(cfg['fonts'])}');
    await shot('glass-1-home');
    var warnings = await logs('TvHome.DockGlass:W TvHome.Fonts:W');
    say('launcher warnings: ${warnings.isEmpty ? 'none' : warnings}');
    expect(warnings.contains('no glass panel'), isFalse, reason: warnings);
    expect(warnings.contains('TvHome.Fonts'), isFalse, reason: warnings);

    // The Dock page: clearer and shinier glass, made by the editor for this look.
    e
      ..setGlassClearness(130)
      ..setGlassNumber(GlassLook.keys.shine, 40);
    await e.glassReady();
    final made = e.glassPictures!;
    expect(md5Of(made.strip), isNot(md5Of(glass.files[GlassLook.stripFile]!)));
    await check.run('logcat -c');
    t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on the clearer glass: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    files = await sums();
    expect(files[GlassLook.stripFile], md5Of(made.strip));
    expect(files[GlassLook.rimFile], md5Of(made.rim));
    cfg = jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    expect((cfg['dock_transparency'], cfg['dock_clear'], cfg['glass_shine']), (100, 30, 40));
    await shot('glass-2-clearer');
    warnings = await logs('TvHome.DockGlass:W TvHome.Fonts:W');
    expect(warnings.contains('no glass panel'), isFalse, reason: warnings);

    // The wallpaper's dim, changed just before Put on TV: both kinds of glass are made again for it, and what arrives
    // is exactly what this app makes from the dimmed wallpaper, never the pictures of a moment before.
    e.setWallpaperDim(30);
    t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on the dimmed wallpaper: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    final dimmed = GlassSource(wallpaper: glass.files['wallpaper.jpg'], background: 0x07080D, dim: 30);
    files = await sums();
    expect(files[GlassLook.stripFile], md5Of(GlassPictures.make(dimmed, e.glassLook).strip));
    expect(files[ClockGlass.file], md5Of(GlassPictures.clock(dimmed)));
    expect(files[ClockGlass.file], isNot(md5Of(glass.files[ClockGlass.file]!)));
    say('glass made for dim 30 arrived: strip ${files[GlassLook.stripFile]}, clock ${files[ClockGlass.file]}');
    await shot('glass-3-dimmed');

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
    await shot('glass-4-after-undo');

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
    finished = true;
    await check.run('sync');
    await check.close();
    e.dispose();
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
