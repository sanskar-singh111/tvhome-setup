// How long opening the app takes until the editor is ready, for a TV that's already set up, against tv-preview (never
// a real TV): the wizard's way (every launch up to 1.0.4), timed with no waiting for a person (no scan, no taps), then
// the saved TV's way. Also what a saved TV brings, on a real Android TV: found at another address, let go of when it's
// another TV, and its launcher updated from an older one (OLD_LAUNCHER=<apk>) with the theme as it was. The only
// addresses tried are the emulator's: the network is never searched.
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> flutter test tool/emulator_launch_test.dart
//
// It refuses anything but the tv-preview emulator, and a TV that already has this app's backup or launcher; it ends in
// Undo everything, with TV Studio's launcher Home again and its files as they were.
// ignore_for_file: avoid_print
import 'dart:async';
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
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('app open to editor ready', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final key = pemKey(env0['EMU_PEM']!);
    final check = TvLink(host, port, key);
    expect(await check.open(), isTrue);
    expect(await check.run('getprop ro.product.model'), contains('sdk_google_atv'), reason: 'not tv-preview');
    final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
    final apk = File('assets/launcher/launcher.apk').readAsBytesSync();
    const studio = 'com.gathin.tvhome';
    Future<Map<String, String>> studioSums() async {
      final dir = Installer.themeDirOf(studio);
      return Installer.parseSums(await check.run(Installer.sumsCommand(dir)), dir) ?? {};
    }

    expect((await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim(), isEmpty, reason: 'a backup is there');
    expect((await check.run('pm path ${launcher.package}')).trim(), isEmpty, reason: 'the launcher is there');
    final studio0 = await studioSums();

    final support = Directory.systemTemp.createTempSync('launch-time');
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);

    /// The app opening: its themes and the controller, as loadEnvironment makes them.
    var found = <FoundTv>[];
    Future<SetupController> open() async => SetupController(
      SetupEnvironment(
        scan: () => Stream.fromIterable(found),
        supportFolder: support,
        secrets: secrets,
        launcher: launcher,
        launcherApk: apk,
        themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
      ),
    );

    /// Every step of the wizard; the times after each one.
    Future<(SetupController, Map<String, int>)> wizard() async {
      final sw = Stopwatch()..start();
      final at = <String, int>{};
      final c = await open();
      at['open'] = sw.elapsedMilliseconds;
      await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
      at['model'] = sw.elapsedMilliseconds;
      await c.goReview();
      expect(c.step, SetupStep.review, reason: c.checkError);
      at['review'] = sw.elapsedMilliseconds;
      await c.makeChanges();
      expect(c.failure, isNull);
      at['installed'] = sw.elapsedMilliseconds;
      c.openEditor();
      final e = EditorController(c);
      expect(await e.loadFromTv(), isTrue, reason: e.loadProblem);
      at['editor'] = sw.elapsedMilliseconds;
      e.dispose();
      return (c, at);
    }

    SetupController? last;
    addTearDown(() async {
      if (last != null) print('Undo everything: ${await last.undoEverything(removeLauncher: true) ?? 'ok'}');
      last?.dispose();
      expect(await studioSums(), studio0, reason: 'TV Studio\'s files');
      expect(await check.run('$homeQuery | tail -1'), startsWith('$studio/'));
      await check.run('sync');
      await check.close();
      support.deleteSync(recursive: true);
    });
    final (first, t0) = await wizard();
    last = first;
    print('first setup: $t0');
    for (var i = 1; i <= 2; i++) {
      final (c, t) = await wizard();
      last!.dispose();
      last = c;
      print('launch $i, through the wizard: $t');
    }

    Future<void> until(SetupController c, bool Function() done) async {
      final sw = Stopwatch()..start();
      while (!done() && sw.elapsed < const Duration(seconds: 40)) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(done(), isTrue, reason: c.log.lines.join('\n'));
    }

    /// The app opening on the saved TV, as TvSetupApp does it: shown is when the editor can be used, ready is when the
    /// TV was recognised, checked for changes and its theme read, so Put on TV can run.
    Future<(SetupController, EditorController, Map<String, int>)> saved() async {
      final sw = Stopwatch()..start();
      final at = <String, int>{};
      final c = await open();
      at['open'] = sw.elapsedMilliseconds;
      c.openAtLaunch();
      expect(c.editing, isTrue);
      final e = EditorController(c);
      unawaited(e.openFromSaved());
      await until(c, () => e.tvLoad == TvLoad.saved || e.tvLoad == TvLoad.ready);
      at['shown'] = sw.elapsedMilliseconds;
      await until(c, () => e.tvLoad == TvLoad.ready);
      at['ready'] = sw.elapsedMilliseconds;
      expect(c.tvChanges, isEmpty);
      return (c, e, at);
    }

    for (var i = 1; i <= 5; i++) {
      final (c, e, t) = await saved();
      last!.dispose();
      last = c;
      print('launch $i, saved TV: $t');
      e.dispose();
    }

    // Its address changed: found by who it is.
    void moveTo(String host, int port) {
      final f = File('${support.path}/saved-tvs.json');
      final j = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      ((j['tvs'] as List).single as Map)
        ..['host'] = host
        ..['port'] = port;
      f.writeAsStringSync(jsonEncode(j));
    }

    moveTo('127.0.0.1', 1); // nothing there
    found = [FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.networkDebugging)];
    final (moved, movedEditor, t1) = await saved();
    last!.dispose();
    last = moved;
    movedEditor.dispose();
    expect(moved.target!.port, port);
    print('launch at another address: $t1');

    // Another TV at the address: the same emulator, but not who was saved.
    final f = File('${support.path}/saved-tvs.json'), whole = f.readAsStringSync();
    f.writeAsStringSync(whole.replaceFirst(RegExp('"id":"[0-9a-f]{32}"'), '"id":"${'0' * 32}"'));
    final stranger = await open()
      ..openAtLaunch();
    await until(stranger, () => stranger.savedLink.stopped);
    expect(stranger.savedLink, SavedLink.notFound);
    expect(stranger.connected, isFalse);
    stranger.dispose();
    f.writeAsStringSync(whole);
    print('another TV at the address: let go of');

    // The launcher from an older release, then the update.
    if (env0['OLD_LAUNCHER'] case final old?) {
      final dir = Installer.themeDirOf(launcher.package);
      Future<Map<String, String>> ours() async =>
          (Installer.parseSums(await check.run(Installer.sumsCommand(dir)), dir) ?? {})..remove('theme_revision');
      Future<String> version() async =>
          RegExp(r'versionName=\S+').stringMatch(await check.run('dumpsys package ${launcher.package}'))!;
      // Only an emulator lets an older version replace a newer one with its files kept.
      await check.push(File(old).readAsBytesSync(), '/data/local/tmp/old-launcher.apk');
      final out = await check.run(
        'pm install -r -d /data/local/tmp/old-launcher.apk 2>&1; rm -f /data/local/tmp/old-launcher.apk',
      );
      expect(out, contains('Success'));
      print('older launcher put on: ${await version()}');
      final j = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      (((j['tvs'] as List).single as Map)['info'] as Map)['launcher'] = (await version()).split('=').last;
      f.writeAsStringSync(jsonEncode(j));
      final (c, e, _) = await saved();
      last.dispose();
      last = c;
      expect(c.canUpdateLauncher, isTrue);
      final before = await ours(), sw = Stopwatch()..start();
      expect(await c.updateLauncher(), isNull, reason: c.log.lines.join('\n'));
      print('launcher updated: ${await version()} in ${sw.elapsedMilliseconds} ms');
      expect(await version(), 'versionName=${launcher.versionName}');
      expect(await ours(), before, reason: 'the theme');
      expect(await check.run('$homeQuery | tail -1'), startsWith('${launcher.package}/'));
      e.dispose();
    } else {
      final c = await open()
        ..openAtLaunch();
      await until(c, () => c.connected);
      last.dispose();
      last = c;
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
