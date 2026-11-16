// Profiling on a real phone: built with --dart-define=TVSETUP_PROFILE=true (profile builds only), the app turns parts
// of the screen off one after another, forces 30 frames a second, and prints each variant's frame times to logcat
// ("PROFILE ..."), so a phone's slow part can be found by difference. In every other build [profiling] is a const
// false and all of this is compiled out.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const profiling = bool.fromEnvironment('TVSETUP_PROFILE');

abstract final class Knobs {
  static bool noShadows = false;
  static bool noWave = false;
  static bool waveBaseOnly = false;
  static bool noGlass = false;
  static bool hideUi = false;
  static bool noMiniTv = false;
  static bool noWallpaper = false;
  static bool miniNoDock = false;
  static bool miniNoGlow = false;
  static bool miniNoSlab = false;
  static bool miniNoFrame = false;
  static bool miniNoText = false;
  static bool noPicks = false;
  static bool noSheet = false;

  /// Stops what a variant started (a timer moving the sheet, say).
  static final cleanups = <void Function()>[];

  static void reset() {
    noShadows = noWave = waveBaseOnly = noGlass = hideUi = noMiniTv = noWallpaper = false;
    miniNoDock = miniNoGlow = miniNoSlab = miniNoFrame = miniNoText = noPicks = noSheet = false;
    for (final c in cleanups) {
      c();
    }
    cleanups.clear();
  }
}

/// Runs [variants] in turn, [each] long, and prints each one's frame times. One run at a time.
class ProfileRun {
  static bool _running = false;

  static Future<void> start(
    String name,
    List<(String, void Function())> variants, {
    Duration each = const Duration(seconds: 12),
  }) async {
    if (!profiling || _running) return;
    _running = true;
    final raster = <int>[], build = <int>[];
    void take(List<ui.FrameTiming> ts) {
      for (final t in ts) {
        raster.add(t.rasterDuration.inMicroseconds);
        build.add(t.buildDuration.inMicroseconds);
      }
    }

    final force = Timer.periodic(
      const Duration(milliseconds: 33),
      (_) => SchedulerBinding.instance.scheduleForcedFrame(),
    );
    SchedulerBinding.instance.addTimingsCallback(take);
    const screen = MethodChannel('tvsetup/android');
    await screen.invokeMethod<void>('keepScreenOn', {'on': true}).catchError((_) {});
    print('PROFILE $name: start');
    for (final (label, set) in variants) {
      Knobs.reset();
      set();
      _refreshAll();
      // Let the change settle (pictures re-recorded, images decoded) before measuring.
      await Future<void>.delayed(const Duration(seconds: 2));
      raster.clear();
      build.clear();
      await Future<void>.delayed(each);
      final r = [...raster]..sort(), b = [...build]..sort();
      double avg(List<int> l) => l.isEmpty ? 0 : l.reduce((a, c) => a + c) / l.length / 1000;
      double p95(List<int> l) => l.isEmpty ? 0 : l[(l.length * 0.95).floor().clamp(0, l.length - 1)] / 1000;
      print(
        'PROFILE $name | $label | frames ${r.length} | raster avg ${avg(r).toStringAsFixed(1)} '
        'p95 ${p95(r).toStringAsFixed(1)} max ${(r.isEmpty ? 0 : r.last / 1000).toStringAsFixed(1)} | '
        'build avg ${avg(b).toStringAsFixed(1)} | over 8 ms ${r.where((x) => x > 8000).length}',
      );
    }
    Knobs.reset();
    _refreshAll();
    force.cancel();
    SchedulerBinding.instance.removeTimingsCallback(take);
    await screen.invokeMethod<void>('keepScreenOn', {'on': false}).catchError((_) {});
    print('PROFILE $name: done');
    _running = false;
  }

  static void _refreshAll() {
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
    void repaint(RenderObject r) {
      r.markNeedsPaint();
      r.visitChildren(repaint);
    }

    final root = WidgetsBinding.instance.rootElement?.renderObject;
    if (root != null) repaint(root);
  }
}
