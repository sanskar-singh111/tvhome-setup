// "Night Wave", the setup background, drawn in code after a reference picture (which isn't shipped): a near-black
// navy base, four broad soft waves across the lower half and up the right side, each a filled body that brightens
// towards its top edge, with a wide soft glow and a fine bright core along that edge. The light is brightest where
// the waves cross on the centre left and at the right edge; a faint blue haze sits in the top-left corner.
//
// Motion follows the app's rules: transform and opacity only. Every layer is drawn once into its own picture and
// cached; the 30 s loop only shifts the waves a few pixels and fades small highlight layers in and out along the
// edges, so the light seems to drift along the waves without anything being redrawn. It stops when the window isn't
// focused, when the OS asks for reduced motion, and while a dialog is open over the page.
//
// Glass on top must not blur this live. NightWave renders one blurred, saturated, dimmed copy of itself
// (re-rendered on resize) and hands it down as a [BackdropSource]; Glass paints its part of that copy instead.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../platform/power.dart';

import 'a11y.dart';
import 'backdrop_source.dart';
import 'glass.dart' show saturationMatrix;
import 'motion.dart';
import 'tokens.dart';
import 'profile_knobs.dart';

abstract final class NightWavePalette {
  static const baseTop = Color(0xFF030812);
  static const baseBottom = Color(0xFF0A1838);

  /// Inside a wave body, and the brighter blue just under its top edge.
  static const bodyDeep = Color(0xFF06112E);
  static const bodyLit = Color(0xFF1F4FD1);

  /// The wide glow along an edge, and its bright core.
  static const edge = Color(0xFF4C86FF);
  static const edgeBright = Color(0xFFA9CCFF);

  /// Black over the whole background, behind the cards.
  static const dim = 0.35;
}

/// One wave: its top edge as cubic segments in fractions of the window, how bright the edge is along x, where its
/// moving highlights sit, and its place in the 30 s loop.
class _Wave {
  const _Wave(this.start, this.segments, this.light, this.spots, this.phase, {this.bodyAlpha = 1});
  final (double, double) start;
  final List<List<double>> segments; // c1x, c1y, c2x, c2y, x, y
  final List<(double, double)> light; // (x, strength 0..1)
  final List<double> spots; // along the edge, 0..1
  final double phase;

  /// Below 1 lets the wave behind show through, so a body tucked inside another doesn't leave a hard-edged wedge.
  final double bodyAlpha;

  Path edge(Size s) {
    final p = Path()..moveTo(start.$1 * s.width, start.$2 * s.height);
    for (final g in segments) {
      p.cubicTo(g[0] * s.width, g[1] * s.height, g[2] * s.width, g[3] * s.height, g[4] * s.width, g[5] * s.height);
    }
    return p;
  }

  Path body(Size s) {
    final end = segments.last;
    return Path.from(edge(s))
      ..lineTo(math.max(end[4], 1.02) * s.width, end[5] * s.height)
      ..lineTo(math.max(end[4], 1.02) * s.width, s.height * 1.1)
      ..lineTo(start.$1 * s.width, s.height * 1.1)
      ..close();
  }

  /// The fine bright core: strong only where the edge is bright, so dim stretches show glow without a hard line.
  ui.Gradient coreShader(Size s) => ui.Gradient.linear(
    Offset.zero,
    Offset(s.width, 0),
    [for (final (_, v) in light) NightWavePalette.edgeBright.withValues(alpha: (0.85 * v * v).clamp(0.0, 1.0))],
    [for (final (x, _) in light) x.clamp(0.0, 1.0)],
  );

  /// A shader along x for this edge's light: [color] at [alpha] times the edge's strength.
  ui.Gradient lightShader(Size s, Color color, double alpha) => ui.Gradient.linear(
    Offset.zero,
    Offset(s.width, 0),
    [for (final (_, v) in light) color.withValues(alpha: (alpha * v).clamp(0.0, 1.0))],
    [for (final (x, _) in light) x.clamp(0.0, 1.0)],
  );
}

