// The setup path: a dotted line that climbs from the first step at the bottom to the last at the top. Dots up to the
// current step turn white as steps finish; that change is an opacity fade, so the path follows the motion rules.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'motion.dart';
import 'tokens.dart';

class DottedPath extends StatefulWidget {
  const DottedPath({super.key, required this.steps, required this.current, this.showLabels = true});

  /// Step names, first step first. The first is drawn at the bottom.
  final List<String> steps;
  final int current;
  final bool showLabels;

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
        final geo = _PathGeometry(Size(box.maxWidth, box.maxHeight), widget.steps.length);
        return AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: CustomPaint(painter: _PathPainter(geo, _c.value, widget.current))),
              if (widget.showLabels)
                for (var i = 0; i < widget.steps.length; i++)
                  Positioned(
                    left: geo.nodes[i].dx + 22,
                    top: geo.nodes[i].dy - 11,
                    child: ExcludeSemantics(
                      child: Text(
                        widget.steps[i],
                        style: (i == widget.current ? Type.label : Type.bodySmall).copyWith(
                          shadows: const [Shadow(color: Color(0x99000000), blurRadius: 8)],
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
  _PathGeometry(Size size, int count) {
    // A gentle S from bottom left to top left, inside a 40 px margin.
    final x = 28.0, top = 36.0, bottom = size.height - 36.0, swing = math.min(26.0, size.width * 0.12);
    path = Path()
      ..moveTo(x, bottom)
      ..cubicTo(
        x + swing * 2,
        bottom - (bottom - top) * 0.25,
        x - swing,
        bottom - (bottom - top) * 0.55,
        x + swing,
        bottom - (bottom - top) * 0.7,
      )
      ..cubicTo(x + swing * 2, bottom - (bottom - top) * 0.82, x, top + 20, x, top);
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
  _PathPainter(this.geo, this.progress, this.current);
  final _PathGeometry geo;
  final double progress;
  final int current;

  static const gap = 9.0;

  @override
  void paint(Canvas canvas, Size size) {
    final steps = geo.nodes.length;
    final reached = geo.metric.length * progress / math.max(1, steps - 1);
    final dot = Paint();
    for (var d = 0.0; d <= geo.metric.length; d += gap) {
      final p = geo.metric.getTangentForOffset(d)!.position;
      // A dot fades from "to come" to white over the last 40 px before the reached point.
      final t = ((reached - d) / 40 + 1).clamp(0.0, 1.0);
      dot.color = Color.lerp(Palette.pathTodo, Palette.white, t)!;
      canvas.drawCircle(p, 1.6, dot);
    }
    for (var i = 0; i < steps; i++) {
      final c = geo.nodes[i];
      if (i < current) {
        canvas.drawCircle(c, 6, Paint()..color = Palette.white);
      } else if (i == current) {
        canvas.drawCircle(c, 10, Paint()..color = const Color(0x33FFFFFF));
        canvas.drawCircle(c, 6, Paint()..color = Palette.white);
      } else {
        canvas.drawCircle(c, 5, Paint()..color = const Color(0x40000000));
        canvas.drawCircle(
          c,
          5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = Palette.pathTodo,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_PathPainter old) => old.progress != progress || old.current != current || old.geo != geo;
}
