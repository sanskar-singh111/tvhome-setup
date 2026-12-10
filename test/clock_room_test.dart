// The big clock's room (clock_room.dart): the launcher's top bar as wide as it can get, the date line and the digits
// at their widest, checked against every date of a year and every time of day as the mini TV draws them, and the
// editor keeping the clock clear of the bar.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/clock_look.dart';
import 'package:tvsetup/editor/clock_room.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/font_look.dart';
import 'package:tvsetup/editor/home_layout.dart';
import 'package:tvsetup/editor/home_look.dart';
import 'package:tvsetup/editor/mini_tv.dart' show clockStyle, clockText;
import 'package:tvsetup/editor/weather_look.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/fonts.dart';

double width(String s, TextStyle style) {
  final p = TextPainter(
    text: TextSpan(text: s, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  return p.width;
}

const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const months = [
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SetupEnvironment env;
  setUpAll(() async {
    await loadFonts();
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-room'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  test('the top bar: its bottom 6 dp above the header\'s, its right on the padding, Wi-Fi as wide as it can be', () {
    final room = ClockRoom.of(const {'big_clock': true});
    expect(room.keepOut.right, 960);
    expect(room.keepOut.top, 0);
    expect(room.keepOut.bottom, HomeLayout.pillsBottom + ClockRoom.gap);
    // Inputs, Wi-Fi at 180 dp, Settings, 10 dp apart, from 904 dp leftwards.
    // styles.xml TopButton: Outfit Medium 15 sp, letter spacing 0.01 em.
    const pillStyle = TextStyle(
      fontFamily: 'Outfit',
      fontSize: 15,
      fontVariations: [FontVariation('wght', 500)],
      letterSpacing: 0.15,
    );
    final inputs = 67 + width('Inputs', pillStyle), settings = 67 + width('Settings', pillStyle);
    expect(room.keepOut.left, closeTo(904 - inputs - 180 - settings - 20 - ClockRoom.gap, 0.01));
    // Icon-only buttons: three circles.
    expect(ClockRoom.of(const {'icon_only_buttons': true}).keepOut.left, 904 - 3 * 42 - 20 - ClockRoom.gap);
    // No pills but Settings.
    expect(
      ClockRoom.of(const {'show_network_pill': false, 'show_inputs_pill': false, 'icon_only_buttons': true})
          .keepOut
          .left,
      904 - 42 - ClockRoom.gap,
    );
  });

  test('the date line is never wider than the room keeps for it, on any day, with or without the weather', () {
    const style = TextStyle(fontFamily: 'Inter', fontSize: 17);
    final plain = ClockRoom.of(const {}).lineWidth, withWeather = ClockRoom.of(const {'weather_city': 'X'}).lineWidth;
    var widest = 0.0;
    for (var d = DateTime(2026); d.year == 2026; d = d.add(const Duration(days: 1))) {
      final date = '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}';
      final w = width(date, style);
      widest = w > widest ? w : widest;
      expect(w, lessThanOrEqualTo(plain), reason: date);
    }
    for (final word in weatherWords) {
      for (final c in [-60, -9, 0, 9, 45]) {
        final w = widest + 12 + 19 + 6 + width(bigClockWeatherLine(c, word), style);
        expect(w, lessThanOrEqualTo(withWeather), reason: '$c $word');
      }
    }
    expect(withWeather - plain, lessThan(300));
  });

  test('the digits are never wider than the room keeps for them, at any time, in every font', () {
    for (final font in [...TvFont.freeFor(FontPlace.clock).map(PlaceFont.new), const PlaceFont(TvFont.theme)]) {
      final room = ClockRoom.of({
        'big_clock': true,
        if (font.font != TvFont.clockDigits)
          'fonts': {
            'clock': ClockKeys.encode(font, big: true) ?? {'file': 'fonts/own.ttf'},
          },
      });
      const size = 50;
      final textSize = 540 * size / 100 / font.digitShare;
      final box = room.digitsBox(size, 20);
      for (final h24 in [false, true]) {
        for (var m = 0; m < 24 * 60; m++) {
          final t = clockText(DateTime(2026, 1, 1, m ~/ 60, m % 60), h24);
          expect(width(t, clockStyle(font, textSize, const Color(0xFFFFFFFF))), lessThanOrEqualTo(box.width + 0.01));
        }
      }
      expect(box.height, 540 * size / 100);
    }
  });

  test('the line starts 6.3 % above the digits, as BigClock puts it', () {
    final room = ClockRoom.of(const {'big_clock': true});
    expect(room.lineBox(16).top, closeTo(540 * (0.16 - 0.063), 0.5));
    expect(room.digitsBox(34, 16).top, 540 * 0.16);
  });

  test('with Inputs, Wi-Fi and Settings the date line decides: the clock starts at 27 % at the highest', () {
    final room = ClockRoom.of(const {'big_clock': true});
    expect(room.lineClear(26), isFalse);
    expect(room.lineClear(27), isTrue);
    for (final size in [15, 34, 50]) {
      expect(room.clearTop(size), 27);
    }
    expect(room.largestSize(16), isNull, reason: 'no size helps while the line is level with the bar');
    expect(room.largestSize(27), 50);
  });

  test('with icon-only buttons the line clears the bar, and only the size is limited up there', () {
    final room = ClockRoom.of(const {'big_clock': true, 'icon_only_buttons': true});
    expect(room.lineClear(5), isTrue);
    final largest = room.largestSize(16)!;
    expect(largest, inInclusiveRange(35, 49));
    expect(room.clear(largest, 16), isTrue);
    expect(room.clear(largest + 1, 16), isFalse);
    expect(room.clearTop(50), greaterThan(16));
    expect(room.clearTop(15), ClockKeys.topMin);
  });

  test('the weather makes the line longer, which can bring it to the bar', () {
    const narrow = {'big_clock': true, 'icon_only_buttons': true, 'wifi_label_width': 200};
    expect(ClockRoom.of(narrow).lineClear(16), isTrue);
    expect(ClockRoom.of({...narrow, 'weather_city': 'Pune, Maharashtra, India'}).lineClear(16), isFalse);
  });

  group('the line above the dock', () {
    const outfitLight = TextStyle(
      fontFamily: 'Outfit',
      fontSize: 48,
      fontVariations: [FontVariation('wght', 300)],
      letterSpacing: -0.02 * 48,
    );

    test('the widest dock app\'s name in 48 sp Outfit Light, 68 dp in, 40 dp over the dock\'s tiles', () {
      const names = ['YouTube', 'Netflix', 'JioHotstar', 'Prime Video', 'NetMirror', 'Google Play Store'];
      final look = HomeLook.fromConfig(const {'dock_title': true});
      final hero = ClockRoom.heroLine(look, const {}, names)!;
      final layout = HomeLayout.of(look, appCount: names.length);
      expect(hero.left, 68);
      expect(hero.height, closeTo(48 * 1.26, 0.01));
      expect(hero.bottom, closeTo(layout.cards.first.top - 40, 0.01));
      // Only the five in the dock count: Google Play Store sits in the row under it, where no name shows.
      final widest = names.take(5).map((n) => width(n, outfitLight)).reduce((a, b) => a > b ? a : b);
      expect(hero.width, closeTo(widest, 0.01));
      expect(ClockRoom.of(const {'dock_title': true}, appNames: names).heroOut, hero.inflate(ClockRoom.gap));
    });

    test('none without the name or a dock row; taglines in 30 sp, centred when asked', () {
      expect(ClockRoom.heroLine(HomeLook.fromConfig(const {'dock_title': false}), const {}, const ['YouTube']), isNull);
      expect(ClockRoom.heroLine(HomeLook.fromConfig(const {'dock_row': false}), const {}, const ['YouTube']), isNull);
      const config = {
        'dock_title': false,
        'tagline_align': 'center',
        'dock_taglines': {
          'com.google.android.youtube.tv': ['Something to watch tonight'],
        },
      };
      final hero = ClockRoom.heroLine(HomeLook.fromConfig(config), config, const ['YouTube'])!;
      expect(hero.height, closeTo(30 * 1.26, 0.01));
      expect(hero.center.dx, closeTo(480, 0.01));
    });

    test('the clock goes above a long name, and stays level with a short one only while narrow enough', () {
      final long = ClockRoom.of(const {'big_clock': true}, appNames: const ['JioHotstar']);
      final short = ClockRoom.of(const {'big_clock': true}, appNames: const ['Plex']);
      final none = ClockRoom.of(const {'big_clock': true, 'dock_title': false}, appNames: const ['JioHotstar']);
      expect(none.heroOut, isNull);
      expect(none.clear(34, 40), isTrue, reason: 'without the name nothing is in the way below');
      expect(long.clear(34, 40), isFalse);
      expect(long.reachesHero(34, 40), isTrue);
      expect(long.digitsBox(23, 27).bottom, lessThanOrEqualTo(long.heroOut!.top));
      expect(short.clear(15, 40), isTrue, reason: 'small digits in the middle pass to the right of "Plex"');
      for (final room in [long, short]) {
        for (var size = ClockKeys.sizeMin; size <= ClockKeys.sizeMax; size++) {
          for (var top = ClockKeys.topMin; top <= ClockKeys.topMax; top++) {
            if (!room.clear(size, top)) continue;
            expect(room.digitsBox(size, top).overlaps(room.heroOut!), isFalse);
            expect(room.lineBox(top).overlaps(room.keepOut), isFalse);
          }
        }
      }
    });
  });

  group('the editor', () {
    EditorController editor() => EditorController(SetupController(env)..openDemo());

    EditorController themed(Map<String, Object?> extra) => EditorController(
      SetupController(
        SetupEnvironment(
          supportFolder: env.supportFolder,
          secrets: env.secrets,
          launcher: env.launcher,
          launcherApk: env.launcherApk,
          themes: [
            for (final t in env.themes)
              ThemePack(t.manifest, {
                ...t.files,
                'config.json': Uint8List.fromList(utf8.encode(jsonEncode({...t.config, ...extra}))),
              }),
          ],
        ),
      )..openDemo(),
    );

    test('choosing the big clock puts it where it clears the bar and the dock\'s names; the sliders stop there', () {
      final e = editor()..setBigClock(true);
      expect(e.clockNotClear, isFalse);
      expect(e.clockLook.top, 27);
      expect(e.clockTopLimit, 27);
      expect(e.clockRoom.heroOut, isNotNull);
      e.setClockTop(10);
      expect(e.clockLook.top, 27);
      e.setClockSize(50);
      expect(e.clockLook.size, e.clockSizeLimit);
      expect(e.clockNotClear, isFalse);
      e.setClockTop(40);
      expect(e.clockLook.top, e.clockBottomLimit);
      expect(e.clockNotClear, isFalse);
    });

    test('without the name above the dock only the bar limits it', () {
      final e = themed({'dock_title': false})..setBigClock(true);
      expect(e.clockRoom.heroOut, isNull);
      expect(e.clockLook.top, 27);
      e.setClockTop(35);
      expect(e.clockLook.top, 35);
      e.setClockSize(50);
      expect(e.clockLook.size, 50);
      expect(e.clockNotClear, isFalse);
    });

    test('a theme\'s own place that reaches the bar is shown, and moved on request', () {
      final e = themed({'dock_title': false})..setBigClock(true);
      // As a theme could have it: the launcher's own 16 %.
      e.setClockTop(16);
      expect(e.clockLook.top, 27, reason: 'the slider can\'t put it there');
      final t = themed({'big_clock': true, 'big_clock_top': 16, 'dock_title': false});
      expect(t.clockNotClear, isTrue);
      expect(t.miniTvClockLimit, isFalse, reason: 'only on the Clock page');
      t.showPage(EditorPage.clock);
      expect(t.miniTvClockLimit, isTrue);
      t.moveClockClear();
      expect(t.clockLook.top, 27);
      expect(t.clockNotClear, isFalse);
    });

    test('a theme\'s big clock over the dock\'s names is made small enough to fit above them', () {
      final t = themed({'big_clock': true, 'big_clock_size': 50, 'big_clock_top': 35});
      expect(t.clockNotClear, isTrue);
      expect(t.clockRoom.reachesHero(50, 35), isTrue);
      final to = t.clockClearPlace;
      expect(to.size, lessThan(50));
      t.moveClockClear();
      expect((t.clockLook.size, t.clockLook.top), (to.size, to.top));
      expect(t.clockNotClear, isFalse);
    });
  });
}