// Traced from the reference, back to front: the big wave rising to the top right, the fold inside it, the hill on
// the left that crosses it, and the low wave in front.
const _waves = [
  _Wave(
    (0.18, 0.715),
    [
      [0.32, 0.655, 0.48, 0.585, 0.62, 0.50],
      [0.74, 0.43, 0.86, 0.31, 1.03, 0.175],
    ],
    [(0.0, 0.0), (0.22, 0.25), (0.29, 1.0), (0.40, 0.55), (0.55, 0.22), (0.72, 0.4), (0.88, 0.85), (1.0, 1.0)],
    [0.45, 0.72, 0.92],
    0,
  ),
  _Wave(
    (0.40, 0.715),
    [
      [0.60, 0.705, 0.76, 0.52, 0.87, 0.31],
      // Joins the big wave's edge, so its body ends there; that stretch is the big wave's light, not its own.
      [0.92, 0.262, 0.97, 0.215, 1.03, 0.175],
    ],
    [(0.0, 0.0), (0.4, 0.06), (0.7, 0.2), (0.84, 0.4), (0.88, 0.0), (1.0, 0.0)],
    [],
    0.15,
    bodyAlpha: 0.45,
  ),
  _Wave(
    (-0.02, 0.488),
    [
      [0.10, 0.49, 0.20, 0.58, 0.30, 0.655],
      [0.36, 0.69, 0.46, 0.716, 0.60, 0.735],
    ],
    [(0.0, 0.5), (0.14, 0.78), (0.29, 1.0), (0.42, 0.4), (0.6, 0.0), (1.0, 0.0)],
    [0.25, 0.5, 0.72],
    1 / 3,
  ),
  _Wave(
    (-0.02, 0.885),
    [
      [0.12, 0.80, 0.25, 0.716, 0.40, 0.71],
      [0.56, 0.72, 0.80, 0.70, 1.03, 0.572],
    ],
    [(0.0, 0.5), (0.2, 0.32), (0.45, 0.1), (0.7, 0.55), (0.86, 0.9), (1.0, 0.8)],
    [0.55, 0.75, 0.9],
    2 / 3,
  ),
];

const loopLength = Duration(seconds: 30);

/// The page fading in at launch, over the base colour, while the first frame's layers are drawn.
const launchFade = Duration(milliseconds: 280);

/// How far a wave has shifted at loop position [t] (0 to 1): a few pixels, back where it started after 30 s.
Offset waveShift(int wave, double t) {
  final a = 2 * math.pi * (t + _waves[wave].phase);
  return Offset(6 * math.sin(a), 3 * math.sin(2 * a + wave));
}

/// How bright highlight [spot] on [wave] is at loop position [t]: one soft pulse per loop, the spots in order.
double spotOpacity(int wave, int spot, double t) {
  final n = math.max(1, _waves[wave].spots.length);
  final x = 2 * math.pi * (t - spot / n - _waves[wave].phase);
  final v = 0.5 - 0.5 * math.cos(x);
  return v * v;
}

/// Sizes follow the window height, so the glow is as wide relative to the picture at any size (the reference is 941
/// px tall: a glow of about 40 to 80 px there).
double _g(Size s) => s.height / 941;

void _paintBase(Canvas c, Size s) {
  c.drawRect(
    Offset.zero & s,
    Paint()
      // Near black for the upper half, as in the reference; the lighter navy only low down, behind the waves.
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, s.height),
        [NightWavePalette.baseTop, NightWavePalette.baseTop, NightWavePalette.baseBottom],
        [0, 0.45, 1],
      ),
  );
  // A faint blue haze in the top-left corner, and a little in the top right.
  void haze(Offset at, double r, double a) => c.drawCircle(
    at,
    r,
    Paint()
      ..shader = ui.Gradient.radial(at, r, [
        NightWavePalette.bodyLit.withValues(alpha: a),
        NightWavePalette.bodyLit.withValues(alpha: 0),
      ]),
  );
  haze(Offset(s.width * 0.15, -s.height * 0.06), s.width * 0.3, 0.3);
  haze(Offset(s.width * 1.0, -s.height * 0.05), s.width * 0.22, 0.05);
}

void _paintWave(Canvas c, Size s, _Wave w, int index) {
  _paintWaveSoft(c, s, w);
  c.drawPath(
    w.edge(s),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.6)
      ..shader = w.coreShader(s),
  );
}

