// How the launcher reads a theme's clock and screensaver keys (Config.java, launcher 2.9), for the Clock and
// Screensaver pages and the mini TV. Same keys, same defaults (config.xml), same rule as home_look.dart: a value of the
// wrong type, or a number outside the launcher's range, is ignored and the default stays.
//
// The clock:
//   big_clock (false): the time large in the middle, with the date above it, instead of the small clock at the top
//     left (BigClock.java). Its size, place and opacity have keys of their own; the small clock has none.
//   big_clock_size (34, 15 to 50): the digits' height as a share of the screen's height.
//   big_clock_top (16, 5 to 40): where the digits' top is, as a share of the screen's height.
//   big_clock_opacity (80, 30 to 100): how solid the digits are.
//   clock_only (false): the small clock without its greeting and date. The big clock always has its date line.
//   fonts.clock: the clock's font (ThemeFonts.java), {"bundled": "inter" | "roboto_flex"} or {"file": "fonts/x.ttf",
//     "axes": {...}} for a font in the theme's fonts/ folder. Unset, the small clock and the screensaver's clock are
//     Outfit Light and the big clock is the launcher's clock digits (res/font/clock_digits.ttf, from Roboto Flex).
//
// The launcher has no 12 or 24-hour key: its clocks are TextClocks, which follow the TV's own setting (the system
// setting time_12_24), so the Clock page changes that setting instead, backed up and put back by Undo everything.
//
// The screensaver (MainActivity's idle fade, Screensaver.java):
//   idle_fade_minutes (0 = off, up to 1440): minutes untouched on Home before everything but the background fades.
//   screensaver ("wallpaper"): what shows then: "wallpaper", "clock" (a big clock), "clock_weather", or "slideshow"
//     (the pictures in the theme's screensaver/ folder). The page's own photo is screensaver/photo.jpg.
//   screensaver_dim (0, 0 to 80): black over the screen while it shows.
//   wake_animation (false): a button brings the dock back up from below on a spring instead of a plain fade.
//   idle_key (false), idle_key_scancodes, idle_key_presses (3, 2 to 5): quick presses of one remote button show the
//     idle screen at once. Needs the launcher's Home key helper (HomeKeyService), and a button known for the remote.
import 'dart:ui' show FontVariation;

/// The clock fonts this app offers: the free fonts the launcher bundles. [theme] is a font of the theme's own, which is
/// kept as it is but can't be drawn here.
enum ClockFont {
  outfit('Outfit', 'The launcher\'s own'),
  inter('Inter', 'Clean and even'),
  robotoFlex('Roboto Flex', 'Upright and sturdy'),
  clockDigits('Clock digits', 'Roboto Flex\'s thin clock figures'),
  theme('The theme\'s font', 'Kept as the theme has it');

  const ClockFont(this.title, this.detail);
  final String title, detail;

  /// The font family the mini TV draws it with, and its weight. The theme's own font can't be drawn here: it shows as
  /// the launcher's default for that clock.
  String get family => switch (this) {
    outfit || theme => 'Outfit',
    inter => 'Inter',
    robotoFlex => 'RobotoFlex',
    clockDigits => 'ClockDigits',
  };

  /// Outfit is Light on the TV (font_light, or the axes this app sends); the others are their regular instance.
  List<FontVariation> get variations => [FontVariation('wght', family == 'Outfit' ? 300 : 400)];

  /// How tall a digit is as a share of the text size: BigClock.DIGIT_SHARE for the clock digits, and for the others
  /// what BigClock.digitShare measures ('0' at 1000 px, the glyph's bounds), so big_clock_size means the same in each.
  double get digitShare => switch (this) {
    clockDigits => 0.765,
    outfit || theme => 0.708,
    inter => 0.747,
    robotoFlex => 0.739,
  };

  /// The file in the theme's fonts/ folder this font needs, if any, and the app's asset it comes from.
  static const files = {
    'fonts/outfit.ttf': 'assets/fonts/Outfit.ttf',
    'fonts/clock_digits.ttf': 'assets/fonts/ClockDigits.ttf',
  };
}

