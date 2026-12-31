// Night light through the app, on the tv-preview emulator only (never a real TV), with tool/fake_xiaomi.sh in the part
// of the Xiaomi picture service: set the TV up, turn it on, then remove, switch off or stop the launcher with the
// picture warm; the app must see it on the next connection and put it back exactly; Undo everything with it on; and the
// Warmth slider itself, with Night light on and with Preview on TV, timed from the last movement to the TV's picture.
//
//   EMU_PEM=<adb key the emulator trusts> [NIGHT=removed|disabled|stopped|undo|slider|clean] flutter test tool/emulator_night_light_app_test.dart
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
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

const fake = '/data/local/tmp/fake_xiaomi.sh';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env0 = Platform.environment, only = env0['NIGHT'];
  for (final what in ['removed', 'disabled', 'stopped', 'undo', 'slider', 'clean']) {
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
      if (DateTime.now().isAfter(end)) {
        final shown = await sh('settings list global | grep picture_'), kept = await sh('sh $fake show');
        final said = await sh('logcat -d -v time | grep -i "night" | tail -40');
        fail('$why; notes ${await sh('settings get global ${NightNotes.key}')}\nshown\n$shown\nkept\n$kept\n$said');
      }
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
    if (what == 'slider') {
      await _slider(c, sh, until, say);
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(await sh('sh $fake show'), before);
      say('ok: every picture mode exactly as before');
      return;
    }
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
    if (what == 'undo') {
      // The TV is in its HDR mode: Undo stops there, the launcher puts mode 9 back when it shows, then all is undone.
      await sh('settings put global picture_mode 15');
      await Future<void>.delayed(const Duration(seconds: 3));
      final first = await c.undoEverything(removeLauncher: true);
      expect(c.coloursElsewhere, isTrue, reason: first);
      await sh('settings put global picture_mode 9');
      await until(
        () async => await blue() == '816' && await sh('settings get global picture_color_temperature') == '3',
        40,
        'the launcher put the mode for Home back',
      );
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(await c.undoEverything(removeLauncher: true), isNull, reason: c.log.lines.reversed.take(12).join('\n'));
      expect(await sh('pm path $pkg'), isEmpty);
    } else {
      c.dispose();
      await sh(switch (what) {
        'removed' => 'pm uninstall $pkg',
        'disabled' => 'pm disable-user --user 0 $pkg',
        _ => 'am force-stop $pkg',
      });
      expect(await blue(), isNot('816'), reason: 'still warm');
      // Once connecting while the HDR mode shows, and twice with the warm mode on the screen.
      final elsewhere = what == 'disabled';
      if (elsewhere) await sh('settings put global picture_mode 15');
      final next = c = controller()..openAtLaunch();
      await until(() => next.warmLeft != null, 60, 'seen on connecting');
      expect(next.warmLeft!.here, !elsewhere);
      expect(next.warmLeft!.gone, what != 'stopped');
      if (elsewhere) {
        await sh('settings put global picture_mode 9');
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(await next.lookAgainForColours(), isNull);
        expect(next.warmLeft!.here, isTrue);
      }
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

/// The Night light page's own controller, as the slider drives it.
Future<void> _slider(
  SetupController c,
  Future<String> Function(String) sh,
  Future<void> Function(FutureOr<bool> Function() done, int seconds, String why) until,
  void Function(String) say,
) async {
  c.openEditor();
  final e = EditorController(c), n = e.night;
  Future<int> blue() async => int.parse(await sh('settings get global picture_blue_gain'));
  // The finger moves for half a second and stays on the last value; the time runs from there.
  Future<void> drag(int to, {required int within}) async {
    final from = n.settings.warmth;
    for (var i = 1; i <= 8; i++) {
      n.setWarmth(from + (to - from) * i ~/ 8);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    final t = Stopwatch()..start();
    while (await blue() != to && t.elapsedMilliseconds < 20000) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    say('$from to $to: ${t.elapsedMilliseconds} ms after the finger stopped');
    expect(await blue(), to);
    expect(t.elapsedMilliseconds, lessThan(within));
    expect(n.problem, isNull);
  }

  try {
    n.open();
    await until(() => n.ready && !n.sending, 20, 'the page read the TV');
    // Night light off: the first preview also turns the service on and notes the picture.
    n.setPreview(true);
    await until(() => !n.sending && n.now!.settings.readyAt > 0, 20, 'ready for a preview');
    expect(await blue(), 816, reason: 'nothing shows before the slider moves');
    await Future<void>.delayed(const Duration(seconds: 6)); // as long as it takes to reach for the slider
    await drag(640, within: 7000);
    await drag(520, within: 3500);
    await until(() => n.now!.preview, 10, 'the page says it is a preview');
    await until(() async => await blue() == 816, 30, 'it ended by itself');
    n.setPreview(false);
    await until(() => !n.sending && n.now!.notes.isEmpty, 20, 'nothing is owed');

    n.setUntilTomorrow(true);
    await until(() async => await blue() == 520, 30, 'on until tomorrow');
    await until(() => !n.sending && n.now!.notes.isNotEmpty, 20, 'and the page knows');
    await drag(700, within: 3500);
    await drag(560, within: 3500);
    await drag(800, within: 3500);
    n.setUntilTomorrow(false);
    await until(() async => await sh('settings get global picture_color_temperature') == '3', 30, 'off again');
  } finally {
    n.close();
    e.dispose();
  }
}
