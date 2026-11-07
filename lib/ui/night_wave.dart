// "Night Wave", the setup background, drawn in code: a near-black navy base, three smooth waves across the lower half
// and up the right side, and light only along their edges (#4C86FF, brightening to #A9CCFF).
//
// Motion follows the app's rules: transform and opacity only. Every layer is drawn once into its own picture and
// cached; the 30 s loop only shifts the waves a few pixels and fades small highlight layers in and out along each edge,
// so the glow seems to drift along the waves without anything being redrawn. It stops when the window isn't focused,
// when the OS asks for reduced motion, and while a dialog is open over the page.
//
// Glass on top must not blur this live. NightWave renders one blurred, saturated, dimmed copy of itself
// (re-rendered on resize) and hands it down as a [BackdropSource]; Glass paints its part of that copy instead.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'a11y.dart';
import 'backdrop_source.dart';
import 'glass.dart' show saturationMatrix;
import 'tokens.dart';

abstract final class NightWavePalette {
  static const baseTop = Color(0xFF030812);
  static const baseBottom = Color(0xFF0A1838);
  static const edge = Color(0xFF4C86FF);
  static const edgeBright = Color(0xFFA9CCFF);

  /// Black over the whole background, behind the cards.
  static const dim = 0.35;
}

/// One wave: a cubic from the left edge to beyond the right edge, in fractions of the window.
class _Wave {
  const _Wave(this.points, this.brightAt, this.phase);
  final List<double> points; // x0,y0, c1x,c1y, c2x,c2y, x1,y1
  final double brightAt; // where along x the edge is brightest
  final double phase; // its place in the 30 s loop

  Path curve(Size s) => Path()
    ..moveTo(points[0] * s.width, points[1] * s.height)
    ..cubicTo(
      points[2] * s.width,
      points[3] * s.height,
      points[4] * s.width,
      points[5] * s.height,
      points[6] * s.width,
      points[7] * s.height,
    );

  Path body(Size s) => Path.from(curve(s))
    ..lineTo(points[6] * s.width, s.height * 1.1)
    ..lineTo(points[0] * s.width, s.height * 1.1)
    ..close();
}

const _waves = [
  _Wave([-0.05, 0.66, 0.30, 0.80, 0.62, 0.30, 1.08, 0.14], 0.74, 0),
  _Wave([-0.05, 0.80, 0.35, 0.93, 0.70, 0.42, 1.08, 0.33], 0.81, 1 / 3),
  _Wave([-0.05, 0.93, 0.40, 1.03, 0.78, 0.58, 1.08, 0.52], 0.87, 2 / 3),
];

/// Highlights per wave; each fades up and away in turn, which reads as light travelling along the edge.
const _spots = [0.38, 0.62, 0.84];

const loopLength = Duration(seconds: 30);

/// How far a wave has shifted at loop position [t] (0 to 1): a few pixels, back where it started after 30 s.
Offset waveShift(int wave, double t) {
  final a = 2 * math.pi * (t + _waves[wave].phase);
  return Offset(6 * math.sin(a), 3 * math.sin(2 * a + wave));
}

/// How bright highlight [spot] on [wave] is at loop position [t]: one soft pulse per loop, the spots in order.
double spotOpacity(int wave, int spot, double t) {
  final x = 2 * math.pi * (t - spot / _spots.length - _waves[wave].phase);
  final v = 0.5 - 0.5 * math.cos(x);
  return v * v;
}

void _paintBase(Canvas c, Size s) {
  c.drawRect(
    Offset.zero & s,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, s.height), [
        NightWavePalette.baseTop,
        NightWavePalette.baseBottom,
      ]),
  );
}

ui.Gradient _edgeShader(Size s, _Wave w, double alpha) => ui.Gradient.linear(
  Offset.zero,
  Offset(s.width, 0),
  [
    NightWavePalette.edge.withValues(alpha: 0),
    NightWavePalette.edge.withValues(alpha: 0.45 * alpha),
    NightWavePalette.edgeBright.withValues(alpha: alpha),
    NightWavePalette.edge.withValues(alpha: 0.5 * alpha),
  ],
  [0, 0.45, w.brightAt, 1],
);

void _paintWave(Canvas c, Size s, _Wave w, int index) {
  final curve = w.curve(s);
  // The body stays dark: a hair lighter than the base where it starts, so overlapping waves read as layers.
  final top = w.points[7] * s.height;
  c.drawPath(
    w.body(s),
    Paint()
      ..shader = ui.Gradient.linear(Offset(0, top), Offset(0, s.height), [
        const Color(0xFF0B1A3C).withValues(alpha: 0.55 - 0.1 * index),
        const Color(0xFF02060F).withValues(alpha: 0.85),
      ]),
  );
  // Light only along the edge: a soft glow and a fine line, both brightest at brightAt.
  c.drawPath(
    curve,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12)
      ..shader = _edgeShader(s, w, 0.5),
  );
  c.drawPath(
    curve,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..shader = _edgeShader(s, w, 0.95),
  );
}

void _paintSpot(Canvas c, Size s, _Wave w, double at) {
  final curve = w.curve(s);
  final metric = curve.computeMetrics().first;
  final p = metric.getTangentForOffset(metric.length * at)!.position;
  final r = s.width * 0.13;
  ui.Gradient shader(double a) => ui.Gradient.radial(
    p,
    r,
    [
      NightWavePalette.edgeBright.withValues(alpha: a),
      NightWavePalette.edge.withValues(alpha: 0.4 * a),
      NightWavePalette.edge.withValues(alpha: 0),
    ],
    [0, 0.45, 1],
  );
  c.drawPath(
    curve,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14)
      ..shader = shader(0.55),
  );
  c.drawPath(
    curve,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..shader = shader(1),
  );
}