abstract final class ClockKeys {
  static const big = 'big_clock', size = 'big_clock_size', top = 'big_clock_top', opacity = 'big_clock_opacity';
  static const clockOnly = 'clock_only', fonts = 'fonts', clockPlace = 'clock';

  /// The launcher's defaults and ranges (config.xml, Config.java).
  static const sizeDefault = 34, sizeMin = 15, sizeMax = 50;
  static const topDefault = 16, topMin = 5, topMax = 40;
  static const opacityDefault = 80, opacityMin = 30, opacityMax = 100;

  /// What fonts.clock says, or null when it doesn't name a font the launcher would use (unset, or not an object).
  static ClockFont? fontOf(Object? fonts) {
    if (fonts is! Map) return null;
    final o = fonts[clockPlace];
    if (o is! Map) return null;
    final bundled = o['bundled'];
    if (bundled == 'inter') return ClockFont.inter;
    if (bundled == 'roboto_flex') return ClockFont.robotoFlex;
    final file = o['file'];
    if (file is! String || file.trim().isEmpty) return null;
    return switch (file.trim()) {
      'fonts/outfit.ttf' => ClockFont.outfit,
      'fonts/clock_digits.ttf' => ClockFont.clockDigits,
      _ => ClockFont.theme,
    };
  }

  /// The launcher's own font for each clock when fonts.clock is unset.
  static ClockFont fallback({required bool big}) => big ? ClockFont.clockDigits : ClockFont.outfit;

  /// fonts.clock for [font] on the [big] or small clock: null where the launcher's default already is that font. The
  /// theme's own font is never encoded here: it's kept as the theme had it.
  static Map<String, Object>? encode(ClockFont font, {required bool big}) => switch (font) {
    _ when font == fallback(big: big) => null,
    ClockFont.inter => {'bundled': 'inter'},
    ClockFont.robotoFlex => {'bundled': 'roboto_flex'},
    ClockFont.outfit => {
      'file': 'fonts/outfit.ttf',
      'axes': {'wght': 300},
    },
    ClockFont.clockDigits => {'file': 'fonts/clock_digits.ttf'},
    ClockFont.theme => null,
  };

  /// The fonts/ files [config] needs from this app: the ones fonts names that this app carries.
  static Set<String> filesFor(Map<String, Object?> config) {
    final f = config[fonts];
    if (f is! Map) return const {};
    return {
      for (final place in f.values)
        if (place is Map && place['file'] is String && ClockFont.files.containsKey((place['file'] as String).trim()))
          (place['file'] as String).trim(),
    };
  }
}

/// The clock as the launcher shows it.
class ClockLook {
  const ClockLook({
    this.big = false,
    this.size = ClockKeys.sizeDefault,
    this.top = ClockKeys.topDefault,
    this.opacity = ClockKeys.opacityDefault,
    this.clockOnly = false,
    this.chosenFont,
  });

  final bool big;
  final int size, top, opacity;
  final bool clockOnly;

  /// fonts.clock, or null when unset.
  final ClockFont? chosenFont;

  /// The font the clock shows in: fonts.clock, else the launcher's own for this clock.
  ClockFont get font => chosenFont ?? ClockKeys.fallback(big: big);

  /// The font the screensaver's clock shows in: fonts.clock, else Outfit Light.
  ClockFont get saverFont => chosenFont ?? ClockFont.outfit;

