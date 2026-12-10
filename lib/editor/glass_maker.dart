// One kind of glass picture made for what the editor shows: the dock's (glass_strip and glass_rim) or the big clock's
// (big_clock_glass). Each is made from the wallpaper the TV shows (a photo of the person's own once it is prepared),
// the background, wallpaper_dim and the keys that change it, all in one key: the same key makes the same bytes.
//
// - Made off the UI thread, 0.35 s after the key stops changing (a slider being dragged makes it once).
// - A theme's own picture stands for the theme's own look (its key), at once.
// - Put on TV waits for the picture of the key as it is then ([ready]), and [current] is only ever that picture:
//   one made for an earlier wallpaper, crop, dim or look is never sent.
import 'dart:async';

/// What the picture would be made from now: its key, the theme's own bytes when they are for this key, and how to make
/// it (off the UI thread).
typedef GlassJob<T> = ({String key, T? own, Future<T> Function() make});

class GlassMaker<T extends Object> {
  GlassMaker({required this.what, required this.input, required this.log, required this.changed});

  /// For the log: "glass pictures", "clock glass".
  final String what;

  /// What it would be made from now, or null when the look needs none.
  final GlassJob<T>? Function() input;
  final void Function(String) log;

  /// A new picture is there: the mini TV takes it.
  final void Function() changed;

  /// The latest picture made, for the mini TV, which keeps showing it while the next is made; null when the look needs
  /// none.
  T? shown;
  String? _key, _wanted;
  Timer? _timer;
  Future<void>? _job;
  bool _disposed = false;

  /// Makes it again a moment after the key stops changing.
  void schedule({Duration wait = const Duration(milliseconds: 350)}) {
    final job = input();
    final key = job?.key;
    if (key == _wanted) return;
    _wanted = key;
    _timer?.cancel();
    if (job == null) {
      shown = null;
      _key = null;
      return;
    }
    if (job.own != null) {
      shown = job.own;
      _key = job.key;
      return;
    }
    _timer = Timer(wait, () => _job = _make(job));
  }

  Future<void> _make(GlassJob<T> job) async {
    final sw = Stopwatch()..start();
    try {
      final made = await job.make();
      if (_disposed || _wanted != job.key) return;
      shown = made;
      _key = job.key;
      log('editor: $what made in ${sw.elapsedMilliseconds} ms');
      changed();
    } catch (e) {
      log('editor: the $what couldn\'t be made: $e');
    }
  }

  /// Waits for the picture of the look as it is now, making it at once if it isn't being made: Put on TV. If it can't
  /// be made, [current] stays null.
  Future<void> ready() async {
    schedule();
    final job = input();
    if (job == null || _key == job.key) return;
    if (_timer?.isActive ?? false) {
      _timer!.cancel();
      _job = _make(job);
    }
    await _job;
    if (_key != job.key && !_disposed) {
      _wanted = job.key;
      await _make(job);
    }
  }

  /// The picture when it is the look's as it is now, else null (not made yet, or it couldn't be).
  T? get current {
    final job = input();
    if (job == null) return null;
    return job.own ?? (_key == job.key ? shown : null);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
