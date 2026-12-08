// How the launcher reads a theme's fonts (ThemeFonts.java, launcher 2.9), for the Fonts page, the Clock page and the
// mini TV.
//
// fonts is an object with up to four places, each {"bundled": "inter" | "roboto_flex"} (fonts inside the launcher) or
// {"file": "fonts/x.ttf", "axes": {"wght": 300}} (a .ttf or .otf in the theme's fonts/ folder, with a variable
// font's axes). A place left out keeps the launcher's own fonts there; so does one whose file is missing or broken.
// There are no size keys: every size is the launcher's own (activity_main.xml, item_app.xml, BigClock, MainActivity).
//
//   clock: the small clock and its AM/PM (Outfit Light 52 sp, Outfit Medium 15 sp), the big clock's digits (the
//     clock digits, sized by big_clock_size) and the screensaver's clock (Outfit Light 150 sp).
//   line: the date beside the small clock (Outfit 14 sp), the big clock's date line (Inter 17 sp) and the weather's
//     reading (Outfit Light 24 sp beside the small clock, the big clock's line on the big one).
//   labels: the app names under the dock's tiles (Outfit Medium 14 sp) and on letter tiles (Outfit 13 sp), and the
//     Keep watching row, watchlist and mood cards.
//   taglines: the line above the dock (Outfit Light 48 sp, 30 sp for a tagline).
//
// This app offers the free fonts the launcher bundles (Outfit, Inter, Roboto Flex, and Roboto Flex's clock digits for
// the clock only, which have nothing but digits and the colon) and a font of the person's own (core/font_file.dart).
// Outfit and the clock digits aren't "bundled" choices in the launcher, so where they aren't a place's own default
// they go as files from this app (assets/fonts/), as the Clock page always did. Nothing is written where the font
// chosen is the place's own default.
import 'dart:ui' show FontVariation;

import '../core/font_file.dart';

/// Where a theme's font goes, as ThemeFonts names them.
enum FontPlace {
  clock('Clock', 'The time, on Home and on the screensaver'),
  line('Date and weather', 'The date beside the clock and the weather\'s reading'),
  labels('App names', 'Names on the dock\'s tiles and under them'),
  taglines('Line above the dock', 'The app\'s name or its tagline, large');

  const FontPlace(this.title, this.detail);
  final String title, detail;

  /// The key inside fonts.
  String get key => name;

  /// How Outfit is set when this app writes it as a file for this place: as light as the launcher draws it there.
  double get outfitWeight => switch (this) {
    clock || taglines => 300,
    line => 400,
    labels => 500,
  };
}

/// The fonts this app offers. [own] is a font of the person's own; [theme] a file the theme itself carries, kept as it
/// is but not drawn here.
enum TvFont {
  outfit('Outfit', 'The launcher\'s own'),
  inter('Inter', 'Clean and even'),
  robotoFlex('Roboto Flex', 'Upright and sturdy'),
  clockDigits('Clock digits', 'Roboto Flex\'s thin clock figures'),
  own('My own font', 'A .ttf or .otf file of yours'),
  theme('The theme\'s font', 'Kept as the theme has it');

  const TvFont(this.title, this.detail);
  final String title, detail;

  /// The family the mini TV draws a free font with; the theme's own shows as Outfit.
  String get family => switch (this) {
    outfit || theme || own => 'Outfit',
    inter => 'Inter',
    robotoFlex => 'RobotoFlex',
    clockDigits => 'ClockDigits',
  };

  /// How tall a digit is as a share of the text size: BigClock.DIGIT_SHARE for the clock digits, and for the others
  /// what BigClock.digitShare measures ('0' at 1000 px, the glyph's bounds), so big_clock_size means the same in each.
  double get digitShare => switch (this) {
    clockDigits || own => 0.765,
    outfit || theme => 0.708,
    inter => 0.747,
    robotoFlex => 0.739,
  };

  /// The free fonts [place] can have: the clock digits only on the clock, since they have no letters.
  static List<TvFont> freeFor(FontPlace place) => [
    outfit,
    inter,
    robotoFlex,
    if (place == FontPlace.clock) clockDigits,
  ];

