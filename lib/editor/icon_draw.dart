// Draws an app's icon ([IconArt], core/apk_icon.dart) as the launcher's icon dock does (DockIcon.java): one square
// picture, whose corners the tile rounds. An adaptive icon fills it, both layers without the system's mask; an
// old-style one is trimmed of its clear margin and laid on the colour at its own edge.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../core/apk_icon.dart';

abstract final class IconDraw {
  /// Larger than any tile the mini TV draws. A smaller icon keeps its own size, so its width says how sharp it is.
  static const side = 192;

  /// [art] as a square PNG; null when one of its pictures won't decode.
  static Future<Uint8List?> png(IconArt art) async {
    final pictures = <PictureArt, ui.Image>{};
    try {
      await _decode(art, pictures);
      final ui.Image square;
      if (art is AdaptiveArt) {
        square = await _render(side, (c) {
          const bleed = side / 4;
          final box = ui.Rect.fromLTRB(-bleed, -bleed, side + bleed, side + bleed);
          for (final layer in art.layers) {
            _draw(c, layer, box, pictures);
          }
        });
      } else {
        final own = art is PictureArt ? pictures[art]! : null;
        final size = own == null ? side : math.max(1, math.min(side, math.max(own.width, own.height)));
        square = await _plain(await _render(size, (c) => _draw(c, art, _square(size), pictures)), size);
      }
      final data = await square.toByteData(format: ui.ImageByteFormat.png);
      square.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null; // a picture that isn't one, or a path that can't be followed
    } finally {
      for (final i in pictures.values) {
        i.dispose();
      }
    }
  }

