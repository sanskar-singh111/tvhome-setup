// Frame times of the editor's mini TV on this computer, with letter tiles and with the TV's app pictures, put through
// the app's own slow-frame rule (FrameStats.slowLine, 8 ms). Not part of the test suite: it times this machine.
//
//   flutter test tool/editor_frames_test.dart
//
// Each frame is built and painted as in the app (build), then the whole window is rasterized on the CPU (raster).
// A real build rasterizes on the GPU, so raster here is the pessimistic side; what matters is letters against
// pictures under the same conditions: the pictures arriving, six Adjust changes, a theme switch and a focus glide.
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/editor/app_art_images.dart';
import 'package:tvsetup/editor/mini_apps.dart';
import 'package:tvsetup/editor/mini_tv.dart';
import 'package:tvsetup/platform/frame_stats.dart';

import '../test/support/app_pictures.dart';
import '../test/support/fonts.dart';

void main() {
  testWidgets('editor frame times, letters against pictures', (t) async {
    await loadFonts();
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 2; // a Retina screen, the heavier case
    addTearDown(t.view.reset);
    final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    final walls = {for (final th in themes) th.manifest.id: MemoryImage(th.files['wallpaper.jpg']!)};
    // Thirteen apps like tv-preview's, as the editor lists them.
    final apps = MiniApps.forTv(const [
      'com.android.tv.settings',
      'com.android.vending',
      'com.google.android.youtube.tv',
      'com.disney.disneyplus',
      'com.amazon.amazonvideo.livingroom',
      'com.apple.atve.androidtv.appletv',
      'com.mitv.tvhome.mitvplus',
      'com.netflix.ninja',
      'com.sonyliv',
      'com.spotify.tv.android',
      'in.startv.hotstar',
      'stand.video.audio',
      'stand.video.session',
    ]);
    final images = AppArtImages();
    await t.runAsync(() async => images.update(await appPictures(apps)));

    Widget tv(Map<String, Object?> config, String theme, Map<String, ui.Image> art) => MediaQuery(
      data: const MediaQueryData(size: Size(1440, 900)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 850,
            child: MiniTv(config: config, wallpaper: walls[theme], apps: apps, art: art, now: DateTime(2026, 11, 10)),
          ),
        ),
      ),
    );

    final stats = FrameStats((_) {}, budgetMs: 8);
    var frame = 0;
    Future<({List<double> build, List<double> raster, List<double> dock, List<String> slow})> run(
      Map<String, ui.Image> art,
    ) async {
      final build = <double>[], raster = <double>[], dock = <double>[], slow = <String>[];
      Future<void> step(Widget? w, String what, {Duration d = const Duration(milliseconds: 16)}) async {
        stats.note(what, frame: frame);
        final sw = Stopwatch()..start();
        if (w != null) {
          await t.pumpWidget(w, duration: d);
        } else {
          await t.pump(d);
        }
        final b = sw.elapsedMicroseconds / 1000;
        final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
        final r = await t.runAsync(() async {
          final s = Stopwatch()..start();
          final img = await layer.toImage(const Rect.fromLTWH(0, 0, 1440, 900), pixelRatio: 2);
          img.dispose();
          return s.elapsedMicroseconds / 1000;
        });
        // The dock's own layer (a RepaintBoundary): the only one the pictures touch.
        final dockBox = t.renderObject<RenderRepaintBoundary>(
          find
              .ancestor(
                of: find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter}'.contains('_DockPainter')),
                matching: find.byType(RepaintBoundary),
              )
              .first,
        );
        final dk = await t.runAsync(() async {
          final s = Stopwatch()..start();
          final img = await dockBox.toImage(pixelRatio: 2);
          img.dispose();
          return s.elapsedMicroseconds / 1000;
        });
        dock.add(dk!);
        frame++;
        build.add(b);
        raster.add(r!);
        final line = stats.slowLine(frame, b, r);
        if (line != null) slow.add(line);
      }

      final dusk = themes[0].config, ruska = themes[1].config;
      // Settle with letters, wallpapers decoded and baked, as the editor is a moment after it opens.
      await t.pumpWidget(tv(dusk, 'dusk-peaks', const {}));
      await t.runAsync(() async {
        for (final w in walls.values) {
          await precacheImage(w, t.element(find.byType(MiniTv)));
        }
      });
      for (var i = 0; i < 40; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 16));
      }
      build.clear();
      raster.clear();
      dock.clear();
      await step(tv(dusk, 'dusk-peaks', const {}), 'warm frame, letters');
      await step(tv(dusk, 'dusk-peaks', art), 'app pictures shown');
      for (final o in [30, 45, 60, 75, 90, 100]) {
        await step(tv({...dusk, 'dock_opacity': o}, 'dusk-peaks', art), 'adjust dock_opacity = $o');
      }
      await step(tv(ruska, 'ruska', art), 'theme ruska');
      await step(null, 'theme ruska, next frame');
      await step(tv({...ruska, 'focus_overshoot': true}, 'ruska', art), 'adjust focus_overshoot = true');
      for (var i = 0; i < 60; i++) {
        await step(null, 'focus glide');
      }
      return (build: build, raster: raster, dock: dock, slow: slow);
    }

    String sum(List<double> v) {
      final s = [...v]..sort();
      return 'avg ${(s.reduce((a, b) => a + b) / s.length).toStringAsFixed(2)} '
          'p95 ${s[((s.length - 1) * 0.95).round()].toStringAsFixed(2)} max ${s.last.toStringAsFixed(2)} ms';
    }

    // Twice each, alternating, so a warm-up doesn't favour one.
    final results = <String, List<({List<double> build, List<double> raster, List<double> dock, List<String> slow})>>{};
    for (final round in [1, 2, 3, 4]) {
      for (final kind in ['letters', 'pictures']) {
        await t.pumpWidget(const SizedBox());
        await t.pump();
        (results[kind] ??= []).add(await run(kind == 'letters' ? const {} : images.images));
        print('round $round $kind done');
      }
    }
    for (final e in results.entries) {
      final r = e.value.last;
      print('${e.key.padRight(8)} ${r.build.length} frames  build ${sum(r.build)}  raster (CPU) ${sum(r.raster)}');
      print('         dock layer raster (CPU) ${sum(r.dock)}');
      for (final run in e.value) {
        print(
          '         frames 1-4 build (2nd: the pictures arrive): ${run.build.take(4).map((x) => x.toStringAsFixed(1)).join(', ')} ms; '
          'over 8: ${[for (var i = 0; i < run.build.length; i++)
            if (run.build[i] > 8) i].join(', ')}',
        );
      }
      print(
        '         build over 8 ms: ${r.build.where((b) => b > 8).length}; '
        'slow frames by the app\'s rule with the CPU raster: ${r.slow.length}',
      );
      for (final l in r.slow.take(6)) {
        print('           $l');
      }
    }
    images.dispose();
    await t.pumpWidget(const SizedBox());
    exitCode = 0;
  }, timeout: const Timeout(Duration(minutes: 5)));
}
