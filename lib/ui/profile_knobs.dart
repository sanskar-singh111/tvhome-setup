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

  /// The mini TV always drawn live (still_picture.dart); fixed for the whole run by TVSETUP_NO_STILL.
  static const noStill = bool.fromEnvironment('TVSETUP_NO_STILL');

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

/// Touch profiling (profile builds made with TVSETUP_PROFILE=true and TVSETUP_TOUCH=true): no variants and no forced
/// frames; real touches (adb input from a computer, or a finger) drive the screen, and each frame is printed with what
/// the editor was doing as it was built ("PROFILE fr activity:build:raster:total;..." in microseconds), for a script
/// to sum up. Activities: "tabs" (the page names scrolling), "switch" (the half second after a page change),
/// "picker" (the page picker opening or closing), "sheet" (the sheet moving), "touch" (anything else under a finger).
const touchProfiling = profiling && bool.fromEnvironment('TVSETUP_TOUCH');

abstract final class TouchProfile {
  static final _held = <String, DateTime>{};
  static final _on = <String>{};
  static final _byFrame = <int, String>{};
  static bool _started = false;

  static const _order = ['switch', 'picker', 'tabs', 'sheet', 'touch'];

  /// [activity] for the next [hold].
  static void mark(String activity, [Duration hold = const Duration(milliseconds: 500)]) {
    if (!touchProfiling) return;
    _held[activity] = DateTime.now().add(hold);
    SchedulerBinding.instance.scheduleFrame();
  }

  /// [activity] from now until [on] is false.
  static void set(String activity, bool on) {
    if (!touchProfiling) return;
    on ? _on.add(activity) : _on.remove(activity);
  }

  /// A line in the recording (a state change, say).
  static void note(String line) {
    if (touchProfiling) print('PROFILE $line');
  }

  static String _now() {
    final t = DateTime.now();
    for (final a in _order) {
      if (_on.contains(a) || (_held[a]?.isAfter(t) ?? false)) return a;
    }
    return 'idle';
  }

  static void start() {
    if (!touchProfiling || _started) return;
    _started = true;
    const screen = MethodChannel('tvsetup/android');
    screen.invokeMethod<void>('keepScreenOn', {'on': true}).catchError((_) {});
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      final n = ui.PlatformDispatcher.instance.frameData.frameNumber;
      _byFrame[n] = _now();
      if (_byFrame.length > 2000) _byFrame.remove(_byFrame.keys.first);
    });
    SchedulerBinding.instance.addTimingsCallback((ts) {
      final out = StringBuffer();
      for (final t in ts) {
        final a = _byFrame.remove(t.frameNumber) ?? 'idle';
        out.write(
          '$a:${t.buildDuration.inMicroseconds}:${t.rasterDuration.inMicroseconds}:'
          '${t.totalSpan.inMicroseconds};',
        );
      }
      print('PROFILE fr $out');
    });
    print('PROFILE touch: recording');
  }
}
