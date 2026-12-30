// A title's character cut-out, made in TV Setup on a Mac (lib/platform/cut_out.dart) and sent exactly as TV Studio
// sends its own: the numbers and rules here are TV Studio's (Watchlist.swift, WLLayout and WatchlistWork.export).
//
// The launcher reads, for each title in watchlist_items (Config.java watchlistItems, WatchlistView):
//   image   watchlist/KEY.png: the figure on a clear background, exactly height x 1080 pixels tall
//   glow    watchlist/KEY-glow.png: a white halo at a quarter of its size, drawn in `color` behind the selected one
//   scene   watchlist/KEY-bg.jpg: 1280 x 720, black and white, darkened
//   row, x, bottom, height: where it stands, as shares of the screen; head: where the head is in the image
//
// Every head is the same size on the same line within a row; nothing below the screen's edge is sent.
//
// Plain Dart, no Flutter.
import 'dart:math' as math;

class CutOut {
  const CutOut({
    required this.id,
    required this.faceTop,
    required this.faceHeight,
    required this.faceX,
    required this.color,
    this.hasScene = false,
    this.dx = 0,
    this.dy = 0,
    this.size = 100,
  });

  /// The figure's MD5: which picture it is, for telling a new one from the one on the TV.
  final String id;

  /// Where the face sits in the figure: its top and height as shares of the figure's height, its centre across.
  final double faceTop, faceHeight, faceX;

  /// The glow's colour, #RRGGBB.
  final String color;
  final bool hasScene;

  /// How far it was moved from its place, as shares of the screen.
  final double dx, dy;

  /// Its size in percent of the one that gives it its row's head size.
  final int size;

  static const sizeMin = 50, sizeMax = 160;

  static String imageFile(String key) => 'watchlist/$key.png';
  static String glowFile(String key) => 'watchlist/$key-glow.png';
  static String sceneFile(String key) => 'watchlist/$key-bg.jpg';

  bool get adjusted => dx != 0 || dy != 0 || size != 100;

  CutOut adjust({double? dx, double? dy, int? size}) => CutOut(
    id: id,
    faceTop: faceTop,
    faceHeight: faceHeight,
    faceX: faceX,
    color: color,
    hasScene: hasScene,
    dx: dx ?? this.dx,
    dy: dy ?? this.dy,
    size: (size ?? this.size).clamp(sizeMin, sizeMax),
  );

  /// Everything about it in a line: two that are the same look the same on the TV.
  String get mark => '$id $dx $dy $size';

  static const screenRows = 1080;

  /// The top of the face and its height for each row, as shares of the screen (backHead, frontHead).
  static const back = (top: 0.37, face: 0.068), front = (top: 0.50, face: 0.078);
  static const tallest = 0.95, shortest = 0.2;

  /// Where it stands in [row] (0 back, 1 front) of a page, at [x] across; and what to make for that: the figure
  /// [pixels] tall, of which the top [rows] are sent.
  ({double x, double bottom, double height, int pixels, int rows, List<double> head}) at({
    required int row,
    required double x,
  }) {
    final line = row == 0 ? back : front;
    final h = math.min(tallest, math.max(shortest, line.face / math.max(0.02, faceHeight) * size / 100));
    // The face, not the picture's middle, stands at x.
    final cx = (x + (0.5 - faceX) * h * 0.5 + dx).clamp(0.03, 0.97);
    var bottom = (line.top - faceTop * h + h + dy).clamp(0.4, 1.6);
    final top = bottom - h;
    final pixels = (h * screenRows).round();
    var rows = pixels, height = h;
    if (bottom > 1 && top < 1) {
      final keep = math.min(pixels, ((1 - top) * screenRows).round());
      if (keep > 16) {
        rows = keep;
        height = keep / screenRows;
        bottom = top + height;
      }
    }
    final k = pixels / rows;
    return (
      x: _round(cx, 1000),
      bottom: _round(bottom, 1000),
      height: _round(height, 10000),
      pixels: pixels,
      rows: rows,
      head: [
        for (final v in [faceX, (faceTop + faceHeight / 2) * k, faceHeight * k]) _round(v, 1000),
      ],
    );
  }

  static double _round(double v, int n) => (v * n).round() / n;

  /// Its keys in watchlist_items for title [key]; without a scene of its own there is no `scene` among them.
  Map<String, Object> item(String key, {required int row, required double x}) {
    final a = at(row: row, x: x);
    return {
      'image': imageFile(key),
      'glow': glowFile(key),
      if (hasScene) 'scene': sceneFile(key),
      'color': color,
      'row': row,
      'x': a.x,
      'bottom': a.bottom,
      'height': a.height,
      'head': a.head,
    };
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'face': [faceTop, faceHeight, faceX],
    'color': color,
    if (hasScene) 'scene': true,
    if (dx != 0) 'dx': dx,
    if (dy != 0) 'dy': dy,
    if (size != 100) 'size': size,
  };

  static CutOut? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['color'] is! String) return null;
    final f = j['face'];
    if (f is! List || f.length != 3 || f.any((v) => v is! num || !v.isFinite)) return null;
    double share(String k) => j[k] is num && (j[k] as num).isFinite ? (j[k] as num).toDouble() : 0;
    return CutOut(
      id: j['id'] as String,
      faceTop: (f[0] as num).toDouble(),
      faceHeight: (f[1] as num).toDouble(),
      faceX: (f[2] as num).toDouble(),
      color: j['color'] as String,
      hasScene: j['scene'] == true,
      dx: share('dx'),
      dy: share('dy'),
      size: j['size'] is int ? (j['size'] as int).clamp(sizeMin, sizeMax) : 100,
    );
  }
}