/// Everything of a wave except its fine core: the body, the band under its edge and the two glows. All blurred, so it's
/// pre-drawn at half resolution.
void _paintWaveSoft(Canvas c, Size s, _Wave w) {
  final g = _g(s);
  final edge = w.edge(s), body = w.body(s);
  // The body: deep navy, brightening to blue just under its top edge (a wide soft band, clipped to the body).
  final top = [w.start.$2, for (final g in w.segments) g[5]].reduce(math.min) * s.height;
  c.drawPath(
    body,
    Paint()
      ..shader = ui.Gradient.linear(Offset(0, top), Offset(0, s.height), [
        NightWavePalette.bodyDeep.withValues(alpha: w.bodyAlpha),
        const Color(0xFF020818).withValues(alpha: w.bodyAlpha), // darker low down, as in the reference
      ]),
  );
  c.save();
  c.clipPath(body);
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 170 * g
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 55 * g)
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(s.width, 0),
        [for (final (_, v) in w.light) NightWavePalette.bodyLit.withValues(alpha: 0.1 + 0.55 * v)],
        [for (final (x, _) in w.light) x.clamp(0.0, 1.0)],
      ),
  );
  c.restore();
  // The light along the edge: a wide soft glow, a narrower one, then the fine bright core.
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 80 * g
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 32 * g)
      ..shader = w.lightShader(s, NightWavePalette.edge, 0.55),
  );
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14 * g
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 7 * g)
      ..shader = w.lightShader(s, NightWavePalette.edge, 0.65),
  );
}

/// A colour with its red, green and blue scaled by [f]: the dim, built into the layers instead of drawn over them.
Color _scaled(Color c, double f) => Color.from(alpha: c.a, red: c.r * f, green: c.g * f, blue: c.b * f);

/// The fine core along a wave's edge, drawn every frame so it stays sharp. The still picture softens it with a 0.6 px
/// blur; a blur over a window-wide line costs a whole extra pass every frame, so the same softness comes from a
/// narrow line over a slightly wider, fainter one.
void _paintWaveCore(Canvas c, Size s, _Wave w, Path edge, double dim) {
  ui.Gradient shader(double strength) => ui.Gradient.linear(
    Offset.zero,
    Offset(s.width, 0),
    [
      for (final (_, v) in w.light)
        _scaled(NightWavePalette.edgeBright, dim).withValues(alpha: (strength * 0.85 * v * v).clamp(0.0, 1.0)),
    ],
    [for (final (x, _) in w.light) x.clamp(0.0, 1.0)],
  );
  final line = Paint()..style = PaintingStyle.stroke;
  c.drawPath(
    edge,
    line
      ..strokeWidth = coreSoftWidth
      ..shader = shader(coreSoftStrength),
  );
  c.drawPath(
    edge,
    line
      ..strokeWidth = coreWidth
      ..shader = shader(coreStrength),
  );
}

const coreSoftWidth = 3.6, coreSoftStrength = 0.4, coreWidth = 2.0, coreStrength = 0.75;

/// The brightest places: where the waves cross on the centre left, and at the right edge.
void _paintHotSpots(Canvas c, Size s) {
  void glow(Offset at, double r, Color color, double a) => c.drawCircle(
    at,
    r,
    Paint()..shader = ui.Gradient.radial(at, r, [color.withValues(alpha: a), color.withValues(alpha: 0)]),
  );
  final crossing = Offset(s.width * 0.29, s.height * 0.655);
  glow(crossing, s.width * 0.14, NightWavePalette.edge, 0.2);
  final right = Offset(s.width * 1.02, s.height * 0.17);
  glow(right, s.width * 0.2, NightWavePalette.edge, 0.3);
}

/// Where a highlight sits on its wave, and how far its glow reaches.
(Offset, double) _spotAt(Size s, Path edge, double at) {
  final metric = edge.computeMetrics().first;
  return (metric.getTangentForOffset(metric.length * at)!.position, s.width * 0.11);
}

/// The area a highlight's glow covers: its pre-drawn image only needs this much.
Rect _spotRegion(Size s, Offset p, double r) => Rect.fromCircle(center: p, radius: r + 70 * _g(s));

void _paintSpotSoft(Canvas c, Size s, Path edge, Offset p, double r) {
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 46 * _g(s)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 18 * _g(s))
      ..shader = ui.Gradient.radial(
        p,
        r,
        [
          NightWavePalette.edgeBright.withValues(alpha: 0.35),
          NightWavePalette.edge.withValues(alpha: 0.45 * 0.35),
          NightWavePalette.edge.withValues(alpha: 0),
        ],
        [0, 0.45, 1],
      ),
  );
}

