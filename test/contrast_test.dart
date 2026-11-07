// Path labels sit straight on the wallpaper, so their contrast depends on the picture. This renders the setup screen
// on both shipped themes at three window sizes and several steps, twice: once with the labels' letters hidden but their
// shadows drawn (what the letters sit on), once as shown. The pixels that change are the letters. At those pixels
// the label's colour (white, 80% for finished steps) is blended over the first render as Flutter does, and the worst
// 5% must still reach 4.5:1, WCAG's level for text this size.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/setup/setup_flow.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/dotted_path.dart';
import 'package:tvsetup/ui/wallpaper_tone.dart';

import 'support/fonts.dart';

double _linear(double c) => c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
double luminance(double r, double g, double b) =>
    0.2126 * _linear(r / 255) + 0.7152 * _linear(g / 255) + 0.0722 * _linear(b / 255);
double ratio(double a, double b) => (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);

void main() {
  late SetupEnvironment env;
  setUpAll(() async {
    await loadFonts();
    final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-contrast'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: themes,
      wallpaperLuminance: {for (final t in themes) t.manifest.id: await measureLuminance(t.files['wallpaper.jpg']!)},
    );
  });
  tearDown(() => DottedPath.debugHideLabelGlyphs = false);

  const sizes = [Size(1440, 900), Size(960, 640), Size(1920, 1080)];
  // Find TV and Done have no finished steps or nothing to come; these three cover every label in each state.
  const steps = [SetupStep.allow, SetupStep.review, SetupStep.done];

  for (final themeIndex in [0, 1]) {
    for (final size in sizes) {
      testWidgets('path labels on theme $themeIndex at ${size.width.toInt()}x${size.height.toInt()}', (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final worst = <String>[];
        for (final step in steps) {
          // Two fresh renders of the same screen: letters hidden (shadows only), then letters shown.
          Future<(ui.Image, ByteData)> render({required bool hideLetters}) async {
            DottedPath.debugHideLabelGlyphs = hideLetters;
            final c = SetupController(env)
              ..selectedTheme = env.themes[themeIndex]
              ..step = step;
            await t.pumpWidget(const SizedBox());
            await t.pumpWidget(TvSetupApp(env: env, controller: c, a11y: const A11yPrefs(reduceMotion: true)));
            await t.runAsync(() => precacheImage(wallpaperOf(c.selectedTheme), t.element(find.byType(SetupFlow))));
            await t.pump(const Duration(seconds: 1));
            final image = (await t.runAsync(() => captureImage(t.element(find.byType(SetupFlow)))))!;
            final px = (await t.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
            return (image, px);
          }

          final (image, behind) = await render(hideLetters: true);
          final (_, shown) = await render(hideLetters: false);
          final origin = t.getTopLeft(find.byType(SetupFlow));
          for (final s in SetupStep.values) {
            final label = find.descendant(of: find.byType(DottedPath), matching: find.text(s.label));
            if (label.evaluate().isEmpty) continue;
            final r = t.getRect(label).shift(-origin);
            final finished = s.index < step.index;
            final a = finished ? DottedPath.finishedOpacity : 1.0;
            final cs = <double>[];
            for (var y = r.top.floor(); y < r.bottom.ceil(); y++) {
              for (var x = r.left.floor(); x < r.right.ceil(); x++) {
                if (x < 0 || y < 0 || x >= image.width || y >= image.height) continue;
                final i = (y * image.width + x) * 4;
                double ch(ByteData d, int k) => d.getUint8(i + k).toDouble();
                final under = luminance(ch(behind, 0), ch(behind, 1), ch(behind, 2));
                // Only where a letter is: the shown render is clearly lighter there than what's behind.
                if (luminance(ch(shown, 0), ch(shown, 1), ch(shown, 2)) - under < 0.15) continue;
                final mix = [for (var k = 0; k < 3; k++) a * 255 + (1 - a) * ch(behind, k)];
                cs.add(ratio(luminance(mix[0], mix[1], mix[2]), under));
              }
            }
            expect(cs.length, greaterThan(20), reason: 'no letters found for ${s.label}');
            cs.sort();
            // The 5th percentile: the worst the letters get, leaving out stray edge pixels.
            final c5 = cs[(cs.length * 0.05).floor()];
            worst.add(
              '${env.themes[themeIndex].manifest.id} ${step.name} "${s.label}" ${finished ? '(finished)' : ''}: '
              '${c5.toStringAsFixed(1)}:1',
            );
            expect(c5, greaterThanOrEqualTo(4.5), reason: worst.last);
          }
        }
        // ignore: avoid_print
        print(worst.join('\n'));
      });
    }
  }
}
