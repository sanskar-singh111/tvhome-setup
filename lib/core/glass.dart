// The glass dock: the launcher's icon_dock with a glass panel behind it (launcher 2.9: Config.java, AppAdapter's
// addDockActions and bindIconTile, DockGlass.java, MainActivity's grid layout listener), and the pictures it needs.
//
// The TV never blurs. The panel is glass_strip, "the wallpaper's bottom as a computer blurred it, as wide as the
// screen and resting on its bottom edge", laid in a rounded panel with a tint, a 1 px edge, a highlight along its top
// and a soft shadow under it (DockGlass.bake); glass_rim is the wallpaper bent at the panel's rounded edges, the
// panel's size, clear in the middle. Without glass_strip the launcher draws no panel at all (Config: glassIntensity is
// 0 when the file isn't there). So this app makes both pictures from the wallpaper the TV shows, the way TV Studio does
// on a Mac (Glass.swift: strip, rim), in plain Dart so it runs off the UI thread and gives the same bytes every time:
//
// - strip: the wallpaper at the screen's size (the launcher's centre crop, its dim laid over), blurred with a radius
//   of 24 + 0.76 x glass_intensity pixels at 1920 (dock_blur, 0 to 100, thins that), a touch more colourful (1.3) and
//   lifted (gamma 0.95), its bottom 34 %, made at half size since it is all blur. dock_clear (0 to 50) mixes the sharp
//   wallpaper back in, up to 92 %, at full size, for glass you see straight through.
// - rim: in a band 30 px in from the panel's rounded edge, what lies further in, pulled out by up to 34 px nearer the
//   edge, a little softened by the strip and lit, fading to clear inside.
//
// dock_clear and dock_blur are TV Studio's keys, which the launcher doesn't read: they only say how the strip was made.
//
// The icon dock itself: columns apps, then Settings and More apps (DOCK_ACTIONS), each a rounded square
// icon_dock_size dp wide (corners 23 % of it), 30 % of a tile apart, the row left or centred (dock_align), the panel
// reaching 18 dp past the icons at the sides and 15 dp above and below, its corners the icons' plus 21 dp. There is no
// key for the panel's corners or edge: they follow the icons' size, glass_intensity and glass_shine.
//
// The big clock's glass (big_clock_glass, GlassDigits.java): the digits filled with a picture as big as the screen,
// "the sky behind the digits shifted, blurred and brightened", so they read as thick glass. The launcher clips it to
// the digits at 85 %, lays white over it (big_clock_opacity: how milky, a tenth at 30 to nearly solid at 100) and,
// with glass_shine, a bright edge along the top left of each stroke and a soft dark one below. TV Studio makes the
// picture (Glass.clockGlass): the wallpaper blurred by 14 px at 1920, moved 12 px right and 10 px down (what shows
// through a digit comes from up and to the left), saturation 1.25, brightness +0.05, gamma 0.76, at half size. A
// photo of TV Studio's with a sky mask has its land cut out first; a plain wallpaper, as here, has none. Empty, or a
// file that isn't there, is plain white digits.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The glass dock's keys as the launcher reads them: a number outside the range, or of the wrong type, leaves the
/// default (Config.integer), as HomeLook does.
class GlassLook {
  const GlassLook({
    this.iconDock = false,
    this.iconSize = 62,
    this.centered = false,
    this.intensity = 0,
    this.transparency = 88,
    this.shine = 0,
    this.sweep = false,
    this.clear = 0,
    this.blur = 100,
    this.topButtons = true,
    this.plainFocus = false,
    this.columns = 5,
    this.rowsBelow = 0,
    this.dockTitle = true,
    this.bottomRoom = -1,
    this.moreApps = false,
    this.libraryButton = false,
  });

  final bool iconDock;

  /// icon_dock_size, dp, 40 to 100.
  final int iconSize;

  /// dock_align "center".
  final bool centered;

  /// glass_intensity (0 is no panel), dock_transparency, glass_shine: 0 to 100.
  final int intensity, transparency, shine;

  /// glass_sweep: a slow light across the panel every 8 s.
  final bool sweep;

  /// TV Studio's dock_clear (0 to 50) and dock_blur (0 to 100): only how the strip is made.
  final int clear, blur;

  /// top_buttons: Inputs, Wi-Fi and Settings at the top right.
  final bool topButtons;

