// Start from this TV against an emulator (never a real TV) whose Home is TV Studio's launcher with a theme of its own,
// through the app's own controllers. One phone keeps and edits it: the theme must come across file for file, nothing is
// left to send, and one changed setting sends one file. A second phone starts from what the first put on; the first is
// then told that the TV changed, before anything is written, and Reload keeps both phones' changes. A new title is
// added as a poster while every picture from TV Studio stays. A title taken off on the TV is said and stays off. Undo
// everything makes TV Studio's launcher Home again, whose files are checked to be the same after every step. TMDB is
// never called (test/support/posters.dart draws the pictures). Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_start_from_tv_test.dart
//
// It refuses anything but the tv-preview emulator, and a TV that already has this app's backup or launcher. The
// screenshots show the emulator's own theme: they are for looking at, never for the repo.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_choice.dart';
import 'package:tvsetup/core/tv_theme.dart';
import 'package:tvsetup/core/watchlist.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/watchlist_state.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import '../test/support/posters.dart';
import '../test/watchlist_test.dart' show fakeV3, goodTmdb;
import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keep and edit TV Studio\'s theme, from two phones, and Undo everything', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('start-from-tv-shots').path)
      ..createSync(recursive: true);
    final sw = Stopwatch()..start();
    void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');

    WatchlistState.client = goodTmdb().client();
    var n = 0;
    WatchlistState.makePictures = (client, t) async => placeholderPictures(n++);

    final key = pemKey(env0['EMU_PEM']!);
    final check = TvLink(host, port, key);
    expect(await check.open(), isTrue);
    final model = await check.run('getprop ro.product.model');
    expect(model, contains('sdk_google_atv'), reason: 'not the tv-preview emulator: $model');

    final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
    final apk = File('assets/launcher/launcher.apk').readAsBytesSync();
    final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    const studio = 'com.gathin.tvhome';
    final studioDir = Installer.themeDirOf(studio);

    Future<Map<String, String>> sums(String dir) async =>
        (Installer.parseSums(await check.run(Installer.sumsCommand(dir)), dir) ?? {})..remove('theme_revision');
    Future<String> home() async => (await check.run('$homeQuery | tail -1')).trim();
    Future<Map<String, dynamic>> tvConfig() async =>
        jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    Future<void> screencap(String name) async {
      await check.run('screencap -p /data/local/tmp/start-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/start-shot.png'));
      await check.run('rm -f /data/local/tmp/start-shot.png');
    }

    final home0 = await home();
    expect(home0, startsWith('$studio/'), reason: 'TV Studio\'s launcher isn\'t Home');
    expect((await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim(), isEmpty, reason: 'a backup is there');
    expect((await check.run('pm path ${launcher.package}')).trim(), isEmpty, reason: 'the launcher is there');
    final studio0 = await sums(studioDir);
    Future<void> studioUntouched(String when) async {
      expect(await sums(studioDir), studio0, reason: 'TV Studio\'s files changed: $when');
      say('TV Studio\'s ${studio0.length} files are as they were: $when');
    }

    final phones = <SetupController>[];
    Future<SetupController> phone([Directory? folder]) async {
      final c = SetupController(
        SetupEnvironment(
          supportFolder: folder ?? Directory.systemTemp.createTempSync('start-from-tv'),
          secrets: MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key),
          launcher: launcher,
          launcherApk: apk,
          themes: themes,
        ),
      );
      phones.add(c);
      await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
      await c.goReview();
      expect(c.step, SetupStep.review, reason: c.checkError);
      say('phone ${phones.length}: ${c.foundTheme?.summary(themes)}');
      expect(c.themeChoice, ThemeChoice.keep);
      return c;
    }

    var undone = false;
    addTearDown(() async {
      if (!check.isOpen) return; // finished: all of it was checked
      if (!undone && (await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim().isNotEmpty) {
        say('a check failed: Undo everything says ${await phones.first.undoEverything(removeLauncher: true)}');
      }
      await check.run('sync');
    });

    Future<EditorController> editor(SetupController c) async {
      await c.makeChanges();
      expect(c.failure, isNull);
      c.openEditor();
      final e = EditorController(c);
      final t0 = sw.elapsedMilliseconds;
      expect(await e.loadFromTv(), isTrue, reason: e.loadProblem);
      say('editor open in ${sw.elapsedMilliseconds - t0} ms: ${e.watch.titles.length} titles, dock ${e.dock.length}');
      expect(e.unsent, isFalse);
      return e;
    }

    Future<void> put(EditorController e, String what) async {
      final t0 = sw.elapsedMilliseconds;
      await e.putOnTv();
      say('put on TV ($what): ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.changedOnTv ?? ''}');
      expect(e.changedOnTv, isNull);
      expect(e.send, SendState.sent, reason: e.sendMessage);
    }

    // ---- moving from TV Studio's launcher ----
    await screencap('0-studio-home');
    final a = await phone();
    final ea = await editor(a);
    expect(await home(), startsWith('${launcher.package}/'));
    final studioTheme = {
      for (final e in studio0.entries)
        if (e.key == 'config.json' || Installer.managed(e.key)) e.key: e.value,
    };
    Map<String, String> themeOf(Map<String, String> s) => {
      for (final e in s.entries)
        if (e.key == 'config.json' || Installer.managed(e.key)) e.key: e.value,
    };
    expect(themeOf(await sums(launcher.themeDir)), studioTheme, reason: 'file for file');
    final untouched = Installer.themePlan(ea.draft(), await sums(launcher.themeDir));
    expect([...untouched.send, ...untouched.delete], isEmpty, reason: 'nothing changed, nothing to send');
    await studioUntouched('after the move');
    await check.run('input keyevent KEYCODE_HOME; sleep 4');
    await screencap('1-ours-home');

    // ---- one setting changes one file ----
    final config0 = await tvConfig();
    ea.set(adjustments.firstWhere((x) => x.key == 'app_glow'), config0['app_glow'] != true);
    expect(Installer.themePlan(ea.draft(), await sums(launcher.themeDir)).send, ['config.json']);
    await put(ea, 'one setting');
    final config1 = await tvConfig();
    expect(
      [
        for (final k in {...config0.keys, ...config1.keys})
          if (canonicalJson(config0[k]) != canonicalJson(config1[k])) k,
      ],
      ['app_glow'],
    );

    // ---- another phone, and the first is told ----
    final eb = await editor(await phone());
    expect(eb.config['app_glow'], config1['app_glow']);
    final off = eb.watch.titles[1].key;
    eb.watch.remove(off);
    await put(eb, 'phone 2 took a title off');
    final after2 = await sums(launcher.themeDir);

    await ea.watch.saveKey(fakeV3);
    await ea.watch.add(sampleTitles[1]);
    await ea.putOnTv();
    say('phone 1 is told: ${ea.changedOnTv}');
    expect(ea.changedOnTv, contains('the watchlist'));
    expect(await sums(launcher.themeDir), after2, reason: 'nothing was written');
    expect(await ea.loadFromTv(), isTrue, reason: ea.loadProblem);
    expect(ea.watch.contains(off), isFalse);
    expect(ea.watch.contains(sampleTitles[1].key), isTrue);
    await put(ea, 'phone 1\'s new title on top');
    final config2 = await tvConfig();
    List<Map<String, dynamic>> items(Map<String, dynamic> c) => (c[WatchlistKeys.items] as List).cast();
    expect(items(config2), hasLength(items(config0).length));
    final now = await sums(launcher.themeDir);
    for (final i in items(config0).where((i) => i['key'] != off)) {
      final same = items(config2).firstWhere((x) => x['key'] == i['key']);
      expect(same['image'], i['image']);
      expect(now[i['image']], studio0[i['image']], reason: 'TV Studio\'s own picture');
    }
    expect(items(config2).last['image'], 'watchlist/${sampleTitles[1].key}.jpg');
    for (final p in WatchlistKeys.pathsIn(config2)) {
      expect(now.keys, contains(p));
    }
    await check.run('input keyevent KEYCODE_HOME; sleep 4');
    await screencap('2-after-both-phones');

    // ---- taken off on the TV ----
    final gone = ea.watch.titles.first.key;
    await check.run(
      "echo '{\"removed\":[{\"key\":\"$gone\",\"removed_at\":1}]}' > '${launcher.themeDir}/${TvTheme.removedFile}'",
    );
    expect((await sums(launcher.themeDir)).keys, contains(TvTheme.removedFile));
    ea.setWallpaperDim(10);
    await ea.putOnTv();
    say('phone 1 is told: ${ea.changedOnTv}');
    expect(ea.changedOnTv, ['1 title taken off on the TV']);
    expect(await ea.loadFromTv(), isTrue, reason: ea.loadProblem);
    expect(ea.watch.contains(gone), isFalse);
    await put(ea, 'after the removal');
    expect(jsonEncode(items(await tvConfig())), isNot(contains('"$gone"')));
    expect((await sums(launcher.themeDir)).keys, isNot(contains(TvTheme.removedFile)));
    await studioUntouched('after four times Put on TV from two phones');

    final errors = await check.run('logcat -d -b crash | grep -c ${launcher.package}');
    say('launcher crashes: ${errors.trim()}');
    expect(errors.trim(), '0');

    // ---- Undo everything ----
    expect(await a.undoEverything(removeLauncher: true), isNull);
    undone = true;
    expect(await home(), home0);
    expect((await check.run('pm path ${launcher.package}')).trim(), isEmpty);
    await studioUntouched('after Undo everything');
    await check.run('input keyevent KEYCODE_HOME; sleep 3');
    await screencap('3-after-undo');
    for (final c in phones) {
      expect(c.log.lines.join('\n'), isNot(contains('${config0['weather_city']}')));
      c.dispose();
    }
    await check.run('sync');
    await check.close();
    say('done');
  }, timeout: const Timeout(Duration(minutes: 8)));
}
