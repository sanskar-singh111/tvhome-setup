// The Watchlist and Moods pages' Put on TV and Undo everything against an emulator (never a real TV), through the app's
// own controllers. TMDB is never called: a fake answers with made-up titles and a made-up key, and every poster and
// scene is a placeholder drawn in code (test/support/posters.dart). The launcher is already on the TV with a theme of
// its own (Ruska) before the app changes anything. The editor then adds four titles, turns on the watchlist, the mood
// cards with their posters row, and removing on the TV, and puts it on the TV; the test checks config.json and the
// pictures on the TV, that the key isn't there, opens the watchlist and the mood cards with the remote's Down and takes
// a screenshot of each. A title "removed on the TV" (watchlist_removed.json, as the launcher writes it) comes off the
// list at the next Put on TV, and the file is cleared. Undo everything must then bring every theme file back.
// Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_watchlist_test.dart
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
import 'package:tvsetup/core/watchlist.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/watchlist_state.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import '../test/support/posters.dart';
import '../test/watchlist_test.dart' show fakeV3, goodTmdb;
import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the watchlist and the mood cards on the TV, a removal on the TV, and Undo everything', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('watchlist-shots').path)
      ..createSync(recursive: true);
    final sw = Stopwatch()..start();
    void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');

    // No network: a fake TMDB, placeholder pictures.
    WatchlistState.client = goodTmdb().client();
    var n = 0;
    WatchlistState.makePictures = (client, t) async => placeholderPictures(n++);
    WatchlistState.region = 'IN';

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
      await check.run('screencap -p /data/local/tmp/watchlist-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/watchlist-shot.png'));
      await check.run('rm -f /data/local/tmp/watchlist-shot.png');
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
      backupFolder: Directory.systemTemp.createTempSync('watchlist-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);
    final own = await sums();
    expect((await tvConfig()).containsKey(WatchlistKeys.watchlist), isFalse);

    // The app: connect, open the editor, a (made-up) key, four titles, the watchlist and the mood cards on.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-watchlist'),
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
    e.showPage(EditorPage.watchlist);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await e.watch.saveKey(fakeV3), isNull);
    for (final t in sampleTitles.take(4)) {
      await e.watch.add(t);
    }
    say('titles: ${[for (final t in e.watch.titles) '${t.tmdb.title} (${t.app})']}');
    e.watch
      ..set(WatchlistKeys.watchlist, true)
      ..set(WatchlistKeys.heading, 'My list')
      ..set(WatchlistKeys.remove, true)
      ..set(WatchlistKeys.deck, true)
      ..set(WatchlistKeys.deckHeading, Moods.heading)
      ..set(WatchlistKeys.posters, true);

    var t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    final cfg1 = await tvConfig();
    expect(cfg1[WatchlistKeys.watchlist], isTrue);
    expect((cfg1[WatchlistKeys.items] as List).map((i) => i['key']), [for (final t in e.watch.titles) t.key]);
    expect(cfg1[WatchlistKeys.deck], isTrue);
    expect((cfg1[WatchlistKeys.deckMoods] as List).map((m) => m['name']), contains(Moods.anything));
    final onTv = await sums();
    final pictures = onTv.keys.where((k) => k.startsWith('watchlist/')).toSet();
    say('pictures on the TV: ${pictures.length}');
    expect(pictures, hasLength(8));
    final everything = await check.run('cat ${launcher.themeDir}/config.json; ls -R ${launcher.themeDir}');
    expect(everything, isNot(contains(fakeV3)), reason: 'the key never goes to the TV');
    expect(c.log.lines.join('\n'), isNot(contains(fakeV3)));

    // On the TV: Down from the bottom row of apps opens the watchlist (tv-preview's Home has three rows), Down again
    // the mood cards.
    await check.run('logcat -c; am start -n ${launcher.component} >/dev/null; sleep 6');
    await check.run('input keyevent KEYCODE_DPAD_DOWN; sleep 1; input keyevent KEYCODE_DPAD_DOWN; sleep 1');
    await check.run('input keyevent KEYCODE_DPAD_DOWN; sleep 4');
    await screencap('watchlist-1-lineup');
    await check.run('input keyevent KEYCODE_DPAD_RIGHT; sleep 2');
    await screencap('watchlist-2-next-title');
    await check.run('input keyevent KEYCODE_DPAD_DOWN; sleep 4');
    await screencap('watchlist-3-mood-cards');
    final crashes = await check.run('logcat -d -b crash');
    expect(crashes.trim(), isEmpty, reason: crashes);
    final errors = await check.run('logcat -d *:E | grep -i -E "tvhome|watchlist|mood" | head -20');
    say('launcher errors: ${errors.trim().isEmpty ? 'none' : errors.trim()}');
    await check.run('input keyevent KEYCODE_HOME');

    // A title taken off on the TV (as the launcher records it) is said before the next Put on TV, and
    // comes off the list here on Reload.
    final gone = e.watch.titles[1];
    final removal = jsonEncode({
      'removed': [
        {'key': gone.key, 'title': gone.tmdb.title, 'package': gone.app, 'removed_at': 1},
      ],
    });
    await check.run("echo '$removal' > '${launcher.themeDir}/watchlist_removed.json'");
    if ((await check.run("cat '${launcher.themeDir}/watchlist_removed.json' 2>/dev/null")).contains(gone.key)) {
      e.watch.set(WatchlistKeys.heading, 'My list, changed'); // a change, so Put on TV sends
      await e.putOnTv();
      expect(e.changedOnTv, ['1 title taken off on the TV']);
      expect(await e.loadFromTv(), isTrue, reason: e.loadProblem);
      expect(e.watch.data.settings[WatchlistKeys.heading], 'My list, changed');
      t0 = sw.elapsedMilliseconds;
      await e.putOnTv();
      say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
      expect(e.send, SendState.sent, reason: e.sendMessage);
      expect(e.watch.contains(gone.key), isFalse);
      final cfg2 = await tvConfig();
      expect((cfg2[WatchlistKeys.items] as List).map((i) => i['key']), isNot(contains(gone.key)));
      expect((await check.run("ls '${launcher.themeDir}/watchlist_removed.json' 2>/dev/null")).trim(), isEmpty);
      expect((await sums()).keys.where((k) => k.contains(gone.key)), isEmpty, reason: 'its pictures went too');
    } else {
      say('the shell can\'t write in the theme folder here; the removal was checked in the unit tests only');
    }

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
    expect((await tvConfig()).containsKey(WatchlistKeys.watchlist), isFalse);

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
    await e.watch.removeKey();
    e.dispose();
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