  /// plain_focus: no dock band and no focus glass (DockDecoration and the glass slab), which a glass dock wants.
  final bool plainFocus;

  final int columns, rowsBelow;
  final bool dockTitle;

  /// dock_bottom_room in dp (0 to 400), -1 for the launcher's own 30.
  final int bottomRoom;
  final bool moreApps, libraryButton;

  static const keys = (
    iconDock: 'icon_dock',
    iconSize: 'icon_dock_size',
    align: 'dock_align',
    intensity: 'glass_intensity',
    transparency: 'dock_transparency',
    shine: 'glass_shine',
    sweep: 'glass_sweep',
    clear: 'dock_clear',
    blur: 'dock_blur',
    strip: 'glass_strip',
    rim: 'glass_rim',
    topButtons: 'top_buttons',
    plainFocus: 'plain_focus',
    bottomRoom: 'dock_bottom_room',
  );

  /// Where this app puts the pictures in a theme (TV Studio's names).
  static const stripFile = 'scene/glass.jpg', rimFile = 'scene/glass-rim.png';

  static const iconSizeMin = 40, iconSizeMax = 100, clearMax = 50;

  factory GlassLook.fromConfig(Map<String, Object?> c) {
    const d = GlassLook();
    bool b(String k, bool fallback) => c[k] is bool ? c[k] as bool : fallback;
    int i(String k, int fallback, int min, int max) {
      final v = c[k];
      if (v is! num) return fallback;
      final n = v.toInt();
      return n < min || n > max ? fallback : n;
    }

    return GlassLook(
      iconDock: b(keys.iconDock, d.iconDock),
      iconSize: i(keys.iconSize, d.iconSize, iconSizeMin, iconSizeMax),
      centered: c[keys.align] is String && (c[keys.align] as String).trim() == 'center',
      intensity: i(keys.intensity, d.intensity, 0, 100),
      transparency: i(keys.transparency, d.transparency, 0, 100),
      shine: i(keys.shine, d.shine, 0, 100),
      sweep: b(keys.sweep, d.sweep),
      clear: i(keys.clear, d.clear, 0, clearMax),
      blur: i(keys.blur, d.blur, 0, 100),
      topButtons: b(keys.topButtons, d.topButtons),
      plainFocus: b(keys.plainFocus, d.plainFocus),
      columns: i('columns', d.columns, 1, 8),
      rowsBelow: i('rows_below_dock', d.rowsBelow, 0, 3),
      dockTitle: b('dock_title', d.dockTitle),
      bottomRoom: i(keys.bottomRoom, d.bottomRoom, 0, 400),
      moreApps: b('more_apps', d.moreApps),
      libraryButton: b('library_button', d.libraryButton),
    );
  }

  /// Whether the launcher draws a panel: an icon dock with glass (and, on the TV, the strip there too).
  bool get panel => iconDock && intensity > 0;

  // ---- where the launcher puts it, in pixels of a 1920 x 1080 screen at density 2 ----------------------------------

  static const _screenW = 1920, _screenH = 1080;

  /// The dock row's tiles: the apps, then Settings and More apps.
  int get tiles => columns + 2;

  int get iconPx => (iconSize * 2.0).round();

  /// One tile and the gap after it (AppAdapter.ICON_GAP).
  int get pitchPx => (iconPx * 1.30).round();

  /// The icons and their gaps, end to end.
  int get rowPx => pitchPx * tiles - (pitchPx - iconPx);

  /// How far the panel reaches past the icons at the sides (DockGlass.SIDE_DP), and above and below (EDGE_DP).
  int get sidePx => intensity > 0 ? 36 : 0;
  static const edgePx = 30;

  /// The first icon's left edge: the root's 56 dp padding, then DockGlass.rowStart in the 1696 px between.
  int get iconLeftPx {
    const width = _screenW - 2 * 112;
    final start = centered ? math.max(sidePx, (width - rowPx) ~/ 2) : sidePx;
    return 112 + start;
  }

