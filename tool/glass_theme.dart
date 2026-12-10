// Makes the Glass theme's glass pictures (assets/themes/glass/scene/: the dock's and the clock's) from its wallpaper and
// config.json, with the
// same code the editor uses (lib/core/glass.dart): dart run tool/glass_theme.dart
// test/glass_test.dart checks the shipped pictures are what this makes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tvsetup/core/glass.dart';

void main() {
  final files = makeGlassTheme(Directory('assets/themes/glass'));
  final scene = Directory('assets/themes/glass/scene')..createSync(recursive: true);
  File('${scene.path}/glass.jpg').writeAsBytesSync(files.strip);
  File('${scene.path}/glass-rim.png').writeAsBytesSync(files.rim);
  final clock = makeGlassThemeClock(Directory('assets/themes/glass'));
  File('${scene.path}/clock-glass.jpg').writeAsBytesSync(clock);
  stdout.writeln('strip ${files.strip.length} bytes, rim ${files.rim.length} bytes, clock ${clock.length} bytes');
}

Map<String, Object?> _config(Directory dir) =>
    jsonDecode(File('${dir.path}/config.json').readAsStringSync()) as Map<String, Object?>;

GlassSource _source(Directory dir, Map<String, Object?> config) {
  final hex = (config['background_color'] as String? ?? '#000000').substring(1);
  final dim = config['wallpaper_dim'];
  return GlassSource(
    wallpaper: config['wallpaper'] == true ? File('${dir.path}/wallpaper.jpg').readAsBytesSync() : null,
    background: int.parse(hex, radix: 16) & 0xFFFFFF,
    dim: dim is int ? dim : 0,
  );
}

/// The dock's pictures for the theme in [dir], as the editor makes them for its config.json and wallpaper.
GlassFiles makeGlassTheme(Directory dir) {
  final config = _config(dir);
  return GlassPictures.make(_source(dir, config), GlassLook.fromConfig(config));
}

/// The big clock's glass picture for the theme in [dir], as the editor makes it.
Uint8List makeGlassThemeClock(Directory dir) => GlassPictures.clock(_source(dir, _config(dir)));