  /// The files in the theme's fonts/ folder this app sends from its own assets.
  static const files = {
    'fonts/outfit.ttf': 'assets/fonts/Outfit.ttf',
    'fonts/clock_digits.ttf': 'assets/fonts/ClockDigits.ttf',
  };
}

/// The fonts of the person's own this app has read, by their path in the theme (FontFileInfo.path): what the mini TV
/// draws them with, and their bytes for Put on TV. Kept in memory only: they go to the TV's theme and nowhere else.
abstract final class OwnFonts {
  static final Map<String, ({FontFileInfo info, List<int> bytes})> _known = {};

  static void remember(FontFileInfo info, List<int> bytes) => _known[info.path] = (info: info, bytes: bytes);

  static FontFileInfo? infoOf(String path) => _known[path]?.info;
  static List<int>? bytesOf(String path) => _known[path]?.bytes;

  /// [path] as a place's font: a variable font always with its weight written (regular, 400, where it has it), since
  /// a variable font's own default can be its thinnest, and the TV and the mini TV must draw the same instance.
  static PlaceFont pick(String path) {
    final w = infoOf(path)?.weight;
    return PlaceFont(TvFont.own, file: path, axes: w == null ? const {} : {'wght': 400.0.clamp(w.min, w.max)});
  }

  /// The family the mini TV draws [path] with, once it's loaded (EditorController.addOwnFont).
  static String familyOf(String path) => 'TvOwn-${path.substring(path.lastIndexOf('-') + 1, path.lastIndexOf('.'))}';
}

/// What a place is drawn in: one of [TvFont], with the file and axes of an own font or a theme's.
class PlaceFont {
  const PlaceFont(this.font, {this.file, this.axes = const {}});
  final TvFont font;

  /// The file in the theme's fonts/ folder, for [TvFont.own] and [TvFont.theme].
  final String? file;

  /// A variable own font's axes, as sent.
  final Map<String, double> axes;

  static const outfit = PlaceFont(TvFont.outfit);

  /// The family the mini TV draws it with.
  String get family => font == TvFont.own && file != null ? OwnFonts.familyOf(file!) : font.family;

  /// The weight and other axes it's drawn with in [place]: Outfit at its weight there, the bundled fonts at their
  /// regular instance, an own font at its axes (its own default when it has none).
  List<FontVariation> variationsIn(FontPlace place) => switch (font) {
    TvFont.outfit || TvFont.theme => [FontVariation('wght', place.outfitWeight)],
    TvFont.own => [for (final e in axes.entries) FontVariation(e.key, e.value)],
    _ => const [FontVariation('wght', 400)],
  };

  double get digitShare =>
      font == TvFont.own && file != null ? OwnFonts.infoOf(file!)?.digitShare ?? font.digitShare : font.digitShare;

  /// Its name, as the page shows it.
  String get title => font == TvFont.own && file != null
      ? (OwnFonts.infoOf(file!)?.family.isNotEmpty ?? false)
            ? OwnFonts.infoOf(file!)!.family
            : 'My own font'
      : font.title;

  @override
  bool operator ==(Object other) =>
      other is PlaceFont &&
      other.font == font &&
      other.file == file &&
      other.axes.length == axes.length &&
      axes.entries.every((e) => other.axes[e.key] == e.value);

  @override
  int get hashCode => Object.hash(font, file, Object.hashAllUnordered(axes.entries.map((e) => (e.key, e.value))));

  @override
  String toString() => 'PlaceFont(${font.name}${file == null ? '' : ' $file'}${axes.isEmpty ? '' : ' $axes'})';
}

abstract final class FontKeys {
  static const fonts = 'fonts';