  /// The icons' top: the grid's frame starts 233 px down (the header and 10 dp), and MainActivity's layout listener
  /// puts the dock row as low as dock_bottom_room (else 30 dp) and the rows below it allow; the icon sits under the
  /// item's 8 dp padding, and under DockDecoration's 6 dp when there is a band (no plain_focus). Measured on the
  /// emulator by TV Studio: the icons' bottom at 970 with 56 dp icons, dock_bottom_room 0 and plain_focus.
  int get iconTopPx {
    const gridTop = 233, gridH = _screenH - gridTop;
    final itemH = iconPx + 90, dockRowH = itemH + 36;
    final room = (bottomRoom >= 0 ? bottomRoom : 30) * 2;
    var want = gridH - dockRowH - itemH * rowsBelow - room;
    if (dockTitle && rowsBelow > 0) want = math.max(want, 208);
    if (moreApps && !libraryButton && bottomRoom < 0) want -= 168;
    return gridTop + want + 16 + (plainFocus ? 0 : 12);
  }

  /// The panel (DockGlass.place, without the picture's margin for the shadow).
  ({int left, int top, int width, int height}) get panelPx =>
      (left: iconLeftPx - sidePx, top: iconTopPx - edgePx, width: rowPx + 2 * sidePx, height: iconPx + 2 * edgePx);

  /// The panel's corners: the icons' (23 % of an icon) plus 1.4 times its edge.
  double get radiusPx => iconPx * 0.23 + edgePx * 1.4;

  // ---- the numbers DockGlass lays the strip with --------------------------------------------------------------------

  /// How much of the strip covers the sharp wallpaper: a third of the sharp one shows through the clearest glass.
  static double blurAlpha(int transparency) => 1 - 0.35 * math.max(0, transparency - 50) / 50;

  /// The tint (0xB4BCCC): the glass's clearness is the rest.
  static double tintAlpha(int transparency) => (100 - transparency) / 100;
  static double edgeAlpha(int intensity, int shine) =>
      math.min(1, 0.18 + 0.30 * intensity / 100 + 0.32 * shine / 100).toDouble();
  static double highlightAlpha(int intensity) => 0.01 + 0.05 * intensity / 100;
  static double shadowAlpha(int intensity) => 0.12 + 0.28 * intensity / 100;
  static double glossAlpha(int shine) => 0.30 * shine / 100;

  /// What decides the pictures: two looks with the same key make the same bytes.
  String pictureKey({required int dim}) =>
      '$intensity:$blur:$clear:$iconSize:$columns:$centered:$rowsBelow:$dockTitle:$bottomRoom:$moreApps:'
      '$libraryButton:$plainFocus:$dim';
}

/// The wallpaper as the TV shows it, for the glass: [wallpaper] (a JPEG or PNG, or null for none) centre-cropped to
/// the screen, over [background] (0xRRGGBB), with wallpaper_dim's black over it.
class GlassSource {
  const GlassSource({required this.wallpaper, required this.background, required this.dim});
  final Uint8List? wallpaper;
  final int background;
  final int dim;
}

/// glass_strip as a JPEG and glass_rim as a PNG.
typedef GlassFiles = ({Uint8List strip, Uint8List rim});

/// The big clock's glass: the key, the picture's path and the numbers GlassDigits draws it with.
abstract final class ClockGlass {
  static const key = 'big_clock_glass', file = 'scene/clock-glass.jpg';

  /// How much of the picture covers the sky behind the digits: a little of the sharp one still shows.
  static const fill = 0.85;

  /// The edges glass_shine adds, in dp: the bright one, the dark one and its softness, the soft light and its softness.
  static const brightDp = 1.25, darkDp = 2.25, darkSoftDp = 2.0, glowDp = 4.0, glowSoftDp = 4.0;

  /// The white over the glass at big_clock_opacity: a tenth at 30, nearly solid at 100.
  static double veil(int opacity) => 0.10 + 0.75 * math.pow((opacity.clamp(30, 100) - 30) / 70, 1.5);
  static double glow(int shine) => 0.34 * shine / 100;
  static double bright(int shine) => 0.80 * shine / 100;
  static double dark(int shine) => 0.36 * shine / 100;

  /// Whether a config asks for glass digits: the big clock, with a picture named.
  static bool wanted(Map<String, Object?> c) =>
      c['big_clock'] == true && c[key] is String && (c[key] as String).trim().isNotEmpty;
}

abstract final class GlassPictures {
  static const _w = 1920, _h = 1080;

  /// The strip's share of the screen's height, and its size when it's all blur.
  static const stripShare = 0.34, stripScale = 0.5;
  static const saturation = 1.3, lift = 0.95;

