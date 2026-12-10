// Compares the mini TV with the real launcher: for every shipped theme, the mini TV is drawn at the TV's size
// (1920 x 1080) with the same time and the same apps tv-preview had, and set against a screenshot of the launcher
// (test/launcher_shots). It reports how close they are, overall and by part of the screen, and fails if either
// theme falls below the floors set here. The renders and difference pictures go to build/mini_tv_match/.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/editor/mini_apps.dart';
import 'package:tvsetup/editor/mini_tv.dart';

import 'support/fonts.dart';

/// tv-preview's apps: YouTube's banner (its logo painted out, see [paintedOut]), its stand-in apps, and the row under
/// the dock (its top edge shows).
const tvPreviewApps = [
  MiniApp('com.google.android.youtube.tv', 'YouTube', Color(0xFFFF0000), banner: Color(0xFFF9F9F9)),
  MiniApp('stand.one', 'App One', Color(0xFFD42A2A), mark: MiniMark.ring),
  MiniApp('stand.three', 'App Three', Color(0xFFDB7D29), mark: MiniMark.ring),
  MiniApp('stand.four', 'App Four', Color(0xFF29A2D6), mark: MiniMark.ring),
  MiniApp('stand.five', 'App Five', Color(0xFFD62A5E), mark: MiniMark.ring),
  MiniApp('stand.six', 'App Six', Color(0xFF2D6FD9), mark: MiniMark.ring),
  MiniApp('stand.seven', 'App Seven', Color(0xFF7B797A), banner: Color(0xFF3A3839)),
  MiniApp('stand.eight', 'App Eight', Color(0xFF00668B), mark: MiniMark.ring),
  MiniApp('stand.nine', 'App Nine', Color(0xFFF5F5F5), banner: Color(0xFFF5F5F5)),
  MiniApp('stand.ten', 'App Ten', Color(0xFFDADCE0), banner: Color(0xFFDADCE0)),
];

/// Parts of the screen, in dp (the screenshots are at 2 px per dp).
const regions = {
  'whole screen': Rect.fromLTWH(0, 0, 960, 540),
  'header (clock, date, pills)': Rect.fromLTWH(0, 0, 960, 110),
  'wallpaper and app name': Rect.fromLTWH(0, 110, 960, 255),
  'dock (band, tiles, glass)': Rect.fromLTWH(0, 365, 960, 115),
  'row under the dock': Rect.fromLTWH(0, 480, 960, 60),
};

/// Brand marks painted out of the screenshots, in screenshot pixels: YouTube's logo on its banner, and the top of
/// the Android robot on an emulator app's icon in the row under the dock. Each row of a box takes the colour that row
/// has at x = sampleX. The mini TV's render is painted the same way before the comparison, so neither side shows a
/// mark there.
/// On the Glass theme's shot, YouTube's logo on its icon tile (the tile's white at x = 400).
const paintedOut = {
  'dusk-peaks': _classicMarks,
  'ruska': _classicMarks,
  'glass': [(left: 408, top: 876, right: 490, bottom: 934, sampleX: 400)],
  'glass-shine': [(left: 408, top: 876, right: 490, bottom: 934, sampleX: 400)],
};

/// Shots of a shipped theme with a change: the theme they're of, and the change (glass_shine 40: the edges on the
/// glass digits and the gloss on every tile).
const themeOf = {'glass-shine': 'glass'};
const changes = {
  'glass-shine': {'glass_shine': 40},
};
const _classicMarks = [
  (left: 175, top: 805, right: 420, bottom: 882, sampleX: 165),
  (left: 913, top: 1040, right: 1006, bottom: 1080, sampleX: 914),
];

/// When each screenshot was taken (the launcher's clock shows it), and how many of tv-preview's apps are on the dock's
/// list (the glass dock puts only those before Settings and More apps).
final shotAt = {
  'dusk-peaks': DateTime(2026, 11, 9, 10, 55),
  'ruska': DateTime(2026, 11, 9, 10, 55),
  'glass': DateTime(2026, 12, 10, 20, 44),
  'glass-shine': DateTime(2026, 12, 10, 20, 44),
};
const docked = {'glass': 5, 'glass-shine': 5};

void paintOutMarks(Uint8List rgba, int width, String id) {
  for (final box in paintedOut[id]!) {
    for (var y = box.top; y < box.bottom; y++) {
      final ref = (y * width + box.sampleX) * 4;
      for (var x = box.left; x < box.right; x++) {
        final i = (y * width + x) * 4;
        for (var c = 0; c < 4; c++) {
          rgba[i + c] = rgba[ref + c];
        }
      }
    }
  }
}

class Match {
  Match(this.meanDiff, this.close, this.psnr);

  /// Mean absolute difference per channel, 0 to 255.
  final double meanDiff;

  /// Share of pixels whose every channel is within 24 of the launcher's.
  final double close;
  final double psnr;

  @override
  String toString() =>
      '${(close * 100).toStringAsFixed(1).padLeft(5)} % of pixels close, '
      'mean difference ${meanDiff.toStringAsFixed(1).padLeft(4)}/255, PSNR ${psnr.toStringAsFixed(1)} dB';
}

