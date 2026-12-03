// A photo of the person's own as the theme's wallpaper: opened, cropped to the TV's 16:9, and made into the picture
// the TV gets.
//
// What the TV gets is always the same: a 1920 x 1080 JPEG (the launcher decodes the wallpaper for a 1080p screen, and a
// TV has little memory), at quality 90 with full colour detail, stepping down only if it would pass 2 MB, so it is far
// inside the launcher's limits (8.4 megapixels, WallpaperSize.java, and 10 MB, ThemePack.check). It is drawn from the
// photo's pixels and encoded from them, so nothing of the original file goes with it: no EXIF, no location, no camera
// details, no thumbnail. The photo's own rotation (EXIF orientation) is applied as it's opened: Flutter's decoder does
// that, and reports the turned size.
//
// Opening keeps the photo at most 3200 px on its longest side, enough to zoom in 1.6 times on a 4:3 photo before the
// TV's picture has fewer pixels than the screen, and about 30 MB of memory while it's open.
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

abstract final class PhotoRules {
  /// The picture the TV gets.
  static const outWidth = 1920, outHeight = 1080;
  static const aspect = 16 / 9;

  /// JPEG quality: 90, and lower only to stay under [budget].
  static const qualities = [90, 85, 80, 75, 70];
  static const budget = 2 * 1024 * 1024;

  /// The launcher's own limits: WallpaperSize.MAX_PIXELS, and the size ThemePack.check allows a picture.
  static const launcherMaxPixels = 8400000;
  static const launcherMaxBytes = 10 * 1024 * 1024;

  /// The longest side kept while cropping, and how far in the crop can zoom.
  static const keepSide = 3200;
  static const maxZoom = 4.0;

  /// A photo bigger than this isn't opened at all (a file, or its pixels).
  static const maxFileBytes = 80 * 1024 * 1024;
  static const maxPixels = 120000000;

  /// A crop narrower than this many of the photo's own pixels is stretched a lot to fill the TV, and may look soft.
  static const softBelow = 1280;

  /// The clock, its greeting and the date, on the TV's 960 x 540 dp screen (the header in home_layout.dart and the
  /// mini TV's _HeaderPainter: the greeting at 37.5 dp, the clock's baseline at 93 dp, the date after it).
  static const clockBox = ui.Rect.fromLTRB(48, 20, 440, 110);

  /// White text on a picture brighter than this (relative luminance) is under 3:1, WCAG's floor for large text.
  static const brightAbove = 0.30;

  /// The launcher's wallpaper_dim: 0 to 90 percent of black over the picture.
  static const maxDim = 90;
}

class PhotoProblem implements Exception {
  const PhotoProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Which 16:9 part of the photo the TV shows: its centre as a share of the photo's width and height, and how far in
/// it's zoomed (1 is the largest 16:9 part the photo has).
@immutable
class PhotoCrop {
  const PhotoCrop({this.cx = 0.5, this.cy = 0.5, this.zoom = 1});
  final double cx, cy, zoom;

  /// The part of a photo [photo] big that this crop takes, in the photo's pixels; always inside the photo.
  ui.Rect rectIn(ui.Size photo) {
    final z = zoom.clamp(1.0, PhotoRules.maxZoom);
    final w = math.min(photo.width, photo.height * PhotoRules.aspect) / z, h = w / PhotoRules.aspect;
    final x = (cx * photo.width).clamp(w / 2, photo.width - w / 2);
    final y = (cy * photo.height).clamp(h / 2, photo.height - h / 2);
    return ui.Rect.fromCenter(center: ui.Offset(x, y), width: w, height: h);
  }

  /// The same crop, its centre where [rectIn] puts it.
  PhotoCrop clampedTo(ui.Size photo) {
    final r = rectIn(photo);
    return PhotoCrop(
      cx: r.center.dx / photo.width,
      cy: r.center.dy / photo.height,
      zoom: zoom.clamp(1.0, PhotoRules.maxZoom),
    );
  }

  /// Moved by [by] of the photo's pixels, staying inside the photo.
  PhotoCrop movedBy(ui.Offset by, ui.Size photo) {
    final c = clampedTo(photo);
    return PhotoCrop(cx: c.cx + by.dx / photo.width, cy: c.cy + by.dy / photo.height, zoom: c.zoom).clampedTo(photo);
  }

  /// Zoomed to [to], keeping [keep] (a point of the photo, in its pixels; the middle of the crop when null) where it
  /// is in the frame.
  PhotoCrop zoomedTo(double to, ui.Size photo, {ui.Offset? keep}) {
    final r = rectIn(photo);
    final z = to.clamp(1.0, PhotoRules.maxZoom);
    final k = keep ?? r.center;
    final rel = ui.Offset((k.dx - r.left) / r.width, (k.dy - r.top) / r.height);
    final next = PhotoCrop(zoom: z).rectIn(photo).size;
    final left = k.dx - rel.dx * next.width, top = k.dy - rel.dy * next.height;
    return PhotoCrop(
      cx: (left + next.width / 2) / photo.width,
      cy: (top + next.height / 2) / photo.height,
      zoom: z,
    ).clampedTo(photo);
  }

