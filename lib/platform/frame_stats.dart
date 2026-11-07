// Frame times, for checking the 8 ms budget on a real build: every 30 s with frames, one line in the log the person
// can export (build and raster time per frame, average, 95th percentile and worst, and how many went over 8 ms).
import 'package:flutter/scheduler.dart';

class FrameStats {
  FrameStats(this.report, {this.every = const Duration(seconds: 30), this.budgetMs = 8});

  final void Function(String line) report;
  final Duration every;
  final double budgetMs;

  final _build = <double>[], _raster = <double>[], _total = <double>[];
  final _since = Stopwatch();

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
      _build.add(t.buildDuration.inMicroseconds / 1000);
      _raster.add(t.rasterDuration.inMicroseconds / 1000);
      _total.add(t.totalSpan.inMicroseconds / 1000);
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
    _since.reset();
  }
}
