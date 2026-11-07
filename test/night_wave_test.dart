import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/setup/undo_dialog.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/glass.dart';
import 'package:tvsetup/ui/night_wave.dart';

import 'support/fonts.dart';

void main() {
  late SetupEnvironment env;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-wave'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  test('one loop is 30 s: waves move a few pixels and come back where they started', () {
    for (var w = 0; w < 3; w++) {
      expect((waveShift(w, 0) - waveShift(w, 1)).distance, lessThan(1e-9));
      for (var t = 0.0; t < 1; t += 0.01) {
        expect(waveShift(w, t).distance, lessThanOrEqualTo(6.8));
        expect(spotOpacity(w, 0, t), inInclusiveRange(0, 1));
      }
    }
    expect(loopLength, const Duration(seconds: 30));
  });

  test('the glow travels: each highlight on a wave peaks at its own time, in order', () {
    double peak(int spot) {
      var best = 0.0, at = 0.0;
      for (var t = 0.0; t < 1; t += 0.001) {
        final o = spotOpacity(0, spot, t);
        if (o > best) (best, at) = (o, t);
      }
      return at;
    }

    // Around the loop, each highlight peaks a third of a loop (10 s) after the one before it.
    double gap(double a, double b) => (b - a) % 1;
    expect(gap(peak(0), peak(1)), closeTo(1 / 3, 0.01));
    expect(gap(peak(1), peak(2)), closeTo(1 / 3, 0.01));
  });

  Future<SetupController> show(WidgetTester t, {bool reduceMotion = false}) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = SetupController(env)..step = SetupStep.done;
    await t.pumpWidget(
      TvSetupApp(
        env: env,
        controller: c,
        a11y: A11yPrefs(reduceMotion: reduceMotion),
      ),
    );
    await t.pump();
    return c;
  }

  bool running(WidgetTester t) => (t.state(find.byType(NightWave)) as dynamic).running as bool;

  testWidgets('setup cards never blur live: they sample the blurred copy', (t) async {
    await show(t);
    expect(find.byType(Glass), findsWidgets);
    expect(find.descendant(of: find.byType(NightWave), matching: find.byType(BackdropFilter)), findsNothing);
  });

  testWidgets('it moves, and stops when the window loses focus', (t) async {
    await show(t);
    expect(running(t), isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(running(t), isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(running(t), isTrue);
  });

  testWidgets('it stays still with reduced motion', (t) async {
    await show(t, reduceMotion: true);
    expect(running(t), isFalse);
  });

  testWidgets('it stays still while a dialog is open over it', (t) async {
    final c = await show(t);
    showUndoDialog(t.element(find.byType(NightWave)), c);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(running(t), isFalse);
  });

  testWidgets('the blurred copy matches the window, at half size', (t) async {
    final copy = (await t.runAsync(() => renderBlurredNightWave(const Size(1440, 900))))!;
    expect([copy.image.width, copy.image.height], [720, 450]);
    expect(copy.scale, 0.5);
  });
}