  @override
  bool operator ==(Object other) => other is PhotoCrop && other.cx == cx && other.cy == cy && other.zoom == zoom;
  @override
  int get hashCode => Object.hash(cx, cy, zoom);
  @override
  String toString() => 'crop(${cx.toStringAsFixed(3)}, ${cy.toStringAsFixed(3)}, x${zoom.toStringAsFixed(2)})';
}

/// The photo as opened: turned the right way up, at most [PhotoRules.keepSide] on its longest side.
class PhotoSource {
  PhotoSource(this.image, {required this.width, required this.height, required this.fileBytes});
  final ui.Image image;

  /// The photo's own size, turned the right way up, and the file's size.
  final int width, height, fileBytes;

  ui.Size get size => ui.Size(image.width.toDouble(), image.height.toDouble());

  /// How many of the photo's own pixels across [crop] takes.
  double ownPixelsAcross(PhotoCrop crop) => crop.rectIn(size).width * width / image.width;

  void dispose() => image.dispose();
}

/// Opens a photo (JPEG, PNG, WebP, GIF, BMP, and HEIC where the system can read it).
Future<PhotoSource> openPhoto(Uint8List bytes) async {
  if (bytes.length > PhotoRules.maxFileBytes) throw const PhotoProblem('This photo is bigger than 80 MB.');
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final ui.ImageDescriptor d;
  try {
    d = await ui.ImageDescriptor.encoded(buffer);
  } catch (_) {
    buffer.dispose();
    throw const PhotoProblem('This file isn\'t a picture this app can open. Try a JPEG or PNG photo.');
  }
  try {
    final w = d.width, h = d.height;
    if (w <= 0 || h <= 0) throw const PhotoProblem('This picture has no size.');
    if (w * h > PhotoRules.maxPixels) throw const PhotoProblem('This photo is too large: over 120 megapixels.');
    final k = math.min(1.0, PhotoRules.keepSide / math.max(w, h));
    final codec = await d.instantiateCodec(
      targetWidth: math.max(1, (w * k).round()),
      targetHeight: math.max(1, (h * k).round()),
    );
    try {
      final frame = await codec.getNextFrame();
      return PhotoSource(frame.image, width: w, height: h, fileBytes: bytes.length);
    } catch (_) {
      throw const PhotoProblem('This photo couldn\'t be read. It may be damaged.');
    } finally {
      codec.dispose();
    }
  } finally {
    d.dispose();
    buffer.dispose();
  }
}

/// The picture made for the TV.
class PreparedPhoto {
  const PreparedPhoto({
    required this.jpeg,
    required this.quality,
    required this.clock,
    required this.luminance,
    required this.soft,
  });

  /// The 1920 x 1080 JPEG, with no EXIF or other metadata.
  final Uint8List jpeg;
  final int quality;

  /// The pixels behind the clock, RGB, for [ClockTone].
  final Uint8List clock;

  /// The whole picture's average brightness (as measureLuminance gives it), for the editor's own backdrop.
  final double luminance;

  /// The crop takes fewer than [PhotoRules.softBelow] of the photo's pixels across.
  final bool soft;
}

/// Draws [crop] of [source] at 1920 x 1080 and encodes it as the TV's JPEG, off the UI thread.
Future<PreparedPhoto> preparePhoto(PhotoSource source, PhotoCrop crop) async {
  const w = PhotoRules.outWidth, h = PhotoRules.outHeight;
  final src = crop.rectIn(source.size);
  final rec = ui.PictureRecorder();
  // Shrinking a lot reads from the picture's smaller copies (medium); near 1:1 or growing, bicubic (high).
  final quality = src.width > w * 1.5 ? ui.FilterQuality.medium : ui.FilterQuality.high;
  ui.Canvas(rec).drawImageRect(
    source.image,
    src,
    const ui.Rect.fromLTWH(0, 0, w + 0.0, h + 0.0),
    ui.Paint()..filterQuality = quality,
  );
  final pic = rec.endRecording();
  final out = await pic.toImage(w, h);
  pic.dispose();
  final ByteData? data;
  try {
    data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
  } finally {
    out.dispose();
  }
  if (data == null) throw const PhotoProblem('The photo couldn\'t be prepared for the TV.');
  final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  final clock = ClockTone.samples(rgba, w, h);
  final luminance = averageLuma(rgba);
  final (jpeg, q) = await Isolate.run(() => encodeForTv(rgba, w, h));
  return PreparedPhoto(
    jpeg: jpeg,
    quality: q,
    clock: clock,
    luminance: luminance,
    soft: source.ownPixelsAcross(crop) < PhotoRules.softBelow,
  );
}

/// The JPEG: quality 90 with full colour detail, lower only to stay under the budget. The image is made from the
/// pixels alone, so it carries no EXIF, location or colour profile; sRGB is what the TV assumes.
(Uint8List, int) encodeForTv(Uint8List rgba, int width, int height) {
  final image = img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, numChannels: 4);
  image.exif = img.ExifData();
  late Uint8List jpeg;
  for (final q in PhotoRules.qualities) {
    jpeg = img.encodeJpg(image, quality: q, chroma: img.JpegChroma.yuv444);
    if (jpeg.length <= PhotoRules.budget) return (jpeg, q);
  }
  return (jpeg, PhotoRules.qualities.last);
}