  /// Under this radius the strip is made at full size, as when any sharp picture is in it.
  static const fullSizeBelow = 24.0;

  /// How far in the rim bends, how far it moves at the edge, how much of the strip softens it, how much it's lit.
  static const rimWidth = 30.0, rimBend = 34.0, rimBlur = 0.25, rimLight = 0.10;

  static double blurRadius(int intensity) => 24 + 0.76 * intensity;
  static double clearMix(int clear) => 0.92 * clear.clamp(0, GlassLook.clearMax) / GlassLook.clearMax;

  /// Both pictures, for [look] over [source]. Slow (a second or so on a phone): run it off the UI thread.
  static GlassFiles make(GlassSource source, GlassLook look) {
    final flat = screen(source);
    final strip = _strip(flat, look);
    final stripJpeg = img.encodeJpg(strip, quality: 93, chroma: img.JpegChroma.yuv444);
    final rim = _rim(flat, strip, look);
    return (strip: stripJpeg, rim: img.encodePng(rim, level: 9));
  }

  /// How the clock's picture is made (Glass.clockGlass): where what shows through a digit comes from, in pixels at
  /// 1920, how much it is blurred, and how it is brightened.
  static const clockShiftX = 12.0, clockShiftY = 10.0;
  static const clockBlur = 14.0, clockSaturation = 1.25, clockGamma = 0.76, clockBrightness = 0.05;

  /// big_clock_glass's picture for [source], a JPEG at half the screen's size. About a tenth of a second.
  static Uint8List clock(GlassSource source) {
    final flat = screen(source);
    const w = _w ~/ 2, h = _h ~/ 2;
    final work = _channels(flat, 0.5, 0, w, h);
    for (final c in work) {
      _gaussian(c, w, h, clockBlur / 2);
    }
    final out = img.Image(width: w, height: h);
    // Moved right and down: each pixel shows the blurred sky from up and to the left, its edges repeated.
    final dx = (clockShiftX / 2).round(), dy = (clockShiftY / 2).round();
    final lift = 255 * clockBrightness;
    for (var y = 0; y < h; y++) {
      final sy = (y - dy).clamp(0, h - 1);
      for (var x = 0; x < w; x++) {
        final i = sy * w + (x - dx).clamp(0, w - 1);
        var r = work[0][i], g = work[1][i], b = work[2][i];
        // CIColorControls (saturation, then brightness added), then CIGammaAdjust, on the sRGB values.
        final l = 0.2125 * r + 0.7154 * g + 0.0721 * b;
        r = _gamma(l + (r - l) * clockSaturation + lift, clockGamma);
        g = _gamma(l + (g - l) * clockSaturation + lift, clockGamma);
        b = _gamma(l + (b - l) * clockSaturation + lift, clockGamma);
        out.setPixelRgb(x, y, _byte(r), _byte(g), _byte(b));
      }
    }
    return img.encodeJpg(out, quality: 92, chroma: img.JpegChroma.yuv444);
  }

  /// The screen-sized wallpaper as RGB.
  static img.Image screen(GlassSource source) {
    final out = img.Image(width: _w, height: _h);
    final r = source.background >> 16 & 0xFF, g = source.background >> 8 & 0xFF, b = source.background & 0xFF;
    out.clear(img.ColorRgb8(r, g, b));
    final bytes = source.wallpaper;
    final picture = bytes == null ? null : img.decodeImage(bytes);
    if (picture != null) {
      // ImageView CENTER_CROP: the middle of the picture at the screen's shape.
      final iw = picture.width, ih = picture.height;
      int cx = 0, cy = 0, cw = iw, ch = ih;
      if (iw * _h > ih * _w) {
        cw = (ih * _w / _h).round();
        cx = (iw - cw) ~/ 2;
      } else {
        ch = (iw * _h / _w).round();
        cy = (ih - ch) ~/ 2;
      }
      final cropped = img.copyCrop(picture, x: cx, y: cy, width: cw, height: ch);
      final sized = cw == _w && ch == _h
          ? cropped
          : img.copyResize(cropped, width: _w, height: _h, interpolation: img.Interpolation.average);
      img.compositeImage(out, sized.numChannels == 4 ? sized : sized.convert(numChannels: 3));
    }
    final keep = 1 - source.dim.clamp(0, 90) / 100;
    if (keep < 1) {
      for (final p in out) {
        p
          ..r = (p.r * keep).round()
          ..g = (p.g * keep).round()
          ..b = (p.b * keep).round();
      }
    }
    return out;
  }

