// Test photos drawn in code, like a phone's: a bright sky with a sun at the top left (behind the TV's clock), hills
// at the bottom, stored sideways with an EXIF orientation that turns it upright, and the camera's make and a GPS
// location in its EXIF. Nothing here is a real photo.
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// What the test photo's EXIF says, to look for in what the TV gets.
const testCameraMake = 'TestCam-Make-7Q';

/// A landscape photo [width] x [height] as seen (stored [height] x [width], EXIF orientation 6), [bright] with a pale
/// sky, else a night sky.
Uint8List testPhoto({int width = 1600, int height = 1200, bool bright = true, bool sideways = true}) {
  final shown = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    final t = y / height;
    final (r, g, b) = bright
        ? ((235 - 60 * t).round(), (238 - 40 * t).round(), (245 - 20 * t).round())
        : ((10 + 20 * t).round(), (14 + 24 * t).round(), (38 + 30 * t).round());
    img.drawLine(shown, x1: 0, y1: y, x2: width - 1, y2: y, color: img.ColorRgb8(r, g, b));
  }
  // The sun near the top left; a red marker at the top right, to check which way up the photo opened.
  img.fillCircle(
    shown,
    x: width ~/ 5,
    y: height ~/ 6,
    radius: height ~/ 10,
    color: bright ? img.ColorRgb8(255, 250, 220) : img.ColorRgb8(70, 74, 90),
  );
  img.fillRect(
    shown,
    x1: width - width ~/ 12,
    y1: 0,
    x2: width - 1,
    y2: height ~/ 12,
    color: img.ColorRgb8(220, 20, 20),
  );
  // Hills.
  for (var x = 0; x < width; x++) {
    final top = (height * (0.68 + 0.08 * _wave(x / width))).round();
    img.drawLine(shown, x1: x, y1: top, x2: x, y2: height - 1, color: img.ColorRgb8(30, 52, 40));
  }
  final stored = sideways ? img.copyRotate(shown, angle: -90) : shown;
  stored.exif.imageIfd['Orientation'] = sideways ? 6 : 1;
  stored.exif.imageIfd['Make'] = testCameraMake;
  stored.exif.imageIfd['Model'] = 'Model 9';
  stored.exif.gpsIfd[0x0001] = img.IfdValueAscii('N');
  stored.exif.gpsIfd[0x0002] = img.IfdValueRational.list([
    img.Rational(60, 1),
    img.Rational(10, 1),
    img.Rational(30, 1),
  ]);
  stored.exif.gpsIfd[0x0003] = img.IfdValueAscii('E');
  stored.exif.gpsIfd[0x0004] = img.IfdValueRational.list([
    img.Rational(24, 1),
    img.Rational(56, 1),
    img.Rational(15, 1),
  ]);
  return img.encodeJpg(stored, quality: 92);
}

double _wave(double t) => (t * 7).remainder(2) < 1 ? (t * 7).remainder(1) : 1 - (t * 7).remainder(1);
