// Glass: the wallpaper blurred (20) and saturated (1.8) behind a dark tint (a lighter one over dark wallpapers), a 1 px edge and a 1 px highlight along the
// inside of the top edge. Solid #1B2130 when the OS asks for reduced transparency.
//
// Glass never sits on glass. A Glass inside another Glass is a mistake caught in debug builds; inside a panel use
// [GlassCard], which is darker, has no blur and keeps the same edge.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'a11y.dart';
import 'backdrop_source.dart';
import 'tokens.dart';
import 'wallpaper_tone.dart';

/// Saturation as a colour matrix, using Rec. 709 luminance, the same weights CSS's saturate() uses.
List<double> saturationMatrix(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final i = 1 - s;
  return [
    lr * i + s, lg * i, lb * i, 0, 0, //
    lr * i, lg * i + s, lb * i, 0, 0,
    lr * i, lg * i, lb * i + s, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// Blur first, then saturate: ImageFilter.compose runs [inner] before [outer].
final ui.ImageFilter glassFilter = ui.ImageFilter.compose(
  outer: ui.ColorFilter.matrix(saturationMatrix(Sizes.saturation)),
  inner: ui.ImageFilter.blur(sigmaX: Sizes.blur, sigmaY: Sizes.blur, tileMode: TileMode.mirror),
);

class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = Radii.panel,
    this.padding = const EdgeInsets.all(Space.xl),
    this.opacity = Palette.glassOpacity,
  }) : assert(opacity >= Palette.glassOpacityMin && opacity <= Palette.glassOpacityMax);

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    assert(() {
      if (context.dependOnInheritedWidgetOfExactType<_InsideGlass>() != null) {
        throw FlutterError('Glass inside Glass: use GlassCard for anything that sits on a glass panel.');
      }
      return true;
    }());
    final solid = A11y.of(context).reduceTransparency;
    final source = BackdropSource.maybeOf(context);
    final shape = BorderRadius.circular(radius);
    final body = DecoratedBox(
      decoration: BoxDecoration(
        color: solid
            ? Palette.glassSolid
            : source != null && source.wave
            ? Palette.glassOnWave
            : WallpaperToneScope.darkOf(context)
            ? Palette.glassOnDark
            : Palette.glass(opacity),
        borderRadius: shape,
        border: Border.all(color: Palette.glassBorder, width: 1),
      ),
      child: CustomPaint(
        foregroundPainter: _TopHighlight(radius),
        child: Padding(
          padding: padding,
          child: _InsideGlass(child: child),
        ),
      ),
    );
    if (solid) return body;
    // Over a background that provides a blurred copy (the moving Night Wave, or the editor's wallpaper on Android),
    // paint that copy: no live blur.
    if (source != null) {
      // The sample paints itself inside the corners, and the body's box has the same corners: no clip.
      return Stack(
        children: [
          Positioned.fill(
            child: BackdropSample(source: source, radius: radius),
          ),
          body,
        ],
      );
    }
    return ClipRRect(
      borderRadius: shape,
      child: BackdropFilter(filter: glassFilter, child: body),
    );
  }
}

/// A card on a glass panel: a choice, a found TV, a line in a list. Darker than the panel and without blur.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.selected = false,
    this.padding = const EdgeInsets.all(Space.l),
    this.radius = Radii.card,
  });

  final Widget child;
  final bool selected;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? Palette.cardFillSelected : Palette.cardFill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: selected ? Palette.cardBorderSelected : Palette.cardBorder, width: 1),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// A small piece of dark glass with fully round ends: the TV's status badge, and the round three-dots button. On a
/// glass panel it's the fill alone, without a blur, since glass never sits on glass.
class GlassChip extends StatelessWidget {
  const GlassChip({super.key, required this.child, this.radius = Sizes.minTap / 2, this.border = true});
  final Widget child;
  final double radius;
  final bool border;

  @override
  Widget build(BuildContext context) {
    final solid = A11y.of(context).reduceTransparency;
    final shape = BorderRadius.circular(radius);
    final body = DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? Palette.chipSolid : Palette.chip,
        borderRadius: shape,
        border: border ? Border.all(color: Palette.glassBorder, width: 1) : null,
      ),
      child: child,
    );
    if (solid || context.dependOnInheritedWidgetOfExactType<_InsideGlass>() != null) return body;
    final source = BackdropSource.maybeOf(context);
    if (source != null) {
      return Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: BackdropSample(source: source, radius: radius),
          ),
          body,
        ],
      );
    }
    return ClipRRect(
      borderRadius: shape,
      child: BackdropFilter(filter: glassFilter, child: body),
    );
  }
}

/// Marks the subtree of a Glass so a nested Glass can be caught.
class _InsideGlass extends InheritedWidget {
  const _InsideGlass({required super.child});
  @override
  bool updateShouldNotify(_InsideGlass oldWidget) => false;
}

/// 1 px of white 20% just inside the top edge, following the corners and fading out down the sides.
class _TopHighlight extends CustomPainter {
  _TopHighlight(this.radius);
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (radius - 1).clamp(0.0, double.infinity);
    final rect = Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height - 3);
    final fadeTo = (radius * 1.4).clamp(8.0, size.height);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = ui.Gradient.linear(Offset(0, rect.top), Offset(0, rect.top + fadeTo), const [
        Palette.glassHighlight,
        Color(0x00FFFFFF),
      ]);
    final path = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)));
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, rect.top + fadeTo));
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TopHighlight old) => old.radius != radius;
}