  /// The strip: Glass.strip, its bottom 34 %.
  static img.Image _strip(img.Image flat, GlassLook look) {
    final share = look.blur.clamp(0, 100) / 100;
    final radius = blurRadius(look.intensity) * share, mix = clearMix(look.clear);
    final scale = mix > 0 || radius < fullSizeBelow ? 1.0 : stripScale;
    final w = (_w * scale).round(), stripH = (_h * stripShare * scale).round();
    // The part blurred: the strip and, above it, three times the blur's reach (CoreImage clamps at the picture's
    // edges, so the bottom and the sides repeat their last pixel; above the strip there's more picture).
    final sigma = radius * scale;
    final above = (sigma * 3).ceil();
    final h = math.min((_h * scale).round(), stripH + above);
    final top = (_h * scale).round() - h;
    final work = _channels(flat, scale, top, w, h);
    final sharp = mix > 0 ? [for (final c in work) Float32List.fromList(c)] : null;
    if (sigma > 0) {
      for (final c in work) {
        _gaussian(c, w, h, sigma);
      }
    }
    final out = img.Image(width: w, height: stripH);
    final sat = 1 + (saturation - 1) * share, power = 1 - (1 - lift) * share;
    final from = h - stripH;
    for (var y = 0; y < stripH; y++) {
      for (var x = 0; x < w; x++) {
        final i = (from + y) * w + x;
        var r = work[0][i], g = work[1][i], b = work[2][i];
        // CIColorControls' saturation, then CIGammaAdjust, both on the sRGB values.
        final l = 0.2125 * r + 0.7154 * g + 0.0721 * b;
        r = _gamma(l + (r - l) * sat, power);
        g = _gamma(l + (g - l) * sat, power);
        b = _gamma(l + (b - l) * sat, power);
        if (sharp != null) {
          r = r * (1 - mix) + sharp[0][i] * mix;
          g = g * (1 - mix) + sharp[1][i] * mix;
          b = b * (1 - mix) + sharp[2][i] * mix;
        }
        out.setPixelRgb(x, y, _byte(r), _byte(g), _byte(b));
      }
    }
    return out;
  }

  static double _gamma(double v, double power) => 255 * math.pow(v.clamp(0, 255) / 255, power).toDouble();
  static int _byte(double v) => v.round().clamp(0, 255);

