// The TV's app pictures in the editor, against an emulator (never a real TV), through the app's own controllers:
// connect, Model check (which reads the pictures when the launcher has them), then the editor rendered with them.
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> EMU_SUPPORT=<folder kept between runs> \
//   EMU_EXPECT=none|read|kept EMU_LABELS=launcher|package EMU_SHOT=<png> flutter test tool/emulator_art_test.dart
//
// none: the launcher is older than 2.8, so nothing is asked and nothing appears in its theme folder. read: pictures
// are read from the TV. kept: a second run shows the pictures kept on this computer and asks the TV for none. Labels
// come from the launcher (2.9 and later) or from package info. It changes nothing on the TV.
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/editor/mini_tv.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import '../test/support/fonts.dart';
import 'emulator_run.dart' show pemKey;

void main() {
  testWidgets('app pictures from the emulator in the editor', (t) async {
    final e0 = Platform.environment;
    final host = e0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(e0['EMU_PORT'] ?? '5561');
    final expectWhat = e0['EMU_EXPECT'] ?? 'read';
    await loadFonts();
    final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
    final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    final env = SetupEnvironment(
      supportFolder: Directory(e0['EMU_SUPPORT']!)..createSync(recursive: true),
      secrets: MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(pemKey(e0['EMU_PEM']!)),
      launcher: launcher,
      launcherApk: File('assets/launcher/launcher.apk').readAsBytesSync(),
      themes: themes,
      fixedTime: DateTime(2026, 11, 10, 20, 15),
    );
    final c = SetupController(env);
    final shown = <int>[];
    c.addListener(() {
      if (shown.isEmpty || shown.last != c.appArt.length) shown.add(c.appArt.length);
    });
    await t.runAsync(() async {
      await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
      expect(c.connected, isTrue);
      await c.refreshAppArt(); // the run Model check started, and one more that finds nothing left to read
    });
    for (final l in c.log.lines.where(
      (l) => l.contains('app art') || l.contains('app labels') || l.contains('model:'),
    )) {
      print(l);
    }
    print('pictures shown, in order: $shown; now ${c.appArt.keys.toList()}');
    final apps = c.profile!.info.tvApps;
    switch (expectWhat) {
      case 'none':
        expect(c.appArt, isEmpty);
        expect(c.log.lines.where((l) => l.contains('has none, letter tiles')), isNotEmpty);
      case 'read':
        expect(c.appArt, isNotEmpty);
        expect(c.log.lines.where((l) => l.contains('read from the TV')), isNotEmpty);
      case 'kept':
        expect(shown, [0, c.appArt.length], reason: 'none before Model check, then all the kept ones at once');
        expect(c.log.lines.where((l) => l.contains('kept on this computer')), isNotEmpty);
        expect(c.log.lines.where((l) => l.contains('read from the TV')), isEmpty, reason: 'each is read once per TV');
    }
    print('TV apps: $apps');
    print('labels: ${c.appLabels}');
    final labelsFrom = e0['EMU_LABELS'];
    if (labelsFrom != null) {
      expect(c.appLabels, isNotEmpty);
      final from = labelsFrom == 'launcher' ? 'from the launcher' : 'from package info';
      expect(c.log.lines.where((l) => l.contains('app labels:') && l.contains(from)), isNotEmpty);
    }

    // The editor as it opens after setup, with the pictures.
    final shot = e0['EMU_SHOT'];
    if (shot == null) return;
    c
      ..step = SetupStep.done
      ..editing = true;
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(TvSetupApp(env: env, controller: c));
    await t.runAsync(() async {
      final context = t.element(find.byType(TvSetupApp));
      for (final th in themes) {
        await precacheImage(wallpaperOf(th), context);
      }
      await Future<void>.delayed(const Duration(milliseconds: 500)); // the pictures decode off the UI thread
    });
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump(const Duration(milliseconds: 100));
    }
    final tv = t.widget<MiniTv>(find.byType(MiniTv));
    print('mini TV: ${tv.apps.length} apps, ${tv.art.length} with the TV\'s picture');
    print('mini TV order: ${[for (final a in tv.apps) a.name].join(' | ')}');
    await t.runAsync(() async {
      final img = await captureImage(find.byType(TvSetupApp).evaluate().single);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File(shot)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
    print('editor screenshot: $shot');
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
