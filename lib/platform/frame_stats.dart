// Frame times, for checking the 8 ms budget on a real build: every 30 s with frames, one line in the log the person
// can export (build and raster time per frame, average, 95th percentile and worst, and how many went over 8 ms).
// Every frame over 8 ms also gets its own line, with the last action before it ([note]) and how many frames later
// it came, so a slow frame can be traced to what caused it. Actions are matched by frame number, not by clock.
import 'dart:ui' show FrameTiming, PlatformDispatcher;

import 'package:flutter/scheduler.dart';

class FrameStats {
  FrameStats(this.report, {this.every = const Duration(seconds: 30), this.budgetMs = 8});

  final void Function(String line) report;
  final Duration every;
  final double budgetMs;

  final _build = <double>[], _raster = <double>[], _total = <double>[];
  final _since = Stopwatch();

  /// Slow-frame lines per 30 s window at most; the rest are only counted in the window's line.
  static const maxSlowLines = 20;
  int _slowLines = 0;

  /// Recent actions, each with the number of the last frame drawn before it.
  final _actions = <({int frame, String what})>[];

  /// An action someone took (a theme pick, an Adjust change, a step), for the slow-frame lines.
  void note(String what, {int? frame}) {
    _actions.add((frame: frame ?? PlatformDispatcher.instance.frameData.frameNumber, what: what));
    if (_actions.length > 32) _actions.removeAt(0);
  }

  /// The slow-frame line for a frame that took [ms], or null when it was within budget.
  String? slowLine(int frame, double buildMs, double rasterMs) {
    final worst = buildMs > rasterMs ? buildMs : rasterMs;
    if (worst <= budgetMs) return null;
    ({int frame, String what})? last;
    for (final a in _actions) {
      if (a.frame < frame) last = a;
    }
    final cause = last == null ? 'no action before it' : 'after "${last.what}", ${frame - last.frame} frames later';
    return 'slow frame #$frame: ${worst.toStringAsFixed(1)} ms '
        '(build ${buildMs.toStringAsFixed(1)}, raster ${rasterMs.toStringAsFixed(1)}), $cause';
  }

  void start() {
    _since.start();
    SchedulerBinding.instance.addTimingsCallback(_add);
  }

  void stop() {
    SchedulerBinding.instance.removeTimingsCallback(_add);
    flush();
  }

  // No timer: a line is written from here once enough time has passed, so nothing runs while nothing is drawn.
  void _add(List<FrameTiming> timings) {
    for (final t in timings) {
      final b = t.buildDuration.inMicroseconds / 1000, r = t.rasterDuration.inMicroseconds / 1000;
      _build.add(b);
      _raster.add(r);
      _total.add(t.totalSpan.inMicroseconds / 1000);
      final slow = slowLine(t.frameNumber, b, r);
      if (slow != null && _slowLines < maxSlowLines) {
        _slowLines++;
        report(slow);
      }
    }
    if (_since.elapsed >= every) flush();
  }

  /// Writes a line for the frames since the last one, if there were any.
  void flush() {
    if (_total.isEmpty) return;
    String stats(List<double> v) {
      final s = [...v]..sort();
      final avg = s.reduce((a, b) => a + b) / s.length;
      final p95 = s[((s.length - 1) * 0.95).round()];
      return 'avg ${avg.toStringAsFixed(1)} p95 ${p95.toStringAsFixed(1)} max ${s.last.toStringAsFixed(1)} ms';
    }

    final busiest = [for (var i = 0; i < _build.length; i++) _build[i] > _raster[i] ? _build[i] : _raster[i]];
    final over = busiest.where((v) => v > budgetMs).length;
    report(
      'frames: ${_total.length}; build ${stats(_build)}; raster ${stats(_raster)}; '
      '$over over ${budgetMs.toStringAsFixed(0)} ms',
    );
    _build.clear();
    _raster.clear();
    _total.clear();
    _slowLines = 0;
    _since.reset();
  }
}