  /// What fonts.[place] says, or null when it names no font the launcher would use (unset, or not an object).
  static PlaceFont? pickOf(Object? fonts, FontPlace place) {
    if (fonts is! Map) return null;
    final o = fonts[place.key];
    if (o is! Map) return null;
    final bundled = o['bundled'];
    if (bundled == 'inter') return const PlaceFont(TvFont.inter);
    if (bundled == 'roboto_flex') return const PlaceFont(TvFont.robotoFlex);
    final file = o['file'];
    if (file is! String || file.trim().isEmpty) return null;
    final path = file.trim();
    if (path == 'fonts/outfit.ttf') return PlaceFont.outfit;
    if (path == 'fonts/clock_digits.ttf') return const PlaceFont(TvFont.clockDigits);
    if (FontFile.ownPath.hasMatch(path)) {
      final axes = o['axes'];
      return PlaceFont(
        TvFont.own,
        file: path,
        axes: {
          if (axes is Map)
            for (final e in axes.entries)
              if (e.key is String && (e.key as String).length == 4 && e.value is num)
                e.key as String: (e.value as num).toDouble(),
        },
      );
    }
    return PlaceFont(TvFont.theme, file: path);
  }

  /// The launcher's own font for [place] when fonts leaves it out: the big clock's digits and its Inter line, Outfit
  /// everywhere else.
  static PlaceFont fallback(FontPlace place, {required bool big}) => switch (place) {
    FontPlace.clock when big => const PlaceFont(TvFont.clockDigits),
    FontPlace.line when big => const PlaceFont(TvFont.inter),
    _ => PlaceFont.outfit,
  };

  /// fonts.[place] for [f] with the [big] or small clock: null where that is the place's own default. The theme's own
  /// font is never encoded here: it's kept as the theme had it.
  static Map<String, Object>? encode(PlaceFont f, FontPlace place, {required bool big}) {
    if (f.font != TvFont.own && f.font == fallback(place, big: big).font) return null;
    return switch (f.font) {
      TvFont.inter => {'bundled': 'inter'},
      TvFont.robotoFlex => {'bundled': 'roboto_flex'},
      TvFont.outfit => {
        'file': 'fonts/outfit.ttf',
        'axes': {'wght': place.outfitWeight.round()},
      },
      TvFont.clockDigits => {'file': 'fonts/clock_digits.ttf'},
      TvFont.own => {
        'file': f.file!,
        if (f.axes.isNotEmpty) 'axes': {for (final e in f.axes.entries) e.key: _number(e.value)},
      },
      TvFont.theme => null,
    };
  }

  static num _number(double v) => v == v.roundToDouble() ? v.round() : v;

  /// The fonts/ files [config] needs from this app's assets: the ones fonts names that this app carries.
  static Set<String> appFilesFor(Map<String, Object?> config) => {
    for (final path in _files(config))
      if (TvFont.files.containsKey(path)) path,
  };

  /// The fonts of the person's own [config] names.
  static Set<String> ownFilesFor(Map<String, Object?> config) => {
    for (final path in _files(config))
      if (FontFile.ownPath.hasMatch(path)) path,
  };

  static Iterable<String> _files(Map<String, Object?> config) sync* {
    final f = config[fonts];
    if (f is! Map) return;
    for (final place in f.values) {
      if (place is Map && place['file'] is String) yield (place['file'] as String).trim();
    }
  }
}

/// The theme's fonts as the launcher uses them: each place's chosen font, null where it keeps its own.
class FontLook {
  const FontLook({this.big = false, this.chosen = const {}});
  final bool big;
  final Map<FontPlace, PlaceFont> chosen;

  factory FontLook.fromConfig(Map<String, Object?> c) {
    final f = c[FontKeys.fonts];
    return FontLook(big: c['big_clock'] == true, chosen: {for (final p in FontPlace.values) p: ?FontKeys.pickOf(f, p)});
  }

  PlaceFont? operator [](FontPlace p) => chosen[p];

  /// What [p] shows: its font, else the launcher's own there.
  PlaceFont shown(FontPlace p) => chosen[p] ?? FontKeys.fallback(p, big: big);

  @override
  bool operator ==(Object other) =>
      other is FontLook &&
      other.big == big &&
      other.chosen.length == chosen.length &&
      chosen.entries.every((e) => other.chosen[e.key] == e.value);

  @override
  int get hashCode => Object.hash(big, Object.hashAllUnordered(chosen.entries.map((e) => (e.key, e.value))));
}
