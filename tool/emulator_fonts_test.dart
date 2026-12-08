// The Fonts page's Put on TV and Undo everything against an emulator (never a real TV), through the app's own
// controllers. The launcher is already on the TV with a theme of its own (Ruska) before the app changes anything. The
// editor first refuses a file that isn't a font, then puts on Roboto Flex for the clock and the app names, Inter for
// the date and weather, and a font of my own (Inter's file, picked as a person would) at weight 600 for the line above
// the dock. The test checks the config, that the own font arrived byte for byte as fonts/own-<hash>.ttf and that no
// other font file was sent, that the launcher logged no font it couldn't use, and takes a screenshot; then Undo
// everything must bring every theme file back.
// Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_fonts_test.dart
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

  test('fonts of each place and one of my own on the TV, and Undo everything brings the theme back', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('fonts-shots').path)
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
      await check.run('screencap -p /data/local/tmp/fonts-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/fonts-shot.png'));
      await check.run('rm -f /data/local/tmp/fonts-shot.png');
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
      backupFolder: Directory.systemTemp.createTempSync('fonts-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);
    final own = await sums();
    say('the launcher\'s own theme before the app: ${own.keys.toList()}');

    // The app: connect, open the editor, change the clock and the screensaver.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-fonts'),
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
    e.showPage(EditorPage.fonts);

    // A file that isn't a font is refused and changes nothing.
    final before0 = jsonEncode(e.draft().config);
    await e.addOwnFont(Uint8List.fromList(utf8.encode('<html>not a font</html>')), FontPlace.taglines);
    say('refused: ${e.fontProblem}');
    expect(e.fontProblem, isNotNull);
    expect(jsonEncode(e.draft().config), before0);

    // The free fonts for three places, and a font of my own (Inter's file, as a person would pick it) for the line
    // above the dock.
    final ownBytes = File('assets/fonts/Inter.ttf').readAsBytesSync();
    e
      ..setPlaceFont(FontPlace.clock, const PlaceFont(TvFont.robotoFlex))
      ..setPlaceFont(FontPlace.line, const PlaceFont(TvFont.inter))
      ..setPlaceFont(FontPlace.labels, const PlaceFont(TvFont.robotoFlex));
    await e.addOwnFont(ownBytes, FontPlace.taglines);
    expect(e.fontProblem, isNull);
    e.setOwnWeight(FontPlace.taglines, 600);
    final ownPath = e.ownFonts.single;
    expect(ownPath, matches(RegExp(r'^fonts/own-[0-9a-f]{12}\.ttf$')));
    expect(e.unsent, isTrue);

    await check.run('logcat -c');
    var t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    expect(
      c.log.lines.where((l) => l.contains('font')).any((l) => l.contains('Inter')),
      isFalse,
      reason: 'the log never names a font of mine',
    );

    final after = await sums();
    expect(after[ownPath], md5.convert(ownBytes).toString(), reason: 'exactly the font picked');
    expect(after.keys.where((k) => k.startsWith('fonts/')).toList(), [ownPath], reason: 'bundled fonts need no file');
    final cfg = jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    expect(cfg['fonts'], {
      'clock': {'bundled': 'roboto_flex'},
      'line': {'bundled': 'inter'},
      'labels': {'bundled': 'roboto_flex'},
      'taglines': {
        'file': ownPath,
        'axes': {'wght': 600},
      },
    });
    say('on the TV: ${cfg['fonts']}; $ownPath ${ownBytes.length ~/ 1024} KB');
    await shot('fonts-1-home');
    // Only the launcher as Put on TV restarted it: the installer's first write reads config.json back through the
    // launcher's provider before the font file is there, and that process says so; the restart reads everything again.
    final pid = (await check.run('pidof ${launcher.package}')).trim();
    expect(pid, isNotEmpty);
    final warnings = (await check.run('logcat -d --pid=$pid -s TvHome.Fonts:W')).trim();
    say('launcher font warnings: ${warnings.isEmpty ? 'none' : warnings}');
    expect(warnings.contains('TvHome.Fonts'), isFalse, reason: warnings);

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
    expect(differ, isEmpty);
    expect(restored.containsKey(ownPath), isFalse);
    await shot('fonts-2-after-undo');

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
