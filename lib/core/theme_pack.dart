// The shareable theme format. A theme is manifest.json + config.json + pictures (and the clock's font in fonts/), the
// same files the launcher reads, so applying one is copying files. A .tvtheme file is a zip of exactly this folder.
//
// Every theme is checked before it's shown or sent: known file names only, config.json no bigger than 256 KB with only
// known keys, wallpapers under 10 MB and no bigger than the launcher decodes (8.4 megapixels, a little over 4K). The
// only fonts a theme may carry are the two free ones this app has (Outfit, and Roboto Flex's clock digits) and fonts of
// the person's own, named by their content (fonts/own-<md5>.ttf or .otf), each checked again here as a font
// (font_file.dart) and against its name, and a font the config names must be in the theme.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'font_file.dart';
import 'installer.dart';

class ThemeManifest {
  const ThemeManifest({
    required this.id,
    required this.name,
    required this.description,
    required this.format,
    required this.minLauncher,
    required this.licences,
  });

  final String id, name, description;
  final int format;
  final String minLauncher;

  /// File (or folder/) to its licence and credit, e.g. "wallpaper.jpg": "MIT, drawn in code by ...".
  final Map<String, String> licences;

  static const currentFormat = 1;

  factory ThemeManifest.fromJson(Map<String, dynamic> m) => ThemeManifest(
    id: m['id'] as String,
    name: m['name'] as String,
    description: (m['description'] as String?) ?? '',
    format: m['format'] as int,
    minLauncher: (m['min_launcher'] as String?) ?? '0',
    licences: Map<String, String>.from((m['licences'] as Map?) ?? const {}),
  );
}

class ThemePack {
  ThemePack(this.manifest, this.files, {this.onTv = const {}, this.fromTv = false, this.picture, this.original});
  final ThemeManifest manifest;

  /// The theme read from the TV ("Your TV's theme", core/tv_theme.dart), not one this app ships. It goes back as it
  /// came: keys and files this app doesn't know stay in it.
  final bool fromTv;

  /// Its id: one TV's theme at a time.
  static const fromTvId = 'from-tv';

  /// What the TV shows behind Home, for this app's own screens only (a layered scene made into one picture); null
  /// means the theme's wallpaper file. Never sent.
  final Uint8List? picture;

  /// The TV's config.json byte for byte, watchlist and all: sent back when nothing in it changed.
  final Uint8List? original;

  /// The wallpaper as this app draws it and makes glass from it.
  Uint8List? get wallpaper => picture ?? files['wallpaper.jpg'] ?? files['wallpaper.png'];

  /// Relative path on the TV (config.json, wallpaper.jpg, wallpapers/a.jpg) to its bytes. The manifest isn't sent.
  final Map<String, Uint8List> files;

  /// Fonts of the person's own that config.json names and the TV already has, checked by their MD5 there: kept on the
  /// TV as they are, neither sent nor deleted (Installer.keepOwnFonts).
  final Set<String> onTv;

  Map<String, dynamic> get config => jsonDecode(utf8.decode(files['config.json']!)) as Map<String, dynamic>;

  Map<String, String> get sums => {for (final e in files.entries) e.key: md5.convert(e.value).toString()};

  int get bytes => files.values.fold(0, (a, b) => a + b.length);

  /// Problems that stop the theme from being used, in words; empty when it's fine.
  List<String> check() {
    final problems = <String>[];
    if (manifest.format > ThemeManifest.currentFormat) problems.add('Made for a newer version of this app.');
    if (!RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(manifest.id))
      problems.add('Its id has characters that are not allowed.');
    final config = files['config.json'];
    if (config == null) {
      problems.add('It has no config.json.');
    } else {
      if (config.length > 256 * 1024) problems.add('config.json is bigger than 256 KB.');
      try {
        final keys = (jsonDecode(utf8.decode(config)) as Map<String, dynamic>).keys;
        final unknown = keys.where((k) => !knownKeys.contains(k)).toList();
        if (unknown.isNotEmpty && !fromTv)
          problems.add('config.json has keys this app does not know: ${unknown.join(', ')}.');
      } catch (_) {
        problems.add('config.json is not valid JSON.');
      }
    }
    if (fromTv) {
      // It was on the TV already: only what this app would write where is checked, not what the TV had in it.
      for (final f in files.keys) {
        if (!Installer.managed(f)) problems.add('$f is not a file a theme may carry.');
      }
      return problems;
    }
    for (final f in fontFiles) {
      if (!files.containsKey(f) && !onTv.contains(f)) {
        problems.add('config.json names $f, which the theme doesn\'t have.');
      }
    }
    for (final f in onTv) {
      if (!FontFile.ownPath.hasMatch(f)) problems.add('$f is not a font that can stay on the TV.');
    }
    for (final e in files.entries) {
      if (!allowedPath.hasMatch(e.key)) problems.add('${e.key} is not a file a theme may carry.');
      if (FontFile.ownPath.hasMatch(e.key)) {
        try {
          final info = FontFile.inspect(e.value);
          if (info.path != e.key) problems.add('${e.key} isn\'t the font its name says.');
        } on FontProblem catch (p) {
          problems.add('${e.key}: ${p.message}');
        }
      }
      if (e.key.endsWith('.jpg') || e.key.endsWith('.png') || e.key.endsWith('.webp')) {
        if (e.value.length > 10 * 1024 * 1024) problems.add('${e.key} is bigger than 10 MB.');
        final size = pictureSize(e.value);
        if (size != null && size.$1 * size.$2 > maxPicturePixels) {
          problems.add('${e.key} is ${size.$1} x ${size.$2}, more than the launcher shows (4K at most).');
        }
      }
    }
    return problems;
  }

