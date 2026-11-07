import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/ui/wallpaper_tone.dart';

void main() {
  test('dark wallpapers get no dim, bright ones up to 22%', () {
    expect(WallpaperTone.dimFor(0.05), 0);
    expect(WallpaperTone.dimFor(0.27), 0);
    expect(WallpaperTone.dimFor(0.29), 0);
    expect(WallpaperTone.dimFor(0.45), closeTo(0.11, 0.001));
    expect(WallpaperTone.dimFor(0.9), 0.22);
  });

  test('both shipped wallpapers count as dark', () async {
    for (final id in ['ruska', 'dusk-peaks']) {
      final l = await measureLuminance(File('assets/themes/$id/wallpaper.jpg').readAsBytesSync());
      expect(WallpaperTone.dimFor(l), 0, reason: '$id measures ${l.toStringAsFixed(3)}');
    }
  });
}
