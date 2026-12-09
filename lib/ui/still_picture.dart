// A child drawn from a still picture of itself while [StillPicture.use] is true and nothing in it is changing.
//
// With Impeller nothing is cached between frames: a RepaintBoundary saves recording a layer again, not drawing it, so
// every frame draws every layer on screen again. The mini TV is the most expensive thing on the phone editor's screen
// (about 7 ms of a frame on an iQOO Neo 7, measured with the editor's profiling knobs), and it holds still while the
// person scrolls a page, drags the sheet or switches pages. A picture of it is one image draw.
//
// The picture is taken once the child has held still for [RenderStillPicture.settle], and dropped as soon as anything
// in it repaints, its own repaint boundaries too (they say so through [StillBoundary]). While [StillPicture.use] is
// false (nobody touching the screen), the child is drawn live, so it's crisp wherever it rests.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'profile_knobs.dart';

class StillPicture extends SingleChildRenderObjectWidget {
  const StillPicture({super.key, required this.use, super.child});

  /// True while the picture should stand in for the child (when it has one that's up to date).
  final ValueListenable<bool> use;

  @override
  RenderStillPicture createRenderObject(BuildContext context) =>
      RenderStillPicture(use, MediaQuery.maybeDevicePixelRatioOf(context) ?? 1);

  @override
  void updateRenderObject(BuildContext context, RenderStillPicture renderObject) => renderObject
    ..use = use
    ..devicePixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
}

/// A repaint boundary inside a [StillPicture]: when it repaints, the picture is out of date.
class StillBoundary extends RepaintBoundary {
  const StillBoundary({super.key, super.child});

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) => _RenderStillBoundary();
}

class _RenderStillBoundary extends RenderRepaintBoundary {
  RenderStillPicture? _still;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _still = null;
    for (var p = parent; p != null; p = p.parent) {
      if (p is RenderStillPicture) {
        _still = p;
        break;
      }
    }
  }

  @override
  void detach() {
    _still = null;
    super.detach();
  }

  @override
  void markNeedsPaint() {
    super.markNeedsPaint();
    _still?.childChanged();
  }
}

class RenderStillPicture extends RenderProxyBox {
  RenderStillPicture(this._use, this._dpr);

  /// How long the child must hold still before its picture is taken.
  static const settle = Duration(milliseconds: 300);

  ValueListenable<bool> _use;
  set use(ValueListenable<bool> value) {
    if (value == _use) return;
    if (attached) {
      _use.removeListener(_useChanged);
      value.addListener(_useChanged);
    }
    _use = value;
    _useChanged();
  }

  double _dpr;
  set devicePixelRatio(double value) {
    if (value == _dpr) return;
    _dpr = value;
    markNeedsPaint();
  }

  ui.Image? _picture;
  bool _take = false;
  bool _own = false;
  Timer? _wait;

  /// Whether the last paint drew the picture (for tests).
  @visibleForTesting
  bool debugShowsPicture = false;

  bool get _showsPicture => _use.value && _picture != null;

  @override
  bool get isRepaintBoundary => true;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _use.addListener(_useChanged);
  }

  @override
  void detach() {
    _use.removeListener(_useChanged);
    _drop();
    super.detach();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  void _useChanged() {
    if (_picture != null) _repaint();
  }

  /// A repaint asked for here, which keeps the picture.
  void _repaint() {
    _own = true;
    markNeedsPaint();
    _own = false;
  }

  @override
  void markNeedsPaint() {
    // Anything else (the child, a new size, a new pixel ratio) means the picture no longer matches.
    if (!_own) _stale();
    super.markNeedsPaint();
  }

  /// One of the child's own repaint boundaries repainted.
  void childChanged() {
    final shown = _showsPicture;
    _stale();
    if (shown) _repaint();
  }

  void _stale() {
    _drop();
    if (!attached) return;
    _wait = Timer(settle, () {
      _wait = null;
      if (!attached) return;
      _take = true;
      _repaint();
    });
  }

  void _drop() {
    _wait?.cancel();
    _wait = null;
    _take = false;
    _picture?.dispose();
    _picture = null;
  }

  ui.Image _snap() {
    final layer = OffsetLayer();
    // ignore: invalid_use_of_protected_member
    final context = PaintingContext(layer, Offset.zero & size);
    super.paint(context, Offset.zero);
    // ignore: invalid_use_of_protected_member
    context.stopRecordingIfNeeded();
    final image = layer.toImageSync(Offset.zero & size, pixelRatio: _dpr);
    layer.dispose();
    return image;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) return;
    if (_take) {
      _take = false;
      _picture = _snap();
    }
    final p = _picture;
    final shows = _use.value && p != null && !(profiling && Knobs.noStill);
    if (shows != debugShowsPicture) TouchProfile.note('still: ${shows ? 'picture' : 'live'}');
    debugShowsPicture = shows;
    if (!debugShowsPicture) {
      super.paint(context, offset);
      return;
    }
    context.canvas.drawImageRect(
      p!,
      Rect.fromLTWH(0, 0, p.width.toDouble(), p.height.toDouble()),
      offset & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }
}