  /// The launcher refuses a picture with more pixels than this (WallpaperSize.MAX_PIXELS): 4K and a little more.
  static const maxPicturePixels = 8400000;

  /// A JPEG's or PNG's width and height from its header alone, or null for anything else.
  static (int, int)? pictureSize(Uint8List bytes) {
    final img.Decoder decoder;
    if (bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      decoder = img.JpegDecoder();
    } else if (bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50) {
      decoder = img.PngDecoder();
    } else {
      return null;
    }
    final info = decoder.startDecode(bytes);
    return info == null ? null : (info.width, info.height);
  }

  /// The font files the config's fonts key names, from the theme's own folder.
  List<String> get fontFiles {
    try {
      final f = config['fonts'];
      if (f is! Map) return const [];
      return [
        for (final place in f.values)
          if (place is Map && place['file'] is String) (place['file'] as String).trim(),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// config.json, wallpaper.jpg/.png, pictures in lower-case folders, as the launcher's theme tools allow (the glass
  /// dock's scene/glass.jpg and scene/glass-rim.png among them), the free fonts this app carries, and fonts of the
  /// person's own (FontFile.ownPath).
  static final allowedPath = RegExp(
    r'^(config\.json|wallpaper\.(jpg|png)|[a-z0-9_-]+/[A-Za-z0-9_.-]+\.(jpg|jpeg|png|webp)|wallpapers/captions\.txt|'
    r'fonts/(outfit|clock_digits|roboto_flex)\.ttf|fonts/own-[0-9a-f]{12}\.(ttf|otf))$',
  );

  /// The config keys a shared theme may set: the look and the dock, not the TV's own wiring (inputs, Live TV, vendor
  /// actions).
  static const knownKeys = {
    'background_color',
    'wallpaper',
    'wallpaper_rotation_minutes',
    'wallpaper_true_color',
    'wallpaper_dim',
    'ambient_glow',
    'dock_opacity',
    'app_glow',
    'focus_overshoot',
    'columns',
    'rows_below_dock',
    'dock_title',
    'dock_row',
    'always_show_names',
    'icon_only_buttons',
    'icon_only_inputs',
    'top_menu',
    'show_network_pill',
    'show_inputs_pill',
    'wifi_status_color',
    'reduced_motion',
    'animations',
    'advanced_effects',
    'fill_dock',
    'dock_apps',
    'app_colors',
    'dock_taglines',
    'reorder_button',
    'library_button',
    'more_apps',
    'app_library',
    'greeting_name',
    'shamsi_date',
    // The glass dock (core/glass.dart): the Dock and Adjust pages.
    'icon_dock',
    'icon_dock_size',
    'dock_align',
    'glass_intensity',
    'dock_transparency',
    'glass_shine',
    'glass_sweep',
    'glass_strip',
    'glass_rim',
    'big_clock_glass',
    'dock_clear',
    'dock_blur',
    'top_buttons',
    'plain_focus',
    'dock_bottom_room',
    // The Clock page.
    'big_clock',
    'big_clock_size',
    'big_clock_top',
    'big_clock_opacity',
    'clock_only',
    'fonts',
    // The Screensaver page.
    'idle_fade_minutes',
    'screensaver',
    'screensaver_dim',
    'screensaver_fade_ms',
    'screensaver_slide_minutes',
    'wake_animation',
    'wake_animation_speed',
    'idle_key',
    'idle_key_scancodes',
    'idle_key_presses',
    // The Weather page.
    'weather_city',
    // The Watchlist and Moods pages (core/watchlist.dart, WatchlistKeys.configKeys).
    'watchlist',
    'watchlist_heading',
    'watchlist_items',
    'watchlist_effects',
    'watchlist_remove',
    'watchlist_remove_hold',
    'mood_deck',
    'mood_deck_heading',
    'mood_deck_titles',
    'mood_deck_moods',
    'mood_posters',
    'mood_posters_heading',
    'mood_watched',
    'mood_surprise_reel',
    'keep_watching',
    'keep_watching_heading',
  };
}

/// What a theme's config puts behind Home, as the launcher reads it (Config.java, SceneLayers).
abstract final class ThemePicture {
  static const layerNames = ['sky', 'clouds', 'far', 'front'];

  /// scene: the layers drawn over the wallpaper, by name; empty without a scene.
  static Map<String, String> layers(Map<String, Object?> config) {
    final s = config['scene'];
    if (s is! Map) return const {};
    return {
      for (final n in layerNames)
        if (s[n] case final String f when f.trim().isNotEmpty) n: f.trim(),
    };
  }

  /// The wallpaper file under the scene: the first of wallpapers/, else the one the config names, else wallpaper.jpg
  /// or .png; null when the wallpaper is off or there is none.
  static String? file(Map<String, Object?> config, Iterable<String> files) {
    final w = config['wallpaper'];
    if (w == false) return null;
    final turning = [
      for (final f in files)
        if (f.startsWith('wallpapers/') && !f.endsWith('.txt')) f,
    ]..sort();
    if (turning.isNotEmpty) return turning.first;
    if (w is String && files.contains(w.trim())) return w.trim();
    for (final f in const ['wallpaper.jpg', 'wallpaper.png']) {
      if (files.contains(f)) return f;
    }
    return null;
  }
}
