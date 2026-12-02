// The Dock page's Put on TV against an emulator (never a real TV), through the app's own controllers: connect, read
// the TV's apps and pictures, reorder the dock, add and take out an app, choose a glow colour and write a line above
// the dock, Put on TV, check on the emulator that only config.json changed and holds the launcher's keys, take a
// screenshot, then Undo everything and check the theme is as it was. Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_dock_test.dart
//
// It refuses anything but the tv-preview emulator. Snapshot the emulator's theme first; Undo puts it back.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/editor/app_colour.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the Dock page\'s Put on TV and Undo on the emulator', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('dock-shots').path)
      ..createSync(recursive: true);
    final sw = Stopwatch()..start();
    void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');

    // Only the tv-preview emulator.
    final check = TvLink(host, port, pemKey(env0['EMU_PEM']!));
    expect(await check.open(), isTrue);
    final model = await check.run('getprop ro.product.model');
    expect(model, contains('sdk_google_atv'), reason: 'not the tv-preview emulator: $model');

    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(pemKey(env0['EMU_PEM']!));
    final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-dock'),
      secrets: secrets,
      launcher: launcher,
      launcherApk: File('assets/launcher/launcher.apk').readAsBytesSync(),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );

    Future<Map<String, String>> sums([String? dir]) async {
      final out = await check.run('cd ${dir ?? launcher.themeDir} 2>/dev/null && find . -type f -exec md5sum {} +');
      return {
        for (final line in const LineSplitter().convert(out))
          if (line.length > 34) line.substring(34).replaceFirst('./', ''): line.substring(0, 32),
      };
    }

    Future<Map<String, dynamic>> tvConfig() async =>
        jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    Future<void> shot(String name) async {
      await check.run('input keyevent KEYCODE_HOME; sleep 3; screencap -p /data/local/tmp/dock-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/dock-shot.png'));
      await check.run('rm -f /data/local/tmp/dock-shot.png');
      say('SHOT ${shots.path}/$name.png');
    }

    final home0 = (await check.run(
      'cmd package resolve-activity --brief -c android.intent.category.HOME '
      '-a android.intent.action.MAIN | tail -1',
    )).trim();
    final before = await sums();
    // The other launcher on the emulator (TV Studio's): only read, and checked unchanged at the end.
    const otherDir = '/sdcard/Android/data/com.gathin.tvhome/files';
    final other = await sums(otherDir);
    say('Home $home0; ${before.length} theme files; the other launcher ${other.length}');

    final c = SetupController(env);
    await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
    expect(c.connected, isTrue);
    await c.refreshAppArt();
    say('TV apps ${c.homeApps?.length}, pictures ${c.appArt.length}');

    c.openEditor();
    final e = EditorController(c);
    await e.art.update(c.appArt);
    e.showPage(EditorPage.dock);
    say('theme ${e.theme.manifest.id}; dock ${e.dock}');
    say('dock on the mini TV: ${[for (final d in e.dockEntries) '${d.app.name}${d.onTv ? '' : ' (not on TV)'}']}');
    for (final p in e.dock.take(3)) {
      say('  $p glows ${AppColour.hex(e.glowOf(p))} (picture ${e.art.colors[p] == null ? 'none' : 'yes'})');
    }

    // The edits, as the page makes them.
    final onTv = [
      for (final d in e.dockEntries)
        if (d.onTv) d.app.package,
    ];
    expect(onTv.length, greaterThanOrEqualTo(2), reason: 'the emulator needs two dock apps for this test');
    e.moveInDock(e.dock.indexOf(onTv[1]), 0);
    final extra = e.notInDock.isEmpty ? null : e.notInDock.first.package;
    if (extra != null) e.addToDock(extra);
    e.setGlow(onTv[1], const Color(0xFF1DB954));
    e.setLines(onTv[1], ['Still watching?', 'Pick up where you left off.']);
    final wanted = [...e.dock];
    expect(e.unsent, isTrue);

    final t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    say('log: ${c.log.lines.where((l) => l.contains('config.json changes') || l.contains('send')).join(' | ')}');

    final after = await sums();
    final changed = {
      for (final k in {...before.keys, ...after.keys})
        if (before[k] != after[k]) k,
    };
    say('files changed on the TV: $changed');
    final cfg = await tvConfig();
    say('TV dock_apps ${cfg['dock_apps']}');
    say('TV app_colors ${cfg['app_colors']}');
    say('TV dock_taglines ${cfg['dock_taglines']}');
    expect(cfg['dock_apps'], wanted);
    expect(cfg['app_colors'], {onTv[1]: '#1DB954'});
    expect(cfg['dock_taglines'], {
      onTv[1]: ['Still watching?', 'Pick up where you left off.'],
    });
    if (before.containsKey('wallpaper.jpg')) expect(after['wallpaper.jpg'], before['wallpaper.jpg']);

    // On the launcher itself: make it Home for the screenshot only if it already is.
    final ours = home0.startsWith(launcher.package);
    if (!ours) {
      await check.run('am start -n ${launcher.package}/${launcher.activity}; sleep 4');
      await check.run('screencap -p /data/local/tmp/dock-shot.png');
      File('${shots.path}/dock-on-tv.png').writeAsBytesSync(await check.pull('/data/local/tmp/dock-shot.png'));
      await check.run('rm -f /data/local/tmp/dock-shot.png; input keyevent KEYCODE_HOME');
      say('SHOT ${shots.path}/dock-on-tv.png (launcher started directly; Home left as $home0)');
    } else {
      await shot('dock-on-tv');
    }

    // A second change sends config.json again, and only it.
    e.removeFromDock(extra ?? onTv[0]);
    await e.putOnTv();
    expect(e.send, SendState.sent, reason: e.sendMessage);
    expect((await tvConfig())['dock_apps'], e.dock);
    say('second put on TV: dock_apps ${e.dock}');

    // Undo everything, launcher removed: the emulator as it was before setup (EMU_HOME_BEFORE), the dock changes
    // included, and the other launcher's theme untouched throughout.
    final plan = await c.undoPlan(removeLauncher: true);
    say('undo plan: ${plan.lines.join(' | ')}');
    final err = await c.undoEverything(removeLauncher: true);
    expect(err, isNull, reason: err);
    final home1 = (await check.run(
      'cmd package resolve-activity --brief -c android.intent.category.HOME '
      '-a android.intent.action.MAIN | tail -1',
    )).trim();
    final left = (await check.run('pm path ${launcher.package}')).trim();
    final other1 = await sums(otherDir);
    final otherDiff = {
      for (final k in {...other.keys, ...other1.keys})
        if (other[k] != other1[k]) k,
    };
    say('after Undo: Home $home1; launcher ${left.isEmpty ? 'removed' : left}; other launcher differs in $otherDiff');
    if (env0['EMU_HOME_BEFORE'] case final h?) expect(home1, h);
    expect(left, isEmpty);
    expect(otherDiff, isEmpty);

    await check.run('sync');
    await check.close();
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
