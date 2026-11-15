// A blurred copy of the background, rendered once, for glass to sample instead of blurring live.
//
// A BackdropFilter re-blurs whatever is behind it every frame; over a moving background that's the most expensive thing
// on screen. Glass under a BackdropSource paints its own rectangle of the copy instead: one image draw per card.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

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

/// Paints the part of the copy that lies under this box.
class BackdropSample extends LeafRenderObjectWidget {
  const BackdropSample({super.key, required this.source});
  final BackdropSource source;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderBackdropSample(source.image, source.origin);

  @override
  void updateRenderObject(BuildContext context, RenderBackdropSample renderObject) => renderObject
    ..image = source.image
    ..origin = source.origin;
}

/// The render object behind [BackdropSample].
class RenderBackdropSample extends RenderBox {
  RenderBackdropSample(this._image, this.origin);
  BackdropImage? _image;
  GlobalKey origin;

  set image(BackdropImage? v) {
    if (v == _image) return;
    _image = v;
    markNeedsPaint();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    final b = _image;
    final ancestor = origin.currentContext?.findRenderObject();
    if (b == null || ancestor is! RenderBox) return;
    // Where this box sits on the background. A few pixels off during a card's 12 px entrance makes no visible
    // difference under a 20 px blur, so this isn't repainted while the card animates.
    final at = localToGlobal(Offset.zero, ancestor: ancestor);
    final src = Rect.fromLTWH(at.dx * b.scale, at.dy * b.scale, size.width * b.scale, size.height * b.scale);
    context.canvas.drawImageRect(b.image, src, offset & size, Paint()..filterQuality = FilterQuality.low);
  }
}
