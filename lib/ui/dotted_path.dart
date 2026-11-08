// The setup steps on a straight, solid line from the first step at the top to the last at the bottom. The line turns
// white down to the current step as steps finish. Finished steps get a tick and are slightly dimmed; the current one stands out (bigger dot, soft glow, bold label); steps to
// come are plain rings.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'motion.dart';
import 'tokens.dart';

class DottedPath extends StatefulWidget {
  const DottedPath({super.key, required this.steps, required this.current, this.showLabels = true, this.scale = 1});

  /// Step names, first step first. The first is drawn at the top.
  final List<String> steps;
  final int current;
  final bool showLabels;

  /// Sizes follow the window: 1 at 1440 x 900.
  final double scale;

  /// How strong finished steps are, against 1 for the current one and the ones still to come.
  static const finishedOpacity = 0.8;

  /// A soft dark halo under every label, so it stays readable over bright parts of a wallpaper (test/contrast_test.dart
  /// checks at least 4.5:1 on the shipped wallpapers).
  static const labelShadows = [
    Shadow(color: Color(0xE6000000), blurRadius: 16),
    Shadow(color: Color(0xE6000000), blurRadius: 6),
    Shadow(color: Color(0xD9000000), blurRadius: 2),
  ];

  /// Tests only: draw the labels' shadows but not their letters, to measure what the letters sit on.
  @visibleForTesting
  static bool debugHideLabelGlyphs = false;

  @override
  State<DottedPath> createState() => _DottedPathState();
}

class _DottedPathState extends State<DottedPath> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    value: widget.current.toDouble(),
    lowerBound: 0,
    upperBound: math.max(1, widget.steps.length - 1).toDouble(),
  );

  @override
  void didUpdateWidget(DottedPath old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) {
      final d = Motion.fade(context, widget.current > old.current ? Motion.enter : Motion.exit);
      _c.animateTo(widget.current.toDouble(), duration: d, curve: Motion.curve);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final k = widget.scale;
        final geo = _PathGeometry(Size(box.maxWidth, box.maxHeight), widget.steps.length, k);
        return AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: CustomPaint(painter: _PathPainter(geo, _c.value, widget.current, k))),
              if (widget.showLabels)
                for (var i = 0; i < widget.steps.length; i++)
                  Positioned(
                    left:
                        geo.nodes[i].dx +
                        (i == widget.current
                                ? 24
                                : i < widget.current
                                ? 21
                                : 18) *
                            k,
                    top: geo.nodes[i].dy - (i == widget.current ? 12 : 10) * k,
                    child: ExcludeSemantics(
                      child: Opacity(
                        opacity: i < widget.current ? DottedPath.finishedOpacity : 1,
                        child: Text(
                          widget.steps[i],
                          style:
                              (i == widget.current
                                      ? Type.label.copyWith(
                                          fontSize: math.max(15, 17 * k),
                                          fontWeight: FontWeight.w700,
                                          fontVariations: const [FontVariation.weight(700)],
                                        )
                                      : Type.bodySmall.copyWith(fontSize: math.max(13, 14 * k)))
                                  .copyWith(
                                    shadows: DottedPath.labelShadows,
                                    color: DottedPath.debugHideLabelGlyphs ? const Color(0x00000000) : null,
                                  ),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _PathGeometry {
  _PathGeometry(Size size, int count, double k) {
    // A straight line, first step at the top.
    final x = 20 * k, top = 16 * k, bottom = size.height - 16 * k;
    path = Path()
      ..moveTo(x, top)
      ..lineTo(x, bottom);
    metric = path.computeMetrics().first;
    nodes = [
      for (var i = 0; i < count; i++) metric.getTangentForOffset(metric.length * i / math.max(1, count - 1))!.position,
    ];
  }

  late final Path path;
  late final ui.PathMetric metric;
  late final List<Offset> nodes;
}

class _PathPainter extends CustomPainter {
  _PathPainter(this.geo, this.progress, this.current, this.k);
  final _PathGeometry geo;
  final double progress;
  final int current;
  final double k;

  static const _done = Color(0xCCFFFFFF); // white at DottedPath.finishedOpacity

  @override
  void paint(Canvas canvas, Size size) {
    final steps = geo.nodes.length;
    final reached = geo.metric.length * progress / math.max(1, steps - 1);
    // A solid line: "done" down to the reached point, "to come" after it. The split moves as steps finish.
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * k
      ..strokeCap = StrokeCap.round;
    final split = reached.clamp(0.0, geo.metric.length);
    canvas.drawPath(geo.metric.extractPath(split, geo.metric.length), line..color = Palette.pathTodo);
    if (split > 0) canvas.drawPath(geo.metric.extractPath(0, split), line..color = _done);
    for (var i = 0; i < steps; i++) {
      final c = geo.nodes[i];
      if (i < current) {
        // A tick, only on finished steps.
        canvas.drawCircle(c, 8.5 * k, Paint()..color = _done);
        canvas.drawPath(
          Path()
            ..moveTo(c.dx - 3.7 * k, c.dy + 0.2 * k)
            ..lineTo(c.dx - 1.0 * k, c.dy + 2.8 * k)
            ..lineTo(c.dx + 3.9 * k, c.dy - 2.6 * k),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.9 * k
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = Palette.ink,
        );
      } else if (i == current) {
        // A soft glow, a faint ring, then the dot itself.
        canvas.drawCircle(
          c,
          15 * k,
          Paint()
            ..color = const Color(0x59FFFFFF)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 * k),
        );
        canvas.drawCircle(
          c,
          13 * k,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * k
            ..color = const Color(0x66FFFFFF),
        );
        canvas.drawCircle(c, 8.5 * k, Paint()..color = Palette.white);
      } else {
        canvas.drawCircle(c, 5 * k, Paint()..color = const Color(0x40000000));
        canvas.drawCircle(
          c,
          5 * k,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 * k
            ..color = Palette.pathTodo,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PathPainter old) =>
      old.progress != progress || old.current != current || old.geo != geo || old.k != k;
}