/// The whole background as it stands at loop position 0, for the blurred copy.
void paintNightWaveStill(Canvas c, Size s) {
  _paintBase(c, s);
  for (var i = 0; i < _waves.length; i++) {
    _paintWave(c, s, _waves[i], i);
    for (var j = 0; j < _spots.length; j++) {
      final o = spotOpacity(i, j, 0);
      if (o > 0.01) {
        c.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, o));
        _paintSpot(c, s, _waves[i], _spots[j]);
        c.restore();
      }
    }
  }
  c.drawRect(Offset.zero & s, Paint()..color = Color.fromRGBO(0, 0, 0, NightWavePalette.dim));
}

class _LayerPainter extends CustomPainter {
  const _LayerPainter(this.draw, this.id);
  final void Function(Canvas, Size) draw;

  /// Which layer: the painter is only redrawn when this or the size changes.
  final String id;

  @override
  void paint(Canvas canvas, Size size) => draw(canvas, size);

  @override
  bool shouldRepaint(_LayerPainter old) => old.id != id;
}

class NightWave extends StatefulWidget {
  const NightWave({super.key, required this.child});
  final Widget child;

  @override
  State<NightWave> createState() => _NightWaveState();
}

class _NightWaveState extends State<NightWave> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _loop = AnimationController(vsync: this, duration: loopLength);
  final _key = GlobalKey();
  bool _focused = true;
  bool _covered = false;
  bool _still = false;
  BackdropImage? _blurred;
  Size? _blurredFor;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final s = WidgetsBinding.instance.lifecycleState;
    _focused = s == null || s == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On the desktop, "inactive" is a window that lost focus; "hidden" and "paused" are minimised or covered.
    _focused = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = A11y.of(context).reduceMotion;
    // A dialog over the page (it blurs what's behind it) gets a still background.
    _covered = !(ModalRoute.isCurrentOf(context) ?? true);
    _sync();
  }

  void _sync() {
    final run = _focused && !_still && !_covered;
    if (run && !_loop.isAnimating) {
      _loop.repeat();
    } else if (!run && _loop.isAnimating) {
      _loop.stop();
    }
  }

  @visibleForTesting
  bool get running => _loop.isAnimating;

  void _blurLater(Size size) {
    if (_blurredFor == size) return;
    _blurredFor = size;
    _debounce?.cancel();
    _debounce = Timer(_blurred == null ? Duration.zero : const Duration(milliseconds: 150), () async {
      final image = await renderBlurredNightWave(size);
      if (!mounted || _blurredFor != size) {
        image.image.dispose();
        return;
      }
      final old = _blurred;
      setState(() => _blurred = image);
      old?.image.dispose();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _blurred?.image.dispose();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        _blurLater(size);
        final layers = <Widget>[
          RepaintBoundary(
            child: CustomPaint(size: size, painter: _LayerPainter(_paintBase, 'base')),
          ),
        ];
        for (var i = 0; i < _waves.length; i++) {
          final wave = RepaintBoundary(
            child: CustomPaint(size: size, painter: _LayerPainter((c, s) => _paintWave(c, s, _waves[i], i), 'wave$i')),
          );
          layers.add(
            AnimatedBuilder(
              animation: _loop,
              builder: (context, child) => Transform.translate(offset: waveShift(i, _loop.value), child: child),
              child: Stack(
                children: [
                  wave,
                  for (var j = 0; j < _spots.length; j++)
                    AnimatedBuilder(
                      animation: _loop,
                      builder: (context, child) => Opacity(opacity: spotOpacity(i, j, _loop.value), child: child),
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: size,
                          painter: _LayerPainter((c, s) => _paintSpot(c, s, _waves[i], _spots[j]), 'spot$i$j'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        }
        return Stack(
          key: _key,
          fit: StackFit.expand,
          children: [
            ...layers,
            const ColoredBox(color: Color.fromRGBO(0, 0, 0, NightWavePalette.dim)),
            BackdropSource(image: _blurred, origin: _key, child: widget.child),
          ],
        );
      },
    );
  }
}

/// The still background, blurred (20) and saturated (1.8) like glass, at half size: it's blurred anyway.
Future<BackdropImage> renderBlurredNightWave(Size size, {double scale = 0.5}) async {
  final w = math.max(1, (size.width * scale).round()), h = math.max(1, (size.height * scale).round());
  final still = ui.PictureRecorder();
  final c = Canvas(still)..scale(scale);
  paintNightWaveStill(c, size);
  final sharp = await still.endRecording().toImage(w, h);
  final blurred = ui.PictureRecorder();
  Canvas(blurred).drawImage(
    sharp,
    Offset.zero,
    Paint()
      ..imageFilter = ui.ImageFilter.compose(
        outer: ui.ColorFilter.matrix(saturationMatrix(Sizes.saturation)),
        inner: ui.ImageFilter.blur(sigmaX: Sizes.blur * scale, sigmaY: Sizes.blur * scale, tileMode: TileMode.mirror),
      ),
  );
  final image = await blurred.endRecording().toImage(w, h);
  sharp.dispose();
  return BackdropImage(image, scale);
}
