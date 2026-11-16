// A blurred copy of the background, rendered once, for glass to sample instead of blurring live.
//
// A BackdropFilter re-blurs whatever is behind it every frame; over a moving background that's the most expensive thing
// on screen. Glass under a BackdropSource paints its own rectangle of the copy instead: one image draw per card.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'profile_knobs.dart';

class BackdropImage {
  const BackdropImage(this.image, this.scale);
  final ui.Image image;

  /// Image pixels per logical pixel of the background.
  final double scale;
}

class BackdropSource extends InheritedWidget {
  const BackdropSource({super.key, required this.image, required this.origin, required super.child, this.wave = true});

  /// The Night Wave's copy, which glass tints navy; false for a wallpaper's, which glass tints as it would over the
  /// wallpaper itself.
  final bool wave;

  /// Null until the copy is ready; glass draws its plain tint meanwhile (never a live blur).
  final BackdropImage? image;

  /// The background's own box, which the copy's coordinates are relative to.
  final GlobalKey origin;

  static BackdropSource? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<BackdropSource>();

  @override
  bool updateShouldNotify(BackdropSource old) => image != old.image || origin != old.origin || wave != old.wave;
}

/// Paints the part of the copy that lies under this box, inside its rounded corners. One draw: a rounded rectangle
/// filled with the copy through an image shader, so no clip is needed (a rounded clip is a stencil pass on OpenGL ES,
/// which a phone pays for on every frame).
class BackdropSample extends LeafRenderObjectWidget {
  const BackdropSample({super.key, required this.source, this.radius = 0});
  final BackdropSource source;
  final double radius;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderBackdropSample(source.image, source.origin, radius);

  @override
  void updateRenderObject(BuildContext context, RenderBackdropSample renderObject) => renderObject
    ..image = source.image
    ..origin = source.origin
    ..radius = radius;
}

/// The render object behind [BackdropSample].
class RenderBackdropSample extends RenderBox {
  RenderBackdropSample(this._image, this.origin, this._radius);
  BackdropImage? _image;
  GlobalKey origin;

  set image(BackdropImage? v) {
    if (v == _image) return;
    _image = v;
    markNeedsPaint();
  }

  double _radius;
  set radius(double v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (profiling && Knobs.noGlass) return;
    final b = _image;
    final ancestor = origin.currentContext?.findRenderObject();
    if (b == null || ancestor is! RenderBox) return;
    // Where this box sits on the background. A few pixels off during a card's 12 px entrance makes no visible
    // difference under a 20 px blur, so this isn't repainted while the card animates.
    final at = localToGlobal(Offset.zero, ancestor: ancestor);
    // The copy's pixel (at + p) * scale lands on offset + p: scale down, then move.
    final m = Matrix4.identity()
      ..translateByDouble(offset.dx - at.dx, offset.dy - at.dy, 0, 1)
      ..scaleByDouble(1 / b.scale, 1 / b.scale, 1, 1);
    final paint = Paint()
      ..shader = ui.ImageShader(b.image, TileMode.clamp, TileMode.clamp, m.storage, filterQuality: FilterQuality.low);
    final r = offset & size;
    if (_radius <= 0) {
      context.canvas.drawRect(r, paint);
    } else {
      context.canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(_radius)), paint);
    }
  }
}
