// The Clock and Screensaver pages' keys as the launcher reads them (Config.java, launcher 2.9): defaults, ranges, the
// clock font's encoding for each clock, what the editor writes and sends (the font files from the app, the screensaver
// photo at 1920 x 1080 with no EXIF), and the theme check allowing all of it.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/clock_look.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/font_look.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/photos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SetupEnvironment env;
  setUpAll(() async {
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-clock'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  group('the clock\'s keys', () {
    test('the launcher\'s defaults, and a number out of range or of the wrong type is ignored', () {
      final d = ClockLook.fromConfig(const {});
      expect([d.big, d.size, d.top, d.opacity, d.clockOnly, d.chosenFont], [false, 34, 16, 80, false, null]);
      final c = ClockLook.fromConfig(const {
        'big_clock': true,
        'big_clock_size': 50,
        'big_clock_top': 5,
        'big_clock_opacity': 30,
        'clock_only': true,
      });
      expect([c.big, c.size, c.top, c.opacity, c.clockOnly], [true, 50, 5, 30, true]);
      final bad = ClockLook.fromConfig(const {
        'big_clock': 'yes',
        'big_clock_size': 51,
        'big_clock_top': 4,
        'big_clock_opacity': '90',
      });
      expect([bad.big, bad.size, bad.top, bad.opacity], [false, 34, 16, 80]);
    });

    test('unset, the small clock is Outfit and the big clock the clock digits; the screensaver\'s clock is Outfit', () {
      expect(ClockLook.fromConfig(const {}).font.font, TvFont.outfit);
      expect(ClockLook.fromConfig(const {'big_clock': true}).font.font, TvFont.clockDigits);
      expect(ClockLook.fromConfig(const {'big_clock': true}).saverFont.font, TvFont.outfit);
    });

    test('each font is written as the launcher reads it, and nothing where it is that clock\'s default', () {
      for (final big in [false, true]) {
        for (final f in TvFont.freeFor(FontPlace.clock).map(PlaceFont.new)) {
          final encoded = ClockKeys.encode(f, big: big);
          if (f == ClockKeys.fallback(big: big)) {
            expect(encoded, isNull, reason: '$f on the ${big ? 'big' : 'small'} clock');
            continue;
          }
          expect(ClockKeys.fontOf({'clock': encoded}), f, reason: '$f on the ${big ? 'big' : 'small'} clock');
        }
      }
      expect(ClockKeys.encode(const PlaceFont(TvFont.inter), big: true), {'bundled': 'inter'});
      expect(ClockKeys.encode(const PlaceFont(TvFont.robotoFlex), big: false), {'bundled': 'roboto_flex'});
      expect(ClockKeys.encode(const PlaceFont(TvFont.clockDigits), big: false), {'file': 'fonts/clock_digits.ttf'});
      expect(ClockKeys.encode(PlaceFont.outfit, big: true), {
        'file': 'fonts/outfit.ttf',
        'axes': {'wght': 300},
      });
      expect(
        ClockKeys.fontOf({
          'clock': {'file': 'fonts/mine.otf'},
        }),
        const PlaceFont(TvFont.theme, file: 'fonts/mine.otf'),
      );
      expect(ClockKeys.fontOf({'clock': 'inter'}), isNull);
    });

    test('the fonts files this app carries are the ones a config names', () {
      expect(
        FontKeys.appFilesFor({
          'fonts': {
            'clock': {'file': 'fonts/clock_digits.ttf'},
            'greeting': {'file': 'fonts/mine.ttf'},
          },
        }),
        {'fonts/clock_digits.ttf'},
      );
      expect(FontKeys.appFilesFor(const {}), isEmpty);
    });
  });

  group('the screensaver\'s keys', () {
    test('the launcher\'s defaults and ranges', () {
      final d = SaverLook.fromConfig(const {});
      expect([d.on, d.mode, d.dim, d.wake, d.idleKey, d.presses], [false, 'wallpaper', 0, false, false, 3]);
      final s = SaverLook.fromConfig(const {
        'idle_fade_minutes': 1440,
        'screensaver': ' Clock_Weather ',
        'screensaver_dim': 80,
        'wake_animation': true,
        'idle_key': true,
        'idle_key_scancodes': [580, 'x'],
        'idle_key_presses': 5,
      });
      expect(
        [s.minutes, s.mode, s.shows, s.dim, s.wake, s.idleKey, s.scancodes, s.presses],
        [
          1440,
          'clock_weather',
          SaverShows.clock,
          80,
          true,
          true,
          [580],
          5,
        ],
      );
      final bad = SaverLook.fromConfig(const {
        'idle_fade_minutes': 1441,
        'screensaver': 'aquarium',
        'screensaver_dim': 81,
        'idle_key_presses': 1,
      });
      expect([bad.minutes, bad.mode, bad.dim, bad.presses], [0, 'wallpaper', 0, 3]);
      expect(SaverLook.fromConfig(const {'screensaver': 'slideshow'}).shows, SaverShows.photo);
    });
  });

  group('the editor', () {
    EditorController editor() => EditorController(SetupController(env)..openDemo());
    Map<String, dynamic> config(EditorController e) =>
        jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;

    test('every key the pages write is one the theme check knows', () async {
      // The screensaver's clock before the big one: after it, the page no longer offers it (two clocks at once).
      final e = editor()
        ..setSaverOn(true)
        ..setSaverShows(SaverShows.clock)
        ..setBigClock(true)
        ..setClockSize(20)
        ..setClockTop(28)
        ..setClockOpacity(60)
        ..setClockFont(TvFont.inter)
        ..setSaverMinutes(12)
        ..setSaverDim(30)
        ..setWakeAnimation(true)
        ..setIdlePresses(4);
      final sent = config(e);
      expect(sent, containsPair('big_clock', true));
      // The editor keeps the clock inside the room the demo's top bar and app names leave: what it holds is sent.
      expect(sent, containsPair('big_clock_size', e.clockLook.size));
      expect(sent, containsPair('big_clock_top', e.clockLook.top));
      expect(e.clockNotClear, isFalse);
      expect(sent, containsPair('big_clock_opacity', 60));
      expect(sent['fonts'], {
        'clock': {'bundled': 'inter'},
      });
      expect(sent, containsPair('idle_fade_minutes', 12));
      expect(sent, containsPair('screensaver', 'clock'));
      expect(sent, containsPair('screensaver_dim', 30));
      expect(sent, containsPair('wake_animation', true));
      expect(sent, containsPair('idle_key_presses', 4));
      expect(sent.keys.where((k) => !ThemePack.knownKeys.contains(k)), isEmpty);
      for (final k in ['clock_only', 'idle_key', 'idle_key_scancodes', 'screensaver_fade_ms', 'wake_animation_speed']) {
        expect(ThemePack.knownKeys, contains(k));
      }
      expect(e.draft().check(), isEmpty);
      expect(e.clockLook.big, isTrue);
      expect(e.config['big_clock_size'], e.clockLook.size, reason: 'the mini TV reads it');
    });

    test('changing the clock\'s style keeps the font it shows in', () {
      final e = editor()..setClockFont(TvFont.robotoFlex);
      e.setBigClock(true);
      expect(e.clockLook.font.font, TvFont.robotoFlex);
      // The clock digits on the small clock need the file; on the big clock they're its own, so nothing is written.
      e.setClockFont(TvFont.clockDigits);
      expect(config(e).containsKey('fonts'), isFalse);
      e.setBigClock(false);
      expect(e.clockLook.font.font, TvFont.clockDigits);
      expect(config(e)['fonts'], {
        'clock': {'file': 'fonts/clock_digits.ttf'},
      });
      e.setClockFont(TvFont.outfit);
      expect(config(e).containsKey('fonts'), isFalse, reason: 'Outfit is the small clock\'s own');
      e.setBigClock(true);
      expect(e.clockLook.font.font, TvFont.outfit);
    });

    test('a font file the clock needs is sent from the app, and the theme check wants it there', () async {
      final e = editor()..setClockFont(TvFont.clockDigits);
      final before = e.draft();
      if (!before.files.containsKey('fonts/clock_digits.ttf')) {
        expect(before.check(), contains(contains('fonts/clock_digits.ttf')));
      }
      await e.loadFonts();
      final f = e.draft().files['fonts/clock_digits.ttf']!;
      expect(md5.convert(f), md5.convert(File('assets/fonts/ClockDigits.ttf').readAsBytesSync()));
      expect(e.draft().check(), isEmpty);
      e.setClockFont(TvFont.inter);
      expect(e.draft().files.keys.where((k) => k.startsWith('fonts/')), isEmpty);
    });

    test('the greeting and date switch is clock_only, the other way round', () {
      final e = editor()..setGreetingAndDate(false);
      expect(config(e)['clock_only'], isTrue);
      e.setGreetingAndDate(true);
      expect(config(e).containsKey('clock_only'), isFalse);
    });

    test('the screensaver switch starts it after 5 minutes, and off is 0', () {
      final e = editor()..setSaverOn(true);
      expect(config(e)['idle_fade_minutes'], SaverKeys.minutesWhenOn);
      expect(e.saverLook.on, isTrue);
      e.setSaverOn(false);
      expect(config(e).containsKey('idle_fade_minutes'), isFalse);
    });

    test('without a TV there is no remote button to offer, and 24-hour time is only shown here', () {
      final e = editor();
      expect(e.idleButton, isNull);
      e.setIdleKey(true);
      expect(config(e).containsKey('idle_key'), isFalse);
      e.setUse24h(true);
      expect(e.use24h, isTrue);
      expect(e.timeUnsent, isFalse);
      expect(e.unsent, isFalse);
    });

    test('my own photo: screensaver/photo.jpg at 1920 x 1080 with no EXIF, and the wallpaper stays', () async {
      final e = editor()..setSaverOn(true);
      final wallpaper = e.theme.files['wallpaper.jpg']!;
      e.setSaverShows(SaverShows.photo);
      expect(e.saverLook.shows, SaverShows.wallpaper, reason: 'no photo yet: the page opens the picker instead');
      await e.usePhoto(testPhoto(), slot: PhotoSlot.screensaver);
      final p = e.photoIn(PhotoSlot.screensaver)!;
      expect(e.photo, isNull, reason: 'the wallpaper has no photo of its own');
      expect(e.saverLook.shows, SaverShows.photo);
      while (!p.ready) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final draft = e.draft();
      final sent = draft.files[SaverKeys.photoFile]!;
      final decoded = img.decodeJpg(sent)!;
      expect([decoded.width, decoded.height], [1920, 1080]);
      expect(_segments(sent), isNot(contains(0xE1)), reason: 'no EXIF');
      expect(md5.convert(draft.files['wallpaper.jpg']!), md5.convert(wallpaper));
      expect(config(e)['screensaver'], 'slideshow');
      expect(draft.check(), isEmpty);
      expect(e.miniTvSaverPhoto, isNotNull);

      // Showing something else stops sending the photo; showing it again sends it again.
      e.setSaverShows(SaverShows.wallpaper);
      expect(e.draft().files.containsKey(SaverKeys.photoFile), isFalse);
      expect(e.miniTvSaverPhoto, isNull);
      e.setSaverShows(SaverShows.photo);
      expect(e.draft().files.containsKey(SaverKeys.photoFile), isTrue);

      e.reset();
      expect(e.photoIn(PhotoSlot.screensaver), isNull);
      expect(e.draft().files.containsKey(SaverKeys.photoFile), isFalse);
      expect(e.unsent, isFalse);
    });

    test('the theme check allows only the fonts and screensaver files the launcher reads', () {
      expect(ThemePack.allowedPath.hasMatch('fonts/clock_digits.ttf'), isTrue);
      expect(ThemePack.allowedPath.hasMatch('fonts/outfit.ttf'), isTrue);
      expect(ThemePack.allowedPath.hasMatch('screensaver/photo.jpg'), isTrue);
      expect(ThemePack.allowedPath.hasMatch('fonts/../config.json'), isFalse);
    });
  });
}

/// The JPEG's marker segments before the picture data, as their second byte (0xE0 APP0, 0xE1 APP1, ...).
List<int> _segments(Uint8List j) {
  final out = <int>[];
  var i = 2;
  while (i + 4 < j.length && j[i] == 0xFF) {
    final m = j[i + 1];
    if (m == 0xDA) break;
    out.add(m);
    i += 2 + (j[i + 2] << 8 | j[i + 3]);
  }
  return out;
}
