// A character cut out on a Mac, put on an emulator (never a real TV) through the app's own controllers. TMDB is never
// called and Vision never runs: made-up titles, placeholder pictures, and figures drawn in code
// (test/support/cutter.dart). The launcher is already on the TV with a theme of its own (Ruska). The editor adds six
// titles as posters and puts them on; then two are cut out, one of them moved and made bigger. While the TV says
// something is playing (its answer is changed on the way here) Put on TV must write nothing; then it goes on. The test
// checks config.json and the pictures on the TV and takes screenshots of the watchlist; then the app without a cutter,
// as on a phone, adds a title and the cut-outs must stay byte for byte. Undo everything must bring every theme file
// back. Run as a Flutter test:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SHOTS=<folder> \
//     flutter test tool/emulator_cut_out_test.dart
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
import 'package:tvsetup/core/cut_out.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/watchlist.dart';
import 'package:tvsetup/core/watchlist_tv.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/watchlist_state.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import '../test/support/cutter.dart';
import '../test/support/posters.dart';
import '../test/watchlist_test.dart' show fakeV3;
import 'emulator_run.dart' show pemKey;

/// The emulator, saying something is playing while [playing] is on.
class _PlayingLink extends TvLink {
  _PlayingLink(super.host, super.port, super.crypto);
  static bool playing = false;

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    final out = await super.run(command, timeout: timeout);
    if (!playing || command != Playback.command) return out;
    return out.replaceFirst('@@media', '@@media\n  package=com.example.player\n  state=PlaybackState {state=3, x}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cut-outs on the TV, the playback check, a phone\'s edit after them, and Undo everything', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final shots = Directory(env0['EMU_SHOTS'] ?? Directory.systemTemp.createTempSync('cut-out-shots').path)
      ..createSync(recursive: true);
    final sw = Stopwatch()..start();
    void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');

    // No network: a fake TMDB, placeholder pictures.
    WatchlistState.client = picturesTmdb().client();
    var n = 0;
    WatchlistState.makePictures = (client, t) async => placeholderPictures(n++);
    WatchlistState.region = 'IN';
    WatchlistState.cutter = FakeCutter();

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
      await check.run('screencap -p /data/local/tmp/cut-out-shot.png');
      File('${shots.path}/$name.png').writeAsBytesSync(await check.pull('/data/local/tmp/cut-out-shot.png'));
      await check.run('rm -f /data/local/tmp/cut-out-shot.png');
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
      backupFolder: Directory.systemTemp.createTempSync('cut-out-unused'),
      log: SetupLog(),
    );
    await before.runStep('install');
    await before.applyTheme(ruska);
    final own = await sums();
    expect((await tvConfig()).containsKey(WatchlistKeys.watchlist), isFalse);

    // The app: connect, open the editor, a (made-up) key, four titles, the watchlist and the mood cards on.
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-cut-out'),
      secrets: secrets,
      launcher: launcher,
      launcherApk: apk,
      themes: themes,
      openLink: _PlayingLink.new,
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
    for (final t in sampleTitles) {
      await e.watch.add(t);
    }
    e.watch
      ..set(WatchlistKeys.watchlist, true)
      ..set(WatchlistKeys.heading, 'My list')
      ..set(WatchlistKeys.deck, true);
    Future<void> put(EditorController e) async {
      final t0 = sw.elapsedMilliseconds;
      await e.putOnTv();
      say('put on TV: ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
      expect(e.changedOnTv, isNull);
      expect(e.send, SendState.sent, reason: e.sendMessage);
    }

    await put(e);
    final posters = await sums();
    final titles = [for (final t in e.watch.titles) t.key];
    expect(titles.length, greaterThanOrEqualTo(4));

    // Two titles' characters: one where it lands, one moved and bigger.
    final cut = [titles[1], titles[2]];
    for (final (i, k) in cut.indexed) {
      await e.watch.findCutOuts(k);
      e.watch.chooseCutOut(k, i);
    }
    e.watch.adjustCutOut(cut[1], dx: 0.03, dy: 0.05, size: 120);

    // Something playing: not a file changes.
    _PlayingLink.playing = true;
    await e.putOnTv();
    say('while playing: ${e.send.name}, "${e.sendMessage}"');
    expect(e.send, SendState.failed);
    expect(e.sendMessage, contains('playing'));
    expect(await sums(), posters);
    _PlayingLink.playing = false;

    await put(e);
    List<Map<String, Object?>> items(Map<String, dynamic> c) => TvLists.maps(c[WatchlistKeys.items]);
    final on = await tvConfig(), onTv = await sums();
    expect(jsonEncode(items(on)), jsonEncode(items(e.watch.config)), reason: 'the TV has what the mini TV shows');
    for (final k in cut) {
      final item = items(on).firstWhere((i) => i['key'] == k);
      say('$k: row ${item['row']}, x ${item['x']}, bottom ${item['bottom']}, height ${item['height']}');
      expect(item['image'], CutOut.imageFile(k));
      expect(onTv.keys, containsAll([CutOut.imageFile(k), CutOut.glowFile(k), CutOut.sceneFile(k)]));
    }
    final everything = await check.run('cat ${launcher.themeDir}/config.json; ls -R ${launcher.themeDir}');
    expect(everything, isNot(contains(fakeV3)), reason: 'the key never goes to the TV');

    await check.run('logcat -c; am start -n ${launcher.component} >/dev/null; sleep 6');
    await check.run('input keyevent KEYCODE_DPAD_DOWN; sleep 1; input keyevent KEYCODE_DPAD_DOWN; sleep 1');
    await check.run('input keyevent KEYCODE_DPAD_DOWN; sleep 4');
    await screencap('cut-out-1-lineup');
    await check.run('input keyevent KEYCODE_DPAD_RIGHT; sleep 3');
    await screencap('cut-out-2-first');
    await check.run('input keyevent KEYCODE_DPAD_RIGHT; sleep 3');
    await screencap('cut-out-3-second');
    final crashes = await check.run('logcat -d -b crash');
    expect(crashes.trim(), isEmpty, reason: crashes);
    await check.run('input keyevent KEYCODE_HOME');

    // The same TV from a phone: no cutter there. A mood and the wallpaper change; the cut-outs stay byte for byte.
    WatchlistState.cutter = FakeCutter(can: false);
    final phone = SetupController(
      SetupEnvironment(
        supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-phone'),
        secrets: MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key),
        launcher: launcher,
        launcherApk: apk,
        themes: themes,
      ),
    );
    await phone.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
    phone.openEditor();
    final p = EditorController(phone);
    expect(await p.loadFromTv(), isTrue, reason: p.loadProblem);
    expect(p.watch.canCutOut, isFalse);
    expect(await p.watch.saveKey(fakeV3), isNull);
    p.watch.toggleMood(cut[0], 'Drama');
    p.setWallpaperDim(15);
    await put(p);
    expect(jsonEncode(items(await tvConfig())), jsonEncode(items(on)));
    Map<String, String> theirs(Map<String, String> s) => {
      for (final f in s.entries)
        if (cut.any((k) => f.key.startsWith('watchlist/$k'))) f.key: f.value,
    };
    expect(theirs(await sums()), theirs(onTv));
    say('after the phone: ${theirs(onTv).length} cut-out files the same');
    p.dispose();
    phone.dispose();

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
