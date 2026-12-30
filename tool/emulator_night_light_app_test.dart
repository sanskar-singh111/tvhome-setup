// Night light through the app, on the tv-preview emulator only (never a real TV), with tool/fake_xiaomi.sh in the part
// of the Xiaomi picture service: set the TV up, turn it on, then remove, switch off or stop the launcher with the
// picture warm; the app must see it on the next connection and put it back exactly; and Undo everything with it on.
//
//   EMU_PEM=<adb key the emulator trusts> [NIGHT=removed|disabled|stopped|undo|clean] flutter test tool/emulator_night_light_app_test.dart
//
// It refuses anything but tv-preview, and a TV that already has this app's backup or launcher; it ends as it began. NIGHT=clean puts
// it back after a run that was cut off.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/night_light.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

const fake = '/data/local/tmp/fake_xiaomi.sh';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env0 = Platform.environment, only = env0['NIGHT'];
  for (final what in ['removed', 'disabled', 'stopped', 'undo', 'clean']) {
    if (only == null ? what == 'clean' : only != what) continue;
    test(
      'Night light, then the launcher is $what',
      () => _run(what, env0['EMU_PEM']!),
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }
}

Future<void> _run(String what, String pem) async {
  HttpOverrides.global = null;
  final sw = Stopwatch()..start();
  void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)}s] $what: $s');
  final key = pemKey(pem), tv = TvLink('127.0.0.1', 5561, key);
  Future<String> sh(String c) async => (await tv.run(c, timeout: const Duration(seconds: 25))).trim();
  final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
  final pkg = launcher.package;
  expect(await tv.open(), isTrue);
  expect(await sh('getprop ro.product.model'), contains('sdk_google_atv'), reason: 'not tv-preview');
  final clean = what == 'clean';
  if (!clean) {
    expect(await sh('cat ${Backup.remotePath} 2>/dev/null'), isEmpty, reason: 'a backup is there');
    expect(await sh('pm path $pkg'), isEmpty, reason: 'the launcher is there');
  }
  final helpers = await sh('settings get secure enabled_accessibility_services');

  final support = Directory.systemTemp.createTempSync('night');
  final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
  final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
  SetupController controller() => SetupController(
    SetupEnvironment(
      supportFolder: support,
      secrets: secrets,
      launcher: launcher,
      launcherApk: File('assets/launcher/launcher.apk').readAsBytesSync(),
      themes: themes,
      scan: () => const Stream.empty(),
    ),
  );
  Future<void> until(FutureOr<bool> Function() done, int seconds, String why) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (!await done()) {
      if (DateTime.now().isAfter(end)) fail('$why; notes ${await sh('settings get global ${NightNotes.key}')}');
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    say('ok: $why');
  }

  Future<String> blue() => sh('settings get global picture_blue_gain');
  TvLink? service;
  SetupController? c;
  try {
    if (clean) return;
    await tv.push(File('tool/fake_xiaomi.sh').readAsBytesSync(), fake);
    await sh('sh $fake init');
    service = TvLink('127.0.0.1', 5561, key);
    await service.open();
    unawaited(service.run('sh $fake run', timeout: const Duration(minutes: 5)).then((_) {}, onError: (_) {}));
    final before = await sh('sh $fake show');

    c = controller();
    await c.connect(FoundTv(host: '127.0.0.1', port: 5561, name: 'emulator', by: FoundBy.typed));
    await c.goReview();
    await c.makeChanges();
    expect(c.failure, isNull);
    say('set up');
    final sent = await c.sendNight(const NightSettings(warmth: 600), untilTomorrow: true);
    expect(sent.error, isNull);
    expect(
      await sh('settings get secure enabled_accessibility_services'),
      '${helpers == 'null' ? '' : '$helpers:'}${launcher.componentOf(NightNow.service)}',
      reason: 'only its own service, never the one that takes keys',
    );
    expect(await sh('sh $fake show'), before, reason: 'the app itself changes no colour');
    await until(() async => await blue() == '600', 90, 'the picture is warm');
    expect(c.warmLeft, isNull);
    await sh('settings put global picture_mode 9');
    // Its own blue, 816, comes down in proportion or to the same value: either way it's noted first, then lowered.
    await until(
      () async {
        final n = await sh('settings get global ${NightNotes.key}; settings get global picture_blue_gain');
        return n.contains('|9:') && int.parse(n.split('\n').last) <= 600;
      },
      30,
      'the other mode too',
    );

    if (what == 'undo') {
      // Mode 15 is owed too: Undo stops there, the launcher puts it back when it shows, then all of it is undone.
      final first = await c.undoEverything(removeLauncher: true);
      expect(c.coloursElsewhere, isTrue, reason: first);
      await sh('settings put global picture_mode 15');
      await until(
        () async => await blue() == '1024' && await sh('settings get global picture_color_temperature') == '2',
        40,
        'the launcher put the video\'s mode back',
      );
      await sh('settings put global picture_mode 9');
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(await c.undoEverything(removeLauncher: true), isNull, reason: c.log.lines.reversed.take(12).join('\n'));
      await sh('settings put global picture_mode 15');
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await sh('pm path $pkg'), isEmpty);
    } else {
      c.dispose();
      await sh(switch (what) {
        'removed' => 'pm uninstall $pkg',
        'disabled' => 'pm disable-user --user 0 $pkg',
        _ => 'am force-stop $pkg',
      });
      expect(await blue(), isNot('816'), reason: 'still warm');
      final next = c = controller()..openAtLaunch();
      await until(() => next.warmLeft != null, 60, 'seen on connecting');
      expect(next.warmLeft!.here, isTrue);
      expect(next.warmLeft!.gone, what != 'stopped');
      expect(await next.putColoursBack(), isNull);
      expect(next.warmLeft!.here, isFalse);
      await sh('settings put global picture_mode 15');
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await next.lookAgainForColours(), isNull);
      expect(await next.putColoursBack(), isNull);
      expect(next.warmLeft, isNull);
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await sh('sh $fake show'), before);
    say('ok: every picture mode exactly as before');
  } catch (_) {
    print(c?.log.lines.reversed.take(25).toList().reversed.join('\n'));
    rethrow;
  } finally {
    // As it began, whatever happened.
    await sh('pm enable $pkg 2>/dev/null');
    if ((await sh('cat ${Backup.remotePath} 2>/dev/null')).isNotEmpty) {
      final u = controller();
      await u.connect(FoundTv(host: '127.0.0.1', port: 5561, name: 'emulator', by: FoundBy.typed));
      say('cleaning up: ${await u.undoEverything(removeLauncher: true, leaveOtherColours: true) ?? 'undone'}');
      u.dispose();
    }
    await sh('pm uninstall $pkg 2>/dev/null; settings delete global ${NightNotes.key}; sh $fake end; rm -f $fake');
    if (!clean) expect(await sh('settings get secure enabled_accessibility_services'), helpers);
    say(
      'home ${await sh('cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN | tail -1')}',
    );
    service?.close();
    tv.close();
    support.deleteSync(recursive: true);
  }
}