  static ui.Rect _square(int size) => ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());

  static Future<ui.Image> _render(int size, void Function(ui.Canvas) draw) async {
    final rec = ui.PictureRecorder();
    draw(ui.Canvas(rec, _square(size))..clipRect(_square(size)));
    final p = rec.endRecording();
    final image = await p.toImage(size, size);
    p.dispose();
    return image;
  }

  static Future<void> _decode(IconArt art, Map<PictureArt, ui.Image> into) async {
    switch (art) {
      case PictureArt():
        final codec = await ui.instantiateImageCodec(art.bytes);
        into[art] = (await codec.getNextFrame()).image;
        codec.dispose();
      case AdaptiveArt(:final layers):
        for (final l in layers) {
          await _decode(l, into);
        }
      case LayersArt(:final items):
        for (final i in items) {
          await _decode(i.art, into);
        }
      case ColourArt() || GradientArt() || VectorArt():
        break;
    }
  }

  /// DockIcon.plain. Takes over [full].
  static Future<ui.Image> _plain(ui.Image full, int size) async {
    final px = (await full.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    int alpha(int x, int y) => px.getUint8((y * size + x) * 4 + 3);
    var left = size, top = size, right = -1, bottom = -1;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        if (alpha(x, y) < 200) continue;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
      }
    }
    final end = size - 1;
    if (right < 0 || alpha(0, 0) == 255 && alpha(end, 0) == 255 && alpha(end, end) == 255) return full;
    final ink = ui.Rect.fromLTRB(left.toDouble(), top.toDouble(), right + 1, bottom + 1);
    final int at = ((top + bottom + 1) ~/ 2 * size + (left < end ? left + 1 : end)) * 4;
    final edge = px.getUint8(at + 3) < 128
        ? const ui.Color(0xFFFFFFFF)
        : ui.Color.fromARGB(255, px.getUint8(at), px.getUint8(at + 1), px.getUint8(at + 2));
    final out = await _render(size, (c) {
      c.drawColor(edge, ui.BlendMode.src);
      c.drawImageRect(full, ink, _square(size), ui.Paint()..filterQuality = ui.FilterQuality.medium);
    });
    full.dispose();
    return out;
  }

  static void _draw(ui.Canvas c, IconArt art, ui.Rect box, Map<PictureArt, ui.Image> pictures) {
    switch (art) {
      case PictureArt():
        final i = pictures[art]!;
        c.drawImageRect(
          i,
          ui.Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble()),
          box,
          ui.Paint()..filterQuality = ui.FilterQuality.medium,
        );
      case ColourArt(:final argb):
        c.drawRect(box, ui.Paint()..color = ui.Color(argb));
      case GradientArt(:final gradient, :final angle):
        // Android turns a shape's gradient anticlockwise from left to right, in steps of 45 degrees.
        final a = angle * math.pi / 180, d = ui.Offset(math.cos(a), -math.sin(a));
        final reach = (box.width * d.dx.abs() + box.height * d.dy.abs()) / 2;
        final from = box.center - d * reach, to = box.center + d * reach;
        final linear = gradient.kind == 0;
        final at = linear ? from : box.topLeft + ui.Offset(box.width, box.height) / 2;
        c.drawRect(
          box,
          ui.Paint()
            ..shader = _shader(
              IconGradient(
                kind: gradient.kind,
                stops: gradient.stops,
                x1: at.dx,
                y1: at.dy,
                x2: to.dx,
                y2: to.dy,
                radius: gradient.radius > 0 && gradient.radius <= 1 ? gradient.radius * box.width : box.width / 2,
              ),
            ),
        );
      case AdaptiveArt(:final layers):
        for (final l in layers) {
          _draw(c, l, box, pictures);
        }
      case LayersArt(:final items):
        for (final i in items) {
          _draw(
            c,
            i.art,
            ui.Rect.fromLTRB(
              box.left + i.left * box.width,
              box.top + i.top * box.height,
              box.right - i.right * box.width,
              box.bottom - i.bottom * box.height,
            ),
            pictures,
          );
        }
      case VectorArt():
        final tint = art.tint;
        final layer = art.alpha < 1 || tint != null;
        c.save();
        c.clipRect(box);
        if (layer) {
          c.saveLayer(
            box,
            ui.Paint()
              ..color = ui.Color.fromRGBO(0, 0, 0, art.alpha.clamp(0, 1))
              ..colorFilter = tint == null ? null : ui.ColorFilter.mode(ui.Color(tint), ui.BlendMode.srcIn),
          );
        }
        c.translate(box.left, box.top);
        c.scale(box.width / art.width, box.height / art.height);
        _group(c, art.root);
        if (layer) c.restore();
        c.restore();
    }
  }

  static void _group(ui.Canvas c, VectorGroup g) {
    c.save();
    // VGroup.updateLocalMatrix: scale and turn round the pivot, then move.
    c.translate(g.translateX + g.pivotX, g.translateY + g.pivotY);
    c.rotate(g.rotation * math.pi / 180);
    c.scale(g.scaleX, g.scaleY);
    c.translate(-g.pivotX, -g.pivotY);
    for (final n in g.children) {
      switch (n) {
        case VectorGroup():
          _group(c, n);
        case VectorClip():
          c.clipPath(path(n.data));
        case VectorPath():
          final p = path(n.data)..fillType = n.evenOdd ? ui.PathFillType.evenOdd : ui.PathFillType.nonZero;
          if (n.fill case final f?) c.drawPath(p, _paint(f, n.fillAlpha));
          if (n.stroke case final s? when n.strokeWidth > 0) {
            c.drawPath(
              p,
              _paint(s, n.strokeAlpha)
                ..style = ui.PaintingStyle.stroke
                ..strokeWidth = n.strokeWidth
                ..strokeCap = ui.StrokeCap.values[n.cap.clamp(0, 2)]
                ..strokeJoin = ui.StrokeJoin.values[n.join.clamp(0, 2)]
                ..strokeMiterLimit = n.miter,
            );
          }
      }
    }
    c.restore();
  }

  static ui.Paint _paint(IconFill f, double alpha) => switch (f) {
    PlainFill(:final argb) => ui.Paint()..color = _faded(ui.Color(argb), alpha),
    IconGradient() =>
      ui.Paint()
        ..color = ui.Color.fromRGBO(0, 0, 0, alpha.clamp(0, 1))
        ..shader = _shader(f),
  };

  static ui.Color _faded(ui.Color c, double alpha) => c.withValues(alpha: c.a * alpha.clamp(0, 1));

  static ui.Shader _shader(IconGradient g) {
    final colours = [for (final s in g.stops) ui.Color(s.$2)], at = [for (final s in g.stops) s.$1.clamp(0.0, 1.0)];
    if (colours.length == 1) {
      colours.add(colours.single);
      at.add(1);
    }
    final tile = const [ui.TileMode.clamp, ui.TileMode.repeated, ui.TileMode.mirror][g.tile.clamp(0, 2)];
    final from = ui.Offset(g.x1, g.y1);
    return switch (g.kind) {
      1 => ui.Gradient.radial(from, math.max(g.radius, 0.001), colours, at, tile),
      2 => ui.Gradient.sweep(from, colours, at),
      _ => ui.Gradient.linear(from, ui.Offset(g.x2, g.y2), colours, at, tile),
    };
  }

  static final _token = RegExp(r'([MmLlHhVvCcSsQqTtAaZz])|([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)');

  /// An SVG path, as Android's PathParser reads pathData.
  static ui.Path path(String data) {
    final p = ui.Path();
    var at = 0;
    double x = 0, y = 0, startX = 0, startY = 0, controlX = 0, controlY = 0;
    var command = '', before = '';

    /// Past spaces and commas.
    void skip() {
      while (at < data.length && ' ,\n\t\r'.contains(data[at])) {
        at++;
      }
    }

    double number() {
      skip();
      final m = _token.matchAsPrefix(data, at);
      if (m == null || m[2] == null) throw FormatException('a number was expected', data, at);
      at = m.end;
      return double.parse(m[2]!);
    }

    // An arc's flags may run into the next number: "a1 1 0 01.5.5".
    bool flag() {
      skip();
      final f = data[at++];
      if (f != '0' && f != '1') throw FormatException('a flag was expected', data, at);
      return f == '1';
    }

    for (skip(); at < data.length; skip()) {
      final m = _token.matchAsPrefix(data, at);
      if (m == null) throw FormatException('not a path', data, at);
      if (m[1] != null) {
        command = m[1]!;
        at = m.end;
      } else if (command == 'M' || command == 'm') {
        command = command == 'M' ? 'L' : 'l'; // more points after a move are lines
      } else if (command == '' || command == 'Z' || command == 'z') {
        throw FormatException('a command was expected', data, at);
      }
      final up = command.toUpperCase(), dx = command == up ? 0.0 : x, dy = command == up ? 0.0 : y;
      switch (up) {
        case 'M':
          x = startX = number() + dx;
          y = startY = number() + dy;
          p.moveTo(x, y);
        case 'L':
          x = number() + dx;
          y = number() + dy;
          p.lineTo(x, y);
        case 'H':
          x = number() + dx;
          p.lineTo(x, y);
        case 'V':
          y = number() + dy;
          p.lineTo(x, y);
        case 'C' || 'S':
          final smooth = up == 'S', follows = before == 'C' || before == 'S';
          final x1 = smooth ? (follows ? 2 * x - controlX : x) : number() + dx;
          final y1 = smooth ? (follows ? 2 * y - controlY : y) : number() + dy;
          controlX = number() + dx;
          controlY = number() + dy;
          x = number() + dx;
          y = number() + dy;
          p.cubicTo(x1, y1, controlX, controlY, x, y);
        case 'Q' || 'T':
          final smooth = up == 'T', follows = before == 'Q' || before == 'T';
          controlX = smooth ? (follows ? 2 * x - controlX : x) : number() + dx;
          controlY = smooth ? (follows ? 2 * y - controlY : y) : number() + dy;
          x = number() + dx;
          y = number() + dy;
          p.quadraticBezierTo(controlX, controlY, x, y);
        case 'A':
          final rx = number().abs(), ry = number().abs(), turn = number();
          final large = flag(), sweep = flag();
          x = number() + dx;
          y = number() + dy;
          p.arcToPoint(
            ui.Offset(x, y),
            radius: ui.Radius.elliptical(rx, ry),
            rotation: turn,
            largeArc: large,
            clockwise: sweep,
          );
        case 'Z':
          p.close();
          x = startX;
          y = startY;
      }
      before = up;
    }
    return p;
  }
}