/// Rec. 709 luma of the sRGB values, 0 to 1, over a sparse grid (as measureLuminance does on a small decode).
double averageLuma(Uint8List rgba) {
  var sum = 0.0, n = 0;
  for (var i = 0; i < rgba.length; i += 4 * 97) {
    sum += 0.2126 * rgba[i] + 0.7152 * rgba[i + 1] + 0.0722 * rgba[i + 2];
    n++;
  }
  return n == 0 ? 0.5 : sum / n / 255;
}

/// How bright the picture is behind the clock, with the launcher's dim laid over it: the launcher draws black at
/// wallpaper_dim percent over the decoded picture (WallpaperPlayer.decodeForScreen), so each sRGB value is scaled.
abstract final class ClockTone {
  /// The pixels in [PhotoRules.clockBox] of a screen-sized picture, every 4th across and down, as RGB.
  static Uint8List samples(Uint8List rgba, int width, int height) {
    final k = width / 960;
    final box = PhotoRules.clockBox;
    final out = BytesBuilder(copy: false);
    for (var y = (box.top * k).round(); y < (box.bottom * k).round() && y < height; y += 4) {
      final row = Uint8List(((box.right - box.left) * k / 4).ceil() * 3);
      var j = 0;
      for (var x = (box.left * k).round(); x < (box.right * k).round() && x < width && j < row.length; x += 4) {
        final i = (y * width + x) * 4;
        row[j++] = rgba[i];
        row[j++] = rgba[i + 1];
        row[j++] = rgba[i + 2];
      }
      out.add(Uint8List.sublistView(row, 0, j));
    }
    return out.toBytes();
  }

  static double _linear(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

  /// The relative luminance of the brightest quarter of [samples] once dimmed by [dim] percent: what the clock's
  /// digits are most likely to sit on.
  static double brightness(Uint8List samples, int dim) {
    final n = samples.length ~/ 3;
    if (n == 0) return 0;
    final keep = 1 - dim.clamp(0, PhotoRules.maxDim) / 100;
    final l = Float64List(n);
    for (var i = 0; i < n; i++) {
      double c(int o) => _linear(samples[i * 3 + o] / 255 * keep);
      l[i] = 0.2126 * c(0) + 0.7152 * c(1) + 0.0722 * c(2);
    }
    l.sort();
    final top = l.sublist(n - math.max(1, n ~/ 4));
    return top.reduce((a, b) => a + b) / top.length;
  }

  static bool tooBright(Uint8List samples, int dim) => brightness(samples, dim) > PhotoRules.brightAbove;

  /// The least dim, in steps of 5, that keeps the clock readable; null when even the most isn't enough.
  static int? enoughDim(Uint8List samples) {
    for (var d = 0; d <= PhotoRules.maxDim; d += 5) {
      if (!tooBright(samples, d)) return d;
    }
    return null;
  }
}

/// The clock's samples of a picture that isn't a photo (a theme's own wallpaper), as the launcher shows it: centre
/// cropped to the screen, drawn at a quarter of 1080p.
Future<Uint8List> clockSamplesOf(ui.Image image) async {
  const w = 480, h = 270;
  final iw = image.width.toDouble(), ih = image.height.toDouble();
  final src = iw / ih > PhotoRules.aspect
      ? ui.Rect.fromLTWH((iw - ih * PhotoRules.aspect) / 2, 0, ih * PhotoRules.aspect, ih)
      : ui.Rect.fromLTWH(0, (ih - iw / PhotoRules.aspect) / 2, iw, iw / PhotoRules.aspect);
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawImageRect(
    image,
    src,
    const ui.Rect.fromLTWH(0, 0, w + 0.0, h + 0.0),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final pic = rec.endRecording();
  final out = await pic.toImage(w, h);
  pic.dispose();
  final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
  out.dispose();
  if (data == null) return Uint8List(0);
  return ClockTone.samples(data.buffer.asUint8List(), w, h);
}
