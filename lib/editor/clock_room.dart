// Where the big clock may go without reaching the launcher's top bar (Inputs, Wi-Fi, Settings), worked out with the
// launcher's own layout (launcher 2.9, all in dp on its 960 x 540 screen):
//
// - The top bar (activity_main.xml, styles.xml TopButton, MainActivity): pills 42 dp tall, each 10 dp apart, the row's
//   right edge on the 56 dp padding and its bottom 6 dp above the header's (HomeLayout.pillsBottom). The big clock
//   keeps the header's height: the small clock goes INVISIBLE, not GONE. A labelled pill is 16 + 22 (icon) + 9 + its
//   text + 20 dp; an icon-only one 42. The Wi-Fi pill shows the network's name, up to its maxWidth (180 dp, or
//   wifi_label_width with icon-only buttons), so it's taken at that width: a long name must not change the answer.
//   A focused pill grows a little (advanced effects), so the bar keeps [gap] dp around it.
// - The date line (BigClock): its top 6.3 % of the screen's height above big_clock_top, Inter 17 sp (or fonts.line)
//   without font padding, in the middle; the date as "EEEE d MMMM", and with weather_city the icon (12 + 19 + 6 dp) and
//   "24° Thunderstorm with hail". Taken at its widest: the longest weekday, day and month, the longest condition, a
//   three-character temperature.
// - The digits (BigClock): their top at big_clock_top, their height big_clock_size % of the screen's (the text size
//   is that over the font's digit share), in the middle. Taken at their widest: four of the font's widest digit and
//   its colon, which no time is wider than, in 12 or 24-hour time.
//
// The line or the digits may only be level with the bar where they are narrow enough to stay clear of it.
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'clock_look.dart';
import 'font_look.dart';
import 'home_layout.dart';
import 'home_look.dart';
import 'weather_look.dart';

class ClockRoom {
  ClockRoom._(this.keepOut, this.lineWidth, this._digitsPerSize);

  /// The top bar and the room it keeps around it, from the screen's top: nothing of the big clock may be in here.
  final Rect keepOut;

  /// The date line at its widest, in dp.
  final double lineWidth;

  /// The digits' widest width for each percent of size.
  final double _digitsPerSize;

  static const gap = 8.0;
  static const _screen = HomeLayout.screen;

  /// BigClock.LINE_ABOVE, and the line's height: Inter's ascent and descent (0.969 + 0.242 em) at 17 sp.
  static const lineAbove = 0.063, lineHeight = 17 * 1.2109;

  /// activity_main.xml: btnWifi's maxWidth.
  static const wifiMaxWidth = 180.0;

  factory ClockRoom.of(Map<String, Object?> config) {
    final look = HomeLook.fromConfig(config);
    final clock = ClockLook.fromConfig(config);
    final weather = WeatherLook.fromConfig(config).on;
    final bar = topBar(look, config);
    final line = FontKeys.pickOf(config[FontKeys.fonts], FontPlace.line);
    return ClockRoom._(
      Rect.fromLTRB(bar.left - gap, 0, _screen.width, bar.bottom + gap),
      _lineWidth(weather, line),
      _digitsUnit(clock.font) * _screen.height / 100 / clock.font.digitShare,
    );
  }

  /// The pills, right to left from the right padding, as wide as each can get.
  static Rect topBar(HomeLook look, Map<String, Object?> config) {
    final topMenu = config['top_menu'] == true;
    final library = config['library_button'] == true && (config['app_library'] == true || config['more_apps'] == true);
    final wifiLabel = config['wifi_label_width'] is num ? (config['wifi_label_width'] as num).toDouble() : 0.0;
    double pill(String label) => 16 + 22 + 9 + _width(label, _pillStyle) + 20;
    final widths = <double>[
      // top_menu: one gear, Inputs and Wi-Fi in its menu.
      if (!topMenu && look.showInputsPill) look.iconOnlyButtons ? 42 : pill('Inputs'),
      if (!topMenu && look.showNetworkPill)
        look.iconOnlyButtons ? (wifiLabel > 0 ? wifiLabel.clamp(42, 300).toDouble() : 42) : wifiMaxWidth,
      if (!topMenu && look.reorderButton) 42,
      if (library) 42,
      topMenu || look.iconOnlyButtons ? 42 : pill('Settings'),
    ];
    final right = _screen.width - 56;
    final left = right - widths.fold<double>(0, (a, w) => a + w) - 10 * (widths.length - 1);
    final bottom = HomeLayout.pillsBottom;
    return Rect.fromLTRB(left, bottom - 42, right, bottom);
  }

