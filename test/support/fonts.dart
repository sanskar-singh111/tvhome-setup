// Real fonts for tests that render: Inter and Outfit from the app's assets and Flutter's Material icon font.
import 'dart:io';

import 'package:flutter/services.dart';

Future<void> loadFonts() async {
  final inter = FontLoader('Inter')..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
  final outfit = FontLoader('Outfit')..addFont(rootBundle.load('assets/fonts/Outfit.ttf'));
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/opt/homebrew/share/flutter';
  final icons = FontLoader('MaterialIcons')
    ..addFont(
      Future.value(
        ByteData.sublistView(
          File('$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync(),
        ),
      ),
    );
  await Future.wait([inter.load(), outfit.load(), icons.load()]);
}
