// The glass dock with many apps, against an emulator (never a real TV): 24 small stand-in apps
// (tool/dummy_apps.dart) are installed, the editor puts on the Glass theme, and screenshots show the dock row and what
// follows it: the apps not on the dock's list after More apps, the next row with glass_shine, and the rows below once
// focus goes down. Then Undo everything, the launcher and every stand-in app come off again.
//
//   dart run tool/dummy_apps.dart
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_many_apps_test.dart
//
// It refuses anything but the tv-preview emulator, and a TV that already has this app's backup, launcher or stand-ins.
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
import 'package:tvsetup/core/glass.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'dummy_apps.dart' show dummyPrefix;
import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the glass dock with 24 more apps, and everything off again', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('many-shots').path)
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
    final apps =
        (Directory('build/dummy-apps').listSync().whereType<File>().where((f) => f.path.endsWith('.apk')).toList()
          ..sort((a, b) => a.path.compareTo(b.path)));
    expect(apps.length, greaterThanOrEqualTo(20), reason: 'run dart run tool/dummy_apps.dart first');

    Future<List<String>> dummies() async => [
      for (final l in const LineSplitter().convert(await check.run('pm list packages $dummyPrefix')))
        if (l.startsWith('package:')) l.substring(8).trim(),
    ];
    expect((await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim(), isEmpty, reason: 'backup there');
    expect((await check.run('pm path ${launcher.package}')).trim(), isEmpty, reason: 'launcher there');
    expect(await dummies(), isEmpty, reason: 'stand-in apps there');

    Future<void> takeAllOff() async {
      for (final p in await dummies()) {
        await check.run('pm uninstall $p');
      }
      await check.run(
        'pm uninstall ${launcher.package}; rm -f ${Backup.remotePath}; rm -rf ${Backup.themeRemoteDir}; sync',
      );
    }

    var finished = false;
    addTearDown(() async {
      if (finished) return;
      say('a check failed: taking the stand-ins, the launcher and the backup off the emulator');
      await takeAllOff();
    });

    const otherDir = '/sdcard/Android/data/com.gathin.tvhome/files';
    Future<int> otherCount() async =>
        int.parse((await check.run('find $otherDir -type f | wc -l')).trim().split(RegExp(r'\s+')).first);
    final other0 = await otherCount();
    Future<String> home() async => (await check.run(
      'cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN | tail -1',
    )).trim();
    final home0 = await home();
    say('Home $home0; the other launcher has $other0 theme files');

    for (final f in apps) {
      final r = await check.install(f.readAsBytesSync());
      expect(r, contains('Success'), reason: '${f.path}: $r');
    }
    say('installed ${(await dummies()).length} stand-in apps');

    Future<void> screencap(String name) async {
      await check.run('screencap -p /data/local/tmp/many-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/many-shot.png'));
      await check.run('rm -f /data/local/tmp/many-shot.png');
      say('SHOT ${shots.path}/$name.png');
    }

    // Before the app: the launcher is on the TV with a theme of its own (Ruska), as in the other emulator tests.
    final ruska = themes.firstWhere((t) => t.manifest.id == 'ruska');
    final before = Installer(
      tv: check,
      profile: DeviceProfile(DeviceInfo.parse(await check.run(DeviceInfo.command(launcher.package))), launcher),
      launcher: launcher,
      apk: apk,
      theme: ruska,
      backupFolder: Directory.systemTemp.createTempSync('many-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);

    // The app: connect, open the editor, put on Glass.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-many'),
      secrets: secrets,
      launcher: launcher,
      launcherApk: apk,
      themes: themes,
    );
    final c = SetupController(env);
    await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
    expect(c.connected, isTrue);
    await c.refreshAppArt();
    c.openEditor();
    final e = EditorController(c);
    e.chooseTheme(themes.firstWhere((t) => t.manifest.id == 'glass'));
    await e.putOnTv();
    expect(e.send, SendState.sent, reason: e.sendMessage);
    final cfg = jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    say('on the TV: more_apps ${cfg['more_apps']}, library_button ${cfg['library_button']}');
    say('the editor lists ${e.apps.length} apps; ${e.dockedCount} on the dock\'s list: ${e.dock}');
    say('the TV\'s order: ${e.apps.map((a) => a.name).join(', ')}');
    File('${shots.path}/many-apps.json').writeAsStringSync(
      jsonEncode({
        'apps': [for (final a in e.apps) a.package],
        'labels': {for (final a in e.apps) a.package: a.name},
        'docked': e.dockedCount,
        'dock': e.dock,
      }),
    );

    await check.run('am start -n ${launcher.component} >/dev/null; sleep 6');
    await screencap('many-1-glass');

    // glass_shine: the launcher's gloss on every tile it binds.
    e.setGlassNumber(GlassLook.keys.shine, 40);
    await e.putOnTv();
    expect(e.send, SendState.sent, reason: e.sendMessage);
    await check.run('am start -n ${launcher.component} >/dev/null; sleep 6');
    await screencap('many-2-shine');

    // Focus down: the rows after the dock.
    await check.run('input keyevent KEYCODE_DPAD_DOWN; sleep 2');
    await screencap('many-3-down');
    await check.run('input keyevent KEYCODE_DPAD_DOWN; sleep 2');
    await screencap('many-4-down-again');

    // The More apps tile: from the first app, past the docked apps and Settings.
    await check.run('am start -n ${launcher.component} >/dev/null; sleep 4');
    await check.run(List.filled(e.dockedCount + 1, 'input keyevent KEYCODE_DPAD_RIGHT; sleep 0.4').join('; '));
    await check.run('input keyevent KEYCODE_DPAD_CENTER; sleep 3');
    await screencap('many-5-more-apps');
    await check.run('input keyevent KEYCODE_BACK; sleep 1; input keyevent KEYCODE_HOME');

    final err = await c.undoEverything(removeLauncher: false);
    expect(err, isNull, reason: err);
    await check.run('pm uninstall ${launcher.package}');
    for (final p in await dummies()) {
      await check.run('pm uninstall $p');
    }
    expect(await dummies(), isEmpty);
    expect((await check.run('pm path ${launcher.package}')).trim(), isEmpty);
    expect((await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim(), isEmpty);
    expect(await home(), home0);
    expect(await otherCount(), other0);
    say('end: stand-ins and launcher off, Home ${await home()}, the other launcher ${await otherCount()} files');
    finished = true;
    await check.run('sync');
    await check.close();
    e.dispose();
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