Match compare(Uint8List a, Uint8List b, int width, Rect r, Uint8List? diff) {
  var sum = 0, sq = 0.0, close = 0, n = 0;
  for (var y = (r.top * 2).round(); y < (r.bottom * 2).round(); y++) {
    for (var x = (r.left * 2).round(); x < (r.right * 2).round(); x++) {
      final i = (y * width + x) * 4;
      var worst = 0;
      for (var k = 0; k < 3; k++) {
        final d = (a[i + k] - b[i + k]).abs();
        sum += d;
        sq += d * d;
        if (d > worst) worst = d;
      }
      if (worst <= 24) close++;
      if (diff != null) {
        final v = (worst * 4).clamp(0, 255);
        diff[i] = v;
        diff[i + 1] = v ~/ 3;
        diff[i + 2] = 0;
        diff[i + 3] = 255;
      }
      n++;
    }
  }
  final mse = sq / (n * 3);
  return Match(sum / (n * 3), close / n, mse == 0 ? 99 : 10 * math.log(255 * 255 / mse) / math.ln10);
}

extension on ui.Image {
  Future<Uint8List> rgba() async => (await toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
}

Future<void> savePng(String path, Uint8List rgba, int w, int h) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final desc = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
  final image = (await (await desc.instantiateCodec()).getNextFrame()).image;
  final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(png);
}

/// What each theme must keep: the share of close pixels, overall and in the dock, where the Adjust settings show.
/// Set just under what the first version reached (96.8 % and 92.8 %); what's left is the wallpaper's 16-bit decode on
/// the TV, the edges of text, and app artwork the mini TV can't have.
const floors = {
  'dusk-peaks': (whole: 0.96, dock: 0.92),
  'ruska': (whole: 0.96, dock: 0.92),
  // The glass dock's first version reached 98.3 % and 95.1 %; with glass digits and shine 40, 98.2 % and 95.4 %.
  'glass': (whole: 0.97, dock: 0.94),
  'glass-shine': (whole: 0.97, dock: 0.94),
};

void main() {
  setUpAll(loadFonts);
  final report = <String>[];
  tearDownAll(() {
    final text = report.join('\n');
    File('build/mini_tv_match/report.txt')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('$text\n');
    // ignore: avoid_print
    print(text);
  });

  for (final id in floors.keys) {
    testWidgets('the mini TV matches the launcher on tv-preview: $id', (t) async {
      t.view.physicalSize = const Size(1920, 1080);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final dir = 'assets/themes/${themeOf[id] ?? id}';
      final config = {
        ...jsonDecode(File('$dir/config.json').readAsStringSync()) as Map<String, Object?>,
        ...?changes[id],
      };
      final wallpaper = MemoryImage(File('$dir/wallpaper.jpg').readAsBytesSync());
      final strip = File('$dir/scene/glass.jpg'), rim = File('$dir/scene/glass-rim.png');
      final glass = strip.existsSync() ? (strip: strip.readAsBytesSync(), rim: rim.readAsBytesSync()) : null;
      final clockFile = File('$dir/scene/clock-glass.jpg');
      final clockGlass = clockFile.existsSync() ? clockFile.readAsBytesSync() : null;
      final key = GlobalKey();
      await t.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(960, 540), devicePixelRatio: 2),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: RepaintBoundary(
              key: key,
              child: MiniTv(
                config: config,
                wallpaper: wallpaper,
                apps: tvPreviewApps,
                now: shotAt[id],
                use24h: false,
                frame: false,
                glass: glass,
                clockGlass: clockGlass,
                docked: docked[id],
              ),
            ),
          ),
        ),
      );
      await t.runAsync(() async {
        await precacheImage(wallpaper, key.currentContext!);
      });
      // The glass pictures are decoded by the engine: each step needs real time, then a frame to go on.
      for (var i = 0; glass != null && i < 6; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await t.pump();
      }
      await t.pump();
      await t.pump(const Duration(seconds: 1));

      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final results = await t.runAsync(() async {
        final mine = await boundary.toImage(pixelRatio: 2);
        final shot = (await (await ui.instantiateImageCodec(
          File('test/launcher_shots/$id.png').readAsBytesSync(),
        )).getNextFrame()).image;
        expect([mine.width, mine.height], [shot.width, shot.height]);
        final a = await mine.rgba(), b = await shot.rgba();
        paintOutMarks(a, mine.width, id);
        final diff = Uint8List(a.length);
        final out = {
          for (final e in regions.entries)
            e.key: compare(a, b, mine.width, e.value, e.key == 'whole screen' ? diff : null),
        };
        await savePng('build/mini_tv_match/$id-mini-tv.png', a, mine.width, mine.height);
        await savePng('build/mini_tv_match/$id-difference.png', diff, mine.width, mine.height);
        return out;
      });
      report.add('$id:');
      for (final e in results!.entries) {
        report.add('  ${e.key.padRight(28)} ${e.value}');
      }
      expect(results['whole screen']!.close, greaterThanOrEqualTo(floors[id]!.whole));
      expect(results['dock (band, tiles, glass)']!.close, greaterThanOrEqualTo(floors[id]!.dock));
    });
  }
}
