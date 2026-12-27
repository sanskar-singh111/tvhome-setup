// The picture behind Home of a theme that came from a TV, for this app's own screens: the editor's backdrop, the mini
// TV, the glass. A plain wallpaper is used as it is; a scene's layers (SceneLayers: the sky filling the screen, the
// clouds from the top, the far and front hills on the bottom edge, each as wide as the screen) are drawn into one
// picture. Never sent to the TV, which keeps its layers.
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

import '../core/theme_pack.dart';
import '../core/tv_theme.dart';
import 'wallpaper_photo.dart';

/// A sky without holes hides the wallpaper under it.
bool _covers(Uint8List? sky) => sky != null && sky.length > 2 && sky[0] == 0xFF && sky[1] == 0xD8; // a JPEG

/// Tells the picture [tvPicture] draws from any other, by the files it's drawn from ([sums], names to MD5), and whether
/// one of them is the person's own; null when it's a file as it is, which needs no drawing.
({String key, bool own})? tvPictureKey(
  Map<String, Object?> config,
  Map<String, Uint8List> files,
  Map<String, String> sums,
  ui.Color background,
) {
  final layers = {for (final e in ThemePicture.layers(config).entries) e.key: ?files[e.value]};
  final wall = ThemePicture.file(config, files.keys);
  if (layers.isEmpty && wall != null && !wall.endsWith('.webp')) return null;
  final names = ThemePicture.layers(config);
  final from = {for (final l in layers.keys) l: names[l]!, if (wall != null && !_covers(layers['sky'])) 'wall': wall};
  final text = [
    'picture 1',
    background.toARGB32(),
    for (final e in from.entries) '${e.key} ${sums[e.value]}',
  ].join('\n');
  return (key: md5.convert(utf8.encode(text)).toString(), own: from.values.any(TvThemeReader.personal));
}

/// What [config] shows behind Home from [files], as a JPEG or PNG; a picture of [background] alone when there is
/// nothing.
Future<Uint8List> tvPicture(Map<String, Object?> config, Map<String, Uint8List> files, ui.Color background) async {
  final layers = {for (final e in ThemePicture.layers(config).entries) e.key: ?files[e.value]};
  final wall = ThemePicture.file(config, files.keys);
  if (layers.isEmpty && wall != null && !wall.endsWith('.webp')) return files[wall]!;

  const w = PhotoRules.outWidth, h = PhotoRules.outHeight;
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec)
    ..drawRect(const ui.Rect.fromLTWH(0, 0, w + 0.0, h + 0.0), ui.Paint()..color = background);
  final images = <ui.Image>[];
  Future<void> draw(Uint8List bytes, {required bool cover, bool top = false}) async {
    final ui.Image image;
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: w);
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    } catch (_) {
      return; // a layer the TV couldn't show either
    }
    images.add(image);
    final scale = cover ? math.max(w / image.width, h / image.height) : w / image.width;
    final dw = image.width * scale, dh = image.height * scale;
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width + 0.0, image.height + 0.0),
      ui.Rect.fromLTWH(
        (w - dw) / 2,
        cover
            ? (h - dh) / 2
            : top
            ? 0
            : h - dh,
        dw,
        dh,
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  }

  if (wall != null && !_covers(layers['sky'])) await draw(files[wall]!, cover: true);
  if (layers['sky'] case final b?) await draw(b, cover: true);
  if (layers['clouds'] case final b?) await draw(b, cover: false, top: true);
  if (layers['far'] case final b?) await draw(b, cover: false);
  if (layers['front'] case final b?) await draw(b, cover: false);

  final picture = rec.endRecording();
  final out = await picture.toImage(w, h);
  picture.dispose();
  for (final i in images) {
    i.dispose();
  }
  final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
  out.dispose();
  final rgba = data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  return _encode(rgba, w, h);
}

/// On its own, so nothing but the pixels goes to the other isolate (a canvas can't).
Future<Uint8List> _encode(Uint8List rgba, int w, int h) => Isolate.run(() => encodeForTv(rgba, w, h).$1);