void _paintSpotCore(Canvas c, Path edge, Offset p, double r, double opacity, double dim) {
  final a = 0.9 * opacity;
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..shader = ui.Gradient.radial(
        p,
        r,
        [
          _scaled(NightWavePalette.edgeBright, dim).withValues(alpha: a),
          _scaled(NightWavePalette.edge, dim).withValues(alpha: 0.45 * a),
          NightWavePalette.edge.withValues(alpha: 0),
        ],
        [0, 0.45, 1],
      ),
  );
}

void _paintSpot(Canvas c, Size s, _Wave w, double at) {
  final g = _g(s);
  final edge = w.edge(s);
  final metric = edge.computeMetrics().first;
  final p = metric.getTangentForOffset(metric.length * at)!.position;
  final r = s.width * 0.11;
  ui.Gradient shader(double a) => ui.Gradient.radial(
    p,
    r,
    [
      NightWavePalette.edgeBright.withValues(alpha: a),
      NightWavePalette.edge.withValues(alpha: 0.45 * a),
      NightWavePalette.edge.withValues(alpha: 0),
    ],
    [0, 0.45, 1],
  );
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 46 * g
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 18 * g)
      ..shader = shader(0.35),
  );
  c.drawPath(
    edge,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..shader = shader(0.9),
  );
}

/// The whole background as it stands at loop position 0, for the blurred copy (and, without [dim], for comparing
/// with the reference picture).
void paintNightWaveStill(Canvas c, Size s, {bool dim = true}) {
  _paintBase(c, s);
  for (var i = 0; i < _waves.length; i++) {
    _paintWave(c, s, _waves[i], i);
    for (var j = 0; j < _waves[i].spots.length; j++) {
      final o = spotOpacity(i, j, 0);
      if (o > 0.01) {
        c.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, o));
        _paintSpot(c, s, _waves[i], _waves[i].spots[j]);
        c.restore();
      }
    }
  }
  _paintHotSpots(c, s);
  if (dim) c.drawRect(Offset.zero & s, Paint()..color = Color.fromRGBO(0, 0, 0, NightWavePalette.dim));
}

/// One frame drawn the old way, everything directly at loop position [t]: what the widget did before the layers were
/// pre-drawn. Kept as the reference the faster frames are compared with (tool/compare_night_wave_frames_test.dart).
void paintNightWaveDirect(Canvas c, Size s, double t) {
  _paintBase(c, s);
  for (var i = 0; i < _waves.length; i++) {
    c.save();
    final shift = waveShift(i, t);
    c.translate(shift.dx, shift.dy);
    _paintWave(c, s, _waves[i], i);
    for (var j = 0; j < _waves[i].spots.length; j++) {
      final o = spotOpacity(i, j, t);
      if (o < 0.005) continue;
      c.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, o));
      _paintSpot(c, s, _waves[i], _waves[i].spots[j]);
      c.restore();
    }
    c.restore();
  }
  _paintHotSpots(c, s);
  c.drawRect(Offset.zero & s, Paint()..color = const Color.fromRGBO(0, 0, 0, NightWavePalette.dim));
}

/// The 35% dim, built into the pre-drawn layers: scaling every layer's colour by 0.65 gives exactly the same picture as
/// black at 35% over the finished background, without drawing that full-window layer every frame.
const _keep = 1 - NightWavePalette.dim;
const _dimFilter = ColorFilter.matrix([_keep, 0, 0, 0, 0, 0, _keep, 0, 0, 0, 0, 0, _keep, 0, 0, 0, 0, 0, 1, 0]);

/// Blurred layers are drawn at half the screen's pixel density: the blur hides it.
const halfResolution = 0.5;

/// Draws [draw] (in window coordinates) into an image of [region], at [pxScale] pixels per logical pixel, dimmed.
Future<ui.Image> _bake(Rect region, double pxScale, void Function(Canvas) draw) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..scale(pxScale)
    ..translate(-region.left, -region.top)
    ..saveLayer(region, Paint()..colorFilter = _dimFilter);
  draw(c);
  c.restore();
  return rec.endRecording().toImage(
    math.max(1, (region.width * pxScale).ceil()),
    math.max(1, (region.height * pxScale).ceil()),
  );
}

/// One pre-drawn image and the window area it covers.
class BakedLayer {
  BakedLayer(this.image, this.rect);
  final ui.Image image;
  final Rect rect;

  void draw(Canvas c, [double opacity = 1]) => c.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    rect,
    Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(0, 0, 0, opacity),
  );
}

