import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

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
import 'package:tvsetup/platform/power.dart';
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

  NightWaveState wave(WidgetTester t) => t.state<NightWaveState>(find.byType(NightWave));
  bool running(WidgetTester t) => wave(t).running;
  tearDown(() => powerSaving.value = false);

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

  for (final hz in [60, 120]) {
    testWidgets('the background updates about 30 times a second at $hz Hz', (t) async {
      await show(t);
      final w = wave(t)..debugUpdates = 0;
      for (var i = 0; i < hz; i++) {
        await t.pump(Duration(microseconds: 1000000 ~/ hz));
      }
      expect(w.debugUpdates, inInclusiveRange(28, 34));
    });
  }

  group('on a phone', () {
    Future<NightWaveState> phone(WidgetTester t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: NightWave(phone: true, child: SizedBox.expand()),
        ),
      );
      await t.pump();
      return wave(t);
    }

    testWidgets('it updates 30 times a second from a timer, and asks for no frames in between', (t) async {
      final w = (await phone(t))..debugUpdates = 0;
      expect(w.running, isTrue);
      var asked = 0;
      for (var i = 0; i < 120; i++) {
        await t.pump(const Duration(microseconds: 1000000 ~/ 120));
        if (t.binding.hasScheduledFrame) asked++;
      }
      expect(w.debugUpdates, inInclusiveRange(28, 34));
      // Only the timer's own updates ask for a frame; a ticker would ask on all 120.
      expect(asked, lessThanOrEqualTo(34));
    });

    testWidgets('its layers carry the thin lines too, so a frame strokes no path', (t) async {
      final w = await phone(t);
      await t.runAsync(w.debugPrepare);
      final l = w.debugLayers!;
      expect(l.coresBaked, isTrue);
      // Half resolution: 1080 x 2400 pixels at 2.75 per dp is 393 x 873 dp, drawn at 1.375 pixels per dp.
      expect(l.base.image.width, (1080 / 2).ceil());
      final rec = ui.PictureRecorder();
      final c = _CountingCanvas(Canvas(rec));
      paintNightWaveFrame(c, l, 0.3);
      rec.endRecording().dispose();
      expect(c.paths, 0);
      expect(c.images, greaterThan(0));
    });

    testWidgets('a still background stops the timer', (t) async {
      final w = await phone(t);
      lowEndDevice.value = '2.4 GB of memory';
      addTearDown(() => lowEndDevice.value = null);
      await t.pump();
      expect(w.running, isFalse);
    });
  });

  testWidgets('it stands still while the computer saves power, and moves again after', (t) async {
    await show(t);
    powerSaving.value = true;
    await t.pump();
    expect(running(t), isFalse);
    powerSaving.value = false;
    await t.pump();
    expect(running(t), isTrue);
  });

  test('Low Power Mode or a battery under 20% saves power', () {
    expect(savesPower(lowPowerMode: true, batteryPercent: 90), isTrue);
    expect(savesPower(lowPowerMode: false, batteryPercent: 19), isTrue);
    expect(savesPower(lowPowerMode: false, batteryPercent: 20), isFalse);
    expect(savesPower(lowPowerMode: false), isFalse, reason: 'a Mac without a battery');
  });

  testWidgets('drawing above 12 ms for 10 s freezes it, and the log says so', (t) async {
    final c = await show(t);
    final w = wave(t);
    for (var ms = 0; ms <= 9900; ms += 33) {
      w.debugSample(const Duration(milliseconds: 15), Duration(milliseconds: ms));
    }
    expect(w.frozen, isFalse, reason: 'not yet 10 s');
    w.debugSample(const Duration(milliseconds: 9), const Duration(milliseconds: 9950));
    for (var ms = 10000; ms <= 19000; ms += 33) {
      w.debugSample(const Duration(milliseconds: 15), Duration(milliseconds: ms));
    }
    expect(w.frozen, isFalse, reason: 'one fast frame starts the count again');
    for (var ms = 19033; ms <= 20100; ms += 33) {
      w.debugSample(const Duration(milliseconds: 15), Duration(milliseconds: ms));
    }
    expect(w.frozen, isTrue);
    expect(running(t), isFalse);
    expect(c.log.lines.last, contains('drawing stayed above 12 ms for 10 s'));
  });

  test('the faster frames look the same as drawing everything directly', () async {
    const s = Size(960, 600);
    final layers = await renderNightWaveLayers(s, 2);
    Future<List<int>> px(void Function(Canvas) p) async {
      final r = ui.PictureRecorder();
      p(Canvas(r)..scale(2));
      final i = await r.endRecording().toImage(1920, 1200);
      return (await i.toByteData())!.buffer.asUint8List();
    }

    for (final at in [0.0, 0.4, 0.75]) {
      final a = await px((c) => paintNightWaveDirect(c, s, at));
      final b = await px((c) => paintNightWaveFrame(c, layers, at));
      final d = <int>[];
      for (var i = 0; i < a.length; i += 4) {
        d.add([for (var k = 0; k < 3; k++) (a[i + k] - b[i + k]).abs()].reduce(math.max));
      }
      d.sort();
      final mean = d.reduce((x, y) => x + y) / d.length;
      expect(mean, lessThan(1.2), reason: 'at $at');
      expect(d[(d.length * 0.99).floor()], lessThanOrEqualTo(4), reason: 'at $at');
    }
    layers.dispose();
  });
}

/// Counts what a frame draws.
class _CountingCanvas implements Canvas {
  _CountingCanvas(this._c);
  final Canvas _c;
  int paths = 0, images = 0;

  @override
  void drawPath(Path path, Paint paint) {
    paths++;
    _c.drawPath(path, paint);
  }

  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) {
    images++;
    _c.drawImageRect(image, src, dst, paint);
  }

  @override
  void save() => _c.save();

  @override
  void restore() => _c.restore();

  @override
  void translate(double dx, double dy) => _c.translate(dx, dy);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('a frame drew ${i.memberName}');
}
