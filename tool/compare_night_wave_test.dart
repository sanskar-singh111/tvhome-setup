// Puts a reference picture and the code-drawn Night Wave side by side, at the reference's size, to compare them. The
// reference stays outside the repository; it's only read from the path given:
//
//   NIGHT_WAVE_REF=ref.webp NIGHT_WAVE_OUT=side-by-side.png flutter test tool/compare_night_wave_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/ui/night_wave.dart';

void main() {
  test('side by side', () async {
    final env = Platform.environment;
    final codec = await ui.instantiateImageCodec(File(env['NIGHT_WAVE_REF']!).readAsBytesSync());
    final ref = (await codec.getNextFrame()).image;
    final size = Size(ref.width.toDouble(), ref.height.toDouble());
    const gap = 24.0;

    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Rect.fromLTWH(0, 0, size.width * 2 + gap, size.height), Paint()..color = const Color(0xFF000000));
    c.drawImage(ref, Offset.zero, Paint());
    c.save();
    c.translate(size.width + gap, 0);
    c.clipRect(Offset.zero & size);
    paintNightWaveStill(c, size, dim: false); // the reference has no dim; the app adds 35% behind cards
    c.restore();
    final out = await rec.endRecording().toImage((size.width * 2 + gap).round(), size.height.round());
    final png = await out.toByteData(format: ui.ImageByteFormat.png);
    File(env['NIGHT_WAVE_OUT']!).writeAsBytesSync(png!.buffer.asUint8List());
  });
}