/// A highlight's pre-drawn glow, and where its sharp core is drawn each frame.
class SpotLayer {
  SpotLayer(this.glow, this.at, this.r);
  final BakedLayer glow;
  final Offset at;
  final double r;
}

/// Everything blurred, drawn once for one window size: the base with its haze, each wave's body and glows, each
/// highlight's glow (only its own small area), and the bright spots. Plus the paths, so frames don't rebuild them.
class NightWaveLayers {
  NightWaveLayers._(this.size, this.base, this.waves, this.edges, this.spots, this.hot, {required this.coresBaked});
  final Size size;

  /// Phone: the thin bright lines along the edges are in the half-resolution wave and highlight pictures too, so a
  /// frame only moves and fades pictures; it strokes no path at all.
  final bool coresBaked;
  final BakedLayer base, hot;
  final List<BakedLayer> waves;
  final List<Path> edges;
  final List<List<SpotLayer>> spots;

  void dispose() {
    for (final b in [base, hot, ...waves, for (final w in spots) ...w.map((s) => s.glow)]) {
      b.image.dispose();
    }
  }
}

/// Renders the layers for a window of [size] on a screen of [devicePixelRatio]. With [bakeCores] (phones) the thin
/// lines are drawn into the pictures as well.
Future<NightWaveLayers> renderNightWaveLayers(Size size, double devicePixelRatio, {bool bakeCores = false}) async {
  final px = devicePixelRatio * halfResolution;
  final full = Offset.zero & size;
  // Waves move a few pixels; their images reach a little past the window so no edge shows.
  final roomy = full.inflate(12);
  final base = BakedLayer(await _bake(full, px, (c) => _paintBase(c, size)), full);
  final hot = BakedLayer(await _bake(full, px, (c) => _paintHotSpots(c, size)), full);
  final waves = <BakedLayer>[], edges = <Path>[], spots = <List<SpotLayer>>[];
  for (final w in _waves) {
    final edge = w.edge(size);
    waves.add(
      BakedLayer(
        await _bake(roomy, px, (c) {
          _paintWaveSoft(c, size, w);
          // Inside the dim layer already, so at full strength here.
          if (bakeCores) _paintWaveCore(c, size, w, edge, 1);
        }),
        roomy,
      ),
    );
    edges.add(edge);
    final mine = <SpotLayer>[];
    for (final at in w.spots) {
      final (p, r) = _spotAt(size, edge, at);
      final region = _spotRegion(size, p, r);
      mine.add(
        SpotLayer(
          BakedLayer(
            await _bake(region, px, (c) {
              _paintSpotSoft(c, size, edge, p, r);
              if (bakeCores) _paintSpotCore(c, edge, p, r, 1, 1);
            }),
            region,
          ),
          p,
          r,
        ),
      );
    }
    spots.add(mine);
  }
  return NightWaveLayers._(size, base, waves, edges, spots, hot, coresBaked: bakeCores);
}

/// One frame of the background at loop position [t], from the pre-drawn layers: move and fade images, and draw the
/// thin sharp cores. The order is the same as the still picture's.
void paintNightWaveFrame(Canvas c, NightWaveLayers l, double t) {
  l.base.draw(c);
  if (profiling && Knobs.waveBaseOnly) return;
  for (var i = 0; i < _waves.length; i++) {
    c.save();
    final shift = waveShift(i, t);
    c.translate(shift.dx, shift.dy);
    l.waves[i].draw(c);
    if (!l.coresBaked) _paintWaveCore(c, l.size, _waves[i], l.edges[i], _keep);
    for (var j = 0; j < l.spots[i].length; j++) {
      final o = spotOpacity(i, j, t);
      if (o < 0.005) continue;
      final spot = l.spots[i][j];
      spot.glow.draw(c, o);
      if (!l.coresBaked) _paintSpotCore(c, l.edges[i], spot.at, spot.r, o, _keep);
    }
    c.restore();
  }
  l.hot.draw(c);
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.layers, this.t, this.still) : super(repaint: t);
  final NightWaveLayers? layers;
  final ValueListenable<double> t;
  final ui.Image? still;

  @override
  void paint(Canvas canvas, Size size) {
    if (profiling && Knobs.noWave) return;
    final frozen = still;
    if (frozen != null) {
      canvas.drawImageRect(
        frozen,
        Rect.fromLTWH(0, 0, frozen.width.toDouble(), frozen.height.toDouble()),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.medium,
      );
      return;
    }
    final l = layers;
    // At launch nothing is drawn until the layers are ready; the page fades in over the plain base colour instead of
    // paying for one expensive first frame.
    if (l == null) return;
    if (l.size != size) {
      // While the window is being resized: the current layers stretched, until new ones are drawn for the new size.
      canvas.save();
      canvas.scale(size.width / l.size.width, size.height / l.size.height);
      paintNightWaveFrame(canvas, l, t.value);
      canvas.restore();
      return;
    }
    paintNightWaveFrame(canvas, l, t.value);
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.layers != layers || old.still != still || old.t != t;
}

