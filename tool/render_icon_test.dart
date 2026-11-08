// Renders the app icon (lib/ui/app_icon.dart) to PNG files:
//
//   ICON_OUT=folder flutter test tool/render_icon_test.dart
//
// writes icon-mac-1024.png (Apple's grid, transparent around it) and icon-square-1024.png (full square, for Windows).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/ui/app_icon.dart';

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
  });
}
