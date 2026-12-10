// Makes the Glass theme's glass pictures (assets/themes/glass/scene/) from its wallpaper and config.json, with the
// same code the editor uses (lib/core/glass.dart): dart run tool/glass_theme.dart
// test/glass_test.dart checks the shipped pictures are what this makes.
import 'dart:convert';
import 'dart:io';

import 'package:tvsetup/core/glass.dart';

void main() {
  final files = makeGlassTheme(Directory('assets/themes/glass'));
  final scene = Directory('assets/themes/glass/scene')..createSync(recursive: true);
  File('${scene.path}/glass.jpg').writeAsBytesSync(files.strip);
  File('${scene.path}/glass-rim.png').writeAsBytesSync(files.rim);
  stdout.writeln('strip ${files.strip.length} bytes, rim ${files.rim.length} bytes');
}

/// The pictures for the theme in [dir], as the editor makes them for its config.json and wallpaper.
GlassFiles makeGlassTheme(Directory dir) {
  final config = jsonDecode(File('${dir.path}/config.json').readAsStringSync()) as Map<String, Object?>;
  final hex = (config['background_color'] as String? ?? '#000000').substring(1);
  final dim = config['wallpaper_dim'];
  return GlassPictures.make(
    GlassSource(
      wallpaper: config['wallpaper'] == true ? File('${dir.path}/wallpaper.jpg').readAsBytesSync() : null,
      background: int.parse(hex, radix: 16) & 0xFFFFFF,
      dim: dim is int ? dim : 0,
    ),
    GlassLook.fromConfig(config),
  );
}
