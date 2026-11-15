// Renders the app icon (lib/ui/app_icon.dart) to PNG files:
//
//   ICON_OUT=folder flutter test tool/render_icon_test.dart
//
// writes icon-mac-1024.png (Apple's grid, transparent around it), icon-square-1024.png (full square, for Windows) and
// icon-android-1024.png (Android's adaptive icon background: the square at 92 of 108 dp, its edge outside the 72 the mask shows, navy
// beyond it for the mask and parallax). tool/android_icons.sh scales the last into the mipmap folders.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/ui/app_icon.dart';
import 'package:tvsetup/ui/night_wave.dart' show NightWavePalette;

void main() {
  test('render', () async {
    final out = Directory(Platform.environment['ICON_OUT']!)..createSync(recursive: true);
    for (final (name, mac) in [('icon-mac-1024.png', true), ('icon-square-1024.png', false)]) {
      final rec = ui.PictureRecorder();
      paintAppIcon(ui.Canvas(rec), 1024, macGrid: mac);
      final image = await rec.endRecording().toImage(1024, 1024);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${out.path}/$name').writeAsBytesSync(png!.buffer.asUint8List());
    }
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawRect(
      const ui.Rect.fromLTWH(0, 0, 1024, 1024),
      ui.Paint()
        ..shader = ui.Gradient.linear(const ui.Offset(0, 0), const ui.Offset(0, 1024), const [
          ui.Color(0xFF071230),
          NightWavePalette.baseTop,
        ]),
    );
    // Bigger than the 72 dp the mask shows, so the square's own edge stays outside it and only the wave shows.
    const inner = 1024 * 92 / 108;
    c.translate((1024 - inner) / 2, (1024 - inner) / 2);
    paintAppIcon(c, inner, macGrid: false);
    final image = await rec.endRecording().toImage(1024, 1024);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${out.path}/icon-android-1024.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}