  factory ClockLook.fromConfig(Map<String, Object?> c) {
    bool b(String k, bool fallback) => c[k] is bool ? c[k] as bool : fallback;
    return ClockLook(
      big: b(ClockKeys.big, false),
      size: intKey(c, ClockKeys.size, ClockKeys.sizeDefault, ClockKeys.sizeMin, ClockKeys.sizeMax),
      top: intKey(c, ClockKeys.top, ClockKeys.topDefault, ClockKeys.topMin, ClockKeys.topMax),
      opacity: intKey(c, ClockKeys.opacity, ClockKeys.opacityDefault, ClockKeys.opacityMin, ClockKeys.opacityMax),
      clockOnly: b(ClockKeys.clockOnly, false),
      chosenFont: ClockKeys.fontOf(c[ClockKeys.fonts]),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ClockLook &&
      other.big == big &&
      other.size == size &&
      other.top == top &&
      other.opacity == opacity &&
      other.clockOnly == clockOnly &&
      other.chosenFont == chosenFont;

  @override
  int get hashCode => Object.hash(big, size, top, opacity, clockOnly, chosenFont);
}

/// Config.integer: a number in range, else [fallback].
int intKey(Map<String, Object?> c, String k, int fallback, int min, int max) {
  final v = c[k];
  if (v is! num) return fallback;
  final n = v.toInt();
  return n < min || n > max ? fallback : n;
}

/// What the faded Home shows.
enum SaverShows {
  clock('Big clock', 'The time, large, over the wallpaper'),
  wallpaper('The wallpaper', 'Everything fades, the picture stays'),
  photo('My own photo', 'A photo of yours, over everything');

  const SaverShows(this.title, this.detail);
  final String title, detail;
}

abstract final class SaverKeys {
  static const minutes = 'idle_fade_minutes', shows = 'screensaver', dim = 'screensaver_dim';
  static const wake = 'wake_animation', idleKey = 'idle_key', scancodes = 'idle_key_scancodes';
  static const presses = 'idle_key_presses';

  /// The slideshow's folder (Screensaver.FOLDER) and the page's photo in it.
  static const photoFile = 'screensaver/photo.jpg';

  static const minutesMax = 1440, dimMax = 80, pressesDefault = 3, pressesMin = 2, pressesMax = 5;

  /// "Starts after" on the page: 1 to 60 minutes; a theme's longer wait is kept until the slider moves.
  static const minutesShownMax = 60, minutesWhenOn = 5;

  /// Screensaver.mode: one of its modes, anything else is the wallpaper alone.
  static String modeOf(Object? v) {
    final s = v is String ? v.trim().toLowerCase() : '';
    return const {'clock', 'clock_weather', 'slideshow'}.contains(s) ? s : 'wallpaper';
  }
}

/// The screensaver as the launcher shows it.
class SaverLook {
  const SaverLook({
    this.minutes = 0,
    this.mode = 'wallpaper',
    this.dim = 0,
    this.wake = false,
    this.idleKey = false,
    this.scancodes = const [],
    this.presses = SaverKeys.pressesDefault,
  });

  final int minutes;

  /// The launcher's mode: wallpaper, clock, clock_weather or slideshow.
  final String mode;
  final int dim;
  final bool wake, idleKey;
  final List<int> scancodes;
  final int presses;

  bool get on => minutes > 0;

  /// What the page offers for [mode]: clock_weather shows its clock (this app sets no weather place).
  SaverShows get shows => switch (mode) {
    'clock' || 'clock_weather' => SaverShows.clock,
    'slideshow' => SaverShows.photo,
    _ => SaverShows.wallpaper,
  };

  bool get showsClock => mode == 'clock' || mode == 'clock_weather';

  factory SaverLook.fromConfig(Map<String, Object?> c) {
    bool b(String k) => c[k] is bool ? c[k] as bool : false;
    final codes = c[SaverKeys.scancodes];
    return SaverLook(
      minutes: intKey(c, SaverKeys.minutes, 0, 0, SaverKeys.minutesMax),
      mode: SaverKeys.modeOf(c[SaverKeys.shows]),
      dim: intKey(c, SaverKeys.dim, 0, 0, SaverKeys.dimMax),
      wake: b(SaverKeys.wake),
      idleKey: b(SaverKeys.idleKey),
      scancodes: codes is List
          ? [
              for (final x in codes)
                if (x is num) x.toInt(),
            ]
          : const [],
      presses: intKey(c, SaverKeys.presses, SaverKeys.pressesDefault, SaverKeys.pressesMin, SaverKeys.pressesMax),
    );
  }
}