  /// Rows [top] to [top] + [h] of [flat] at [scale] (1, or 0.5 as the mean of each 2 x 2), as three channels.
  static List<Float32List> _channels(img.Image flat, double scale, int top, int w, int h) {
    final out = [for (var c = 0; c < 3; c++) Float32List(w * h)];
    final step = scale == 1 ? 1 : 2;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var r = 0.0, g = 0.0, b = 0.0;
        for (var dy = 0; dy < step; dy++) {
          for (var dx = 0; dx < step; dx++) {
            final p = flat.getPixel(x * step + dx, (top + y) * step + dy);
            r += p.r;
            g += p.g;
            b += p.b;
          }
        }
        final n = step * step, i = y * w + x;
        out[0][i] = r / n;
        out[1][i] = g / n;
        out[2][i] = b / n;
      }
    }
    return out;
  }

  /// A Gaussian blur of standard deviation [sigma] as three box blurs, across then down, the edges repeated.
  static void _gaussian(Float32List c, int w, int h, double sigma) {
    for (final r in _boxes(sigma)) {
      _boxAcross(c, w, h, r);
      _boxDown(c, w, h, r);
    }
  }

  /// Three box radii whose blur is a Gaussian's of [sigma] (Kovesi).
  static List<int> _boxes(double sigma) {
    final ideal = math.sqrt(12 * sigma * sigma / 3 + 1);
    var wl = ideal.floor();
    if (wl.isEven) wl--;
    final wu = wl + 2;
    final m = ((12 * sigma * sigma - 3 * wl * wl - 12 * wl - 9) / (-4 * wl - 4)).round();
    return [for (var i = 0; i < 3; i++) ((i < m ? wl : wu) - 1) ~/ 2];
  }

  static void _boxAcross(Float32List c, int w, int h, int r) {
    if (r <= 0) return;
    final row = Float32List(w), n = 2 * r + 1;
    for (var y = 0; y < h; y++) {
      final o = y * w;
      for (var x = 0; x < w; x++) {
        row[x] = c[o + x];
      }
      var sum = 0.0;
      for (var k = -r; k <= r; k++) {
        sum += row[k.clamp(0, w - 1)];
      }
      for (var x = 0; x < w; x++) {
        c[o + x] = sum / n;
        sum += row[math.min(w - 1, x + r + 1)] - row[math.max(0, x - r)];
      }
    }
  }

  static void _boxDown(Float32List c, int w, int h, int r) {
    if (r <= 0) return;
    final col = Float32List(h), n = 2 * r + 1;
    for (var x = 0; x < w; x++) {
      for (var y = 0; y < h; y++) {
        col[y] = c[y * w + x];
      }
      var sum = 0.0;
      for (var k = -r; k <= r; k++) {
        sum += col[k.clamp(0, h - 1)];
      }
      for (var y = 0; y < h; y++) {
        c[y * w + x] = sum / n;
        sum += col[math.min(h - 1, y + r + 1)] - col[math.max(0, y - r)];
      }
    }
  }

  /// The rim: Glass.rim. The wallpaper with a quarter of the strip over its bottom, bent in a band at the panel's
  /// rounded edge; RGBA, see-through elsewhere.
  static img.Image _rim(img.Image flat, img.Image strip, GlassLook look) {
    final p = look.panelPx, radius = look.radiusPx;
    final out = img.Image(width: p.width, height: p.height, numChannels: 4);
    // The look the rim bends: the wallpaper, and the strip stretched over its bottom at rimBlur.
    final stripTall = (strip.height * _w / strip.width).round();
    double sample(double x, double y, int c) {
      final fx = x.clamp(0, _w - 2).toDouble(), fy = y.clamp(0, _h - 2).toDouble();
      final ix = fx.floor(), iy = fy.floor(), ax = fx - ix, ay = fy - iy;
      double at(int i, int j) {
        var v = flat.getPixel(i, j)[c].toDouble();
        final sy = j - (_h - stripTall);
        if (sy >= 0) {
          final s = strip.getPixel(
            (i * strip.width / _w).floor().clamp(0, strip.width - 1),
            (sy * strip.height / stripTall).floor().clamp(0, strip.height - 1),
          )[c];
          v = v * (1 - rimBlur) + s * rimBlur;
        }
        return v;
      }

      final a = at(ix, iy) * (1 - ax) + at(ix + 1, iy) * ax;
      final b = at(ix, iy + 1) * (1 - ax) + at(ix + 1, iy + 1) * ax;
      return a * (1 - ay) + b * ay;
    }

    final hx = p.width / 2, hy = p.height / 2;
    for (var y = 0; y < p.height; y++) {
      for (var x = 0; x < p.width; x++) {
        // How far in from the rounded edge, and the way out.
        final px = x + 0.5 - hx, py = y + 0.5 - hy;
        final qx = px.abs() - (hx - radius), qy = py.abs() - (hy - radius);
        var nx = 0.0, ny = 0.0;
        double inward;
        if (qx > 0 && qy > 0) {
          final len = math.sqrt(qx * qx + qy * qy);
          inward = radius - len;
          nx = qx / len * (px < 0 ? -1 : 1);
          ny = qy / len * (py < 0 ? -1 : 1);
        } else if (qx > qy) {
          inward = radius - qx;
          nx = px < 0 ? -1 : 1;
        } else {
          inward = radius - qy;
          ny = py < 0 ? -1 : 1;
        }
        if (inward <= -0.5 || inward >= rimWidth) continue;
        final t = 1 - math.max(0.0, inward) / rimWidth;
        final alpha = math.pow(t, 1.25).toDouble() * math.min(1.0, inward + 0.5);
        // A curved edge shows what lies further in, more so the nearer the edge.
        final move = rimBend * t * t;
        final sx = p.left + x + 0.5 - nx * move, sy = p.top + y + 0.5 - ny * move;
        int lit(int c) => _byte(255 - (255 - sample(sx, sy, c)) * (1 - rimLight * t));
        out.setPixelRgba(x, y, lit(0), lit(1), lit(2), _byte(255 * alpha));
      }
    }
    return out;
  }
}