  /// The date line at [top] percent, at its widest.
  Rect lineBox(int top) {
    final y = (_screen.height * 2 * (top / 100 - lineAbove)).round() / 2;
    return Rect.fromLTWH((_screen.width - lineWidth) / 2, y, lineWidth, lineHeight);
  }

  /// The digits at [size] and [top] percent, at their widest.
  Rect digitsBox(int size, int top) {
    final w = _digitsPerSize * size;
    return Rect.fromLTRB(
      (_screen.width - w) / 2,
      _screen.height * top / 100,
      (_screen.width + w) / 2,
      _screen.height * (top + size) / 100,
    );
  }

  bool lineClear(int top) => !lineBox(top).overlaps(keepOut);
  bool digitsClear(int size, int top) => !digitsBox(size, top).overlaps(keepOut);

  /// Whether the big clock at [size] and [top] stays clear of the top bar.
  bool clear(int size, int top) => lineClear(top) && digitsClear(size, top);

  /// The highest place (the smallest top) clear at [size]; the launcher's lowest place always is.
  int clearTop(int size) {
    for (var t = ClockKeys.topMin; t < ClockKeys.topMax; t++) {
      if (clear(size, t)) return t;
    }
    return ClockKeys.topMax;
  }

  /// The biggest size clear at [top], or null when nothing is: the line itself reaches the bar there.
  int? largestSize(int top) {
    for (var s = ClockKeys.sizeMax; s >= ClockKeys.sizeMin; s--) {
      if (clear(s, top)) return s;
    }
    return null;
  }

  // ---- measuring ----------------------------------------------------------------------------------------------------

  static const _pillStyle = TextStyle(
    fontFamily: 'Outfit',
    fontSize: 15,
    fontVariations: [FontVariation('wght', 500)],
    letterSpacing: 0.15,
  );
  static const _lineStyle = TextStyle(fontFamily: 'Inter', fontSize: 17);

  static final _measured = <String, double>{};

  static double _width(String s, TextStyle style) => _measured.putIfAbsent('${style.hashCode}:$s', () {
    final p = TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final w = p.width;
    p.dispose();
    return w;
  });

  static double _widest(Iterable<String> all, TextStyle style) => all.map((s) => _width(s, style)).reduce(math.max);

  static const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  /// The line at its widest, in Inter or in fonts.line (a theme's own font, which can't be measured here, as the
  /// widest of the free ones).
  static double _lineWidth(bool weather, PlaceFont? line) {
    if (line != null && line.font == TvFont.theme) {
      return [for (final f in TvFont.freeFor(FontPlace.line)) _lineWidth(weather, PlaceFont(f))].reduce(math.max);
    }
    final style = line == null
        ? ClockRoom._lineStyle
        : TextStyle(
            fontFamily: line.family,
            fontFamilyFallback: const ['RobotoFlex'],
            fontSize: 17,
            fontVariations: line.variationsIn(FontPlace.line),
          );
    final space = _width(' ', style);
    var w =
        _widest(_weekdays, style) +
        space +
        _widest([for (var d = 1; d <= 31; d++) '$d'], style) +
        space +
        _widest(_months, style);
    if (weather) {
      w += 12 + 19 + 6 + _widest([for (var c = -60; c <= 60; c++) '$c°'], style) + space + _widest(weatherWords, style);
    }
    return w;
  }

  /// The widest "h:mm" of [font] at a text size of 1: four widest digits and the colon.
  static double _digitsUnit(PlaceFont font) {
    if (font.font == TvFont.theme) {
      // A font of the theme's own can't be measured here: the widest of the ones that can.
      return [for (final f in TvFont.freeFor(FontPlace.clock)) _digitsUnit(PlaceFont(f)) / f.digitShare]
              .reduce(math.max) *
          font.digitShare;
    }
    final style = TextStyle(
      fontFamily: font.family,
      fontFamilyFallback: const ['RobotoFlex'],
      fontSize: 100,
      fontVariations: font.variationsIn(FontPlace.clock),
    );
    return (4 * _widest([for (var d = 0; d <= 9; d++) '$d'], style) + _width(':', style)) / 100;
  }
}