class NightWave extends StatefulWidget {
  const NightWave({super.key, required this.child, this.onFrozen, this.phone = false});
  final Widget child;

  /// A phone or tablet: the background is updated by a 30 a second timer instead of a ticker, which asks for a frame on
  /// every screen refresh (120 a second on a 120 Hz phone). Every part of it, the thin lines too, is a half-resolution
  /// picture, so a frame only moves and fades pictures. Merging them into one picture per update was tried and was
  /// slower: that is an extra offscreen pass on every update.
  final bool phone;

  /// Told (for the log) when the background had to freeze because drawing stayed too slow.
  final void Function(String message)? onFrozen;

  @override
  State<NightWave> createState() => NightWaveState();
}

@visibleForTesting
class NightWaveState extends State<NightWave> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_tick);
  final _t = ValueNotifier<double>(0);
  final _key = GlobalKey();
  bool _focused = true;
  bool _covered = false;
  bool _still = false;
  bool _frozen = false;
  String? _stillFor;
  BackdropImage? _blurred;
  Size? _blurredFor;
  Timer? _debounce;
  NightWaveLayers? _layers;
  (Size, double)? _layersFor;
  Timer? _layersDebounce;
  ui.Image? _stillImage;
  bool _layersFailed = false;

  /// Phone: the timer that moves the loop on, and the clock it reads.
  Timer? _timer;
  final _clock = Stopwatch();

  /// The background moves at this rate; the rest of the UI keeps the screen's full rate.
  static const frameInterval = Duration(milliseconds: 30); // about 30 updates a second at 60, 120 or 144 Hz
  static const slowFrame = Duration(milliseconds: 12);
  static const slowFor = Duration(seconds: 10);

  double _from = 0;
  Duration? _lastUpdate;
  Duration? _slowSince;

  @visibleForTesting
  int debugUpdates = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    final s = WidgetsBinding.instance.lifecycleState;
    _focused = s == null || s == AppLifecycleState.resumed;
    watchPower();
    powerSaving.addListener(_sync);
    lowEndDevice.addListener(_sync);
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
    final run = _focused && !_still && !_covered && !powerSaving.value && lowEndDevice.value == null && !_frozen;
    // Why it stands still for power, once per change, for the exported log.
    final why = lowEndDevice.value != null
        ? 'a low-end device (${lowEndDevice.value})'
        : powerSaving.value
        ? 'saving power'
        : null;
    if (why != _stillFor) {
      _stillFor = why;
      widget.onFrozen?.call(why == null ? 'night wave: moving again' : 'night wave: still image, $why');
    }
    if (widget.phone) {
      if (run && _timer == null) {
        _from = _t.value;
        _clock
          ..reset()
          ..start();
        _timer = Timer.periodic(frameInterval, (_) => _advance(_clock.elapsed));
      } else if (!run && _timer != null) {
        _timer!.cancel();
        _timer = null;
        _clock.stop();
      }
    } else if (run && !_ticker.isActive) {
      _from = _t.value;
      _lastUpdate = null;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
    if (!run) _slowSince = null;
  }

  void _tick(Duration elapsed) {
    final last = _lastUpdate;
    if (last != null && elapsed - last < frameInterval) return;
    _lastUpdate = elapsed;
    _advance(elapsed);
  }

  void _advance(Duration elapsed) {
    _t.value = (_from + elapsed.inMicroseconds / loopLength.inMicroseconds) % 1;
    debugUpdates++;
  }

  @visibleForTesting
  bool get running => _ticker.isActive || _timer != null;

  @visibleForTesting
  NightWaveLayers? get debugLayers => _layers;

  @visibleForTesting
  bool get frozen => _frozen;

  /// The layers and the blurred copy are drawn, so the page has faded in.
  @visibleForTesting
  bool get ready => _layers != null && _blurred != null;

  /// Widget tests only: image renders started from the widget's own timers never finish under the test clock, so a
  /// test draws the layers and the blurred copy for the current size in real time here (inside `runAsync`).
  @visibleForTesting
  Future<void> debugPrepare() async {
    final at = _layersFor;
    if (at == null) return;
    _layersDebounce?.cancel();
    _debounce?.cancel();
    final (size, dpr) = at;
    final layers = await renderNightWaveLayers(size, dpr, bakeCores: widget.phone);
    final blurred = await renderBlurredNightWave(size);
    if (!mounted) return;
    final oldLayers = _layers, oldBlurred = _blurred;
    setState(() {
      _layers = layers;
      _blurred = blurred;
    });
    oldLayers?.dispose();
    oldBlurred?.image.dispose();
  }

  void _timings(List<ui.FrameTiming> timings) {
    for (final f in timings) {
      debugSample(f.rasterDuration, Duration(microseconds: f.timestampInMicroseconds(ui.FramePhase.rasterFinish)));
    }
  }

  /// One frame's drawing time, at [at]. Exposed so the safety net can be tested without a slow machine.
  @visibleForTesting
  void debugSample(Duration raster, Duration at) {
    if (_frozen || !running) {
      _slowSince = null;
      return;
    }
    if (raster <= slowFrame) {
      _slowSince = null;
      return;
    }
    final since = _slowSince ??= at;
    if (at - since >= slowFor) _freeze();
  }

  Future<void> _freeze() async {
    _frozen = true;
    _sync();
    widget.onFrozen?.call(
      'night wave: drawing stayed above ${slowFrame.inMilliseconds} ms for ${slowFor.inSeconds} s, '
      'so the background is now a still image',
    );
    final l = _layers;
    if (l == null) return;
    final dpr = _layersFor?.$2 ?? 1;
    final rec = ui.PictureRecorder();
    paintNightWaveFrame(Canvas(rec)..scale(dpr), l, _t.value);
    final image = await rec.endRecording().toImage((l.size.width * dpr).ceil(), (l.size.height * dpr).ceil());
    if (!mounted) {
      image.dispose();
      return;
    }
    setState(() => _stillImage = image);
  }

  void _layersLater(Size size, double dpr) {
    if (_layersFor == (size, dpr)) return;
    _layersFor = (size, dpr);
    _layersDebounce?.cancel();
    _layersDebounce = Timer(_layers == null ? Duration.zero : const Duration(milliseconds: 150), () async {
      final NightWaveLayers l;
      try {
        l = await renderNightWaveLayers(size, dpr, bakeCores: widget.phone);
      } catch (e, st) {
        // Never leave the page invisible: without layers it still fades in, over the plain base colour.
        debugPrint('night wave: layers failed: $e\n$st');
        widget.onFrozen?.call('night wave: the background could not be drawn ($e)');
        if (mounted) setState(() => _layersFailed = true);
        return;
      }
      if (!mounted || _layersFor != (size, dpr)) {
        l.dispose();
        return;
      }
      final old = _layers;
      setState(() => _layers = l);
      old?.dispose();
    });
  }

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
    SchedulerBinding.instance.removeTimingsCallback(_timings);
    powerSaving.removeListener(_sync);
    lowEndDevice.removeListener(_sync);
    _debounce?.cancel();
    _layersDebounce?.cancel();
    _blurred?.image.dispose();
    _layers?.dispose();
    _stillImage?.dispose();
    _timer?.cancel();
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        _blurLater(size);
        _layersLater(size, dpr);
        return Stack(
          key: _key,
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: NightWavePalette.baseTop),
            // A short fade-in at launch, once the layers are drawn: opacity only.
            AnimatedOpacity(
              opacity: _layers == null && !_layersFailed ? 0 : 1,
              duration: Motion.fade(context, launchFade),
              curve: Motion.curve,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Its own layer, repainted about 30 times a second; nothing else repaints with it.
                  RepaintBoundary(
                    child: CustomPaint(size: size, painter: _FramePainter(_layers, _t, _stillImage)),
                  ),
                  BackdropSource(
                    image: _blurred,
                    origin: _key,
                    child: profiling && Knobs.hideUi ? const SizedBox.expand() : widget.child,
                  ),
                ],
              ),
            ),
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
