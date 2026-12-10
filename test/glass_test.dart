// The glass dock (lib/core/glass.dart), Roboto Flex Tall for the clock, and the Glass theme: where the launcher puts
// the panel, the pictures it needs, the clock's limits without a top bar, and what Put on TV sends.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/glass.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/clock_look.dart';
import 'package:tvsetup/editor/clock_room.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/font_look.dart';
import 'package:tvsetup/editor/home_layout.dart';
import 'package:tvsetup/editor/home_look.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import '../tool/glass_theme.dart';
import 'support/fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SetupEnvironment env;
  setUpAll(() async {
    await loadFonts();
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-glass'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  ThemePack glassTheme() => env.themes.firstWhere((t) => t.manifest.id == 'glass');
  Map<String, dynamic> sent(EditorController e) =>
      jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;

  group('where the launcher puts the glass dock', () {
    test('56 dp icons, six apps, centred, nothing under the dock: as TV Studio measured on the emulator', () {
      final g = GlassLook.fromConfig(glassTheme().config);
      // The icons' bottom at 970 px (TV Studio's measured iconBottom), the panel 1206 x 172 (its glass-rim.png).
      expect(g.iconTopPx + g.iconPx, 970);
      expect(g.panelPx, (left: 357, top: 828, width: 1206, height: 172));
      expect(g.radiusPx, closeTo(112 * 0.23 + 42, 0.001));
      expect(g.tiles, 8, reason: 'six apps, Settings and More apps');
    });

    test('the mini TV\'s icons are the launcher\'s, in dp', () {
      final look = HomeLook.fromConfig(glassTheme().config);
      final layout = HomeLayout.of(look, appCount: 10);
      expect(layout.cards, hasLength(8));
      expect(layout.cards.first, const Rect.fromLTWH(196.5, 429, 56, 56));
      expect(layout.cards[1].left - layout.cards[0].left, 73, reason: 'pitch round(112 x 1.3) = 146 px');
      expect(layout.band, isNull);
    });

    test('a key out of range keeps the launcher\'s default, as Config.integer does', () {
      final g = GlassLook.fromConfig(const {'icon_dock_size': 140, 'glass_intensity': -3, 'dock_align': 'middle'});
      expect(g.iconSize, 62);
      expect(g.intensity, 0);
      expect(g.centered, isFalse);
      expect(g.panel, isFalse, reason: 'no icon dock');
    });
  });

  group('the glass pictures', () {
    test('the Glass theme\'s are what this app makes from its wallpaper', () {
      final made = makeGlassTheme(Directory('assets/themes/glass'));
      final t = glassTheme();
      for (final (name, mine) in [(GlassLook.stripFile, made.strip), (GlassLook.rimFile, made.rim)]) {
        final a = img.decodeImage(t.files[name]!)!, b = img.decodeImage(mine)!;
        expect((a.width, a.height), (b.width, b.height), reason: name);
        // The same code; only a JPEG decoder or a last bit of rounding may differ between machines.
        var diff = 0.0, n = 0;
        for (var y = 0; y < a.height; y += 3) {
          for (var x = 0; x < a.width; x += 3) {
            final p = a.getPixel(x, y), q = b.getPixel(x, y);
            diff += (p.r - q.r).abs() + (p.g - q.g).abs() + (p.b - q.b).abs() + (p.a - q.a).abs();
            n++;
          }
        }
        expect(diff / n / 4, lessThan(1.0), reason: name);
      }
    });

    test('the strip is the screen\'s bottom 34 %, at half size when it is all blur', () {
      final wall = glassTheme().files['wallpaper.jpg']!;
      final blurred = GlassPictures.make(
        GlassSource(wallpaper: wall, background: 0x07080D, dim: 0),
        GlassLook.fromConfig(const {'icon_dock': true, 'glass_intensity': 100}),
      );
      expect(ThemePack.pictureSize(blurred.strip), (960, 184));
      final clear = GlassPictures.make(
        GlassSource(wallpaper: wall, background: 0x07080D, dim: 0),
        GlassLook.fromConfig(const {'icon_dock': true, 'glass_intensity': 100, 'dock_clear': 50}),
      );
      expect(ThemePack.pictureSize(clear.strip), (1920, 367), reason: 'a sharp picture mixed in: full size');
    });
  });

  group('the big clock\'s limits', () {
    test('with no buttons at the top there is no top bar to keep clear of', () {
      final config = glassTheme().config;
      final room = ClockRoom.of(config);
      expect(room.hasBar, isFalse);
      expect(room.heroOut, isNull, reason: 'no app name and no tagline above the dock');
      expect(room.clear(32, 20), isTrue, reason: 'the Glass theme\'s own clock');
      expect(room.largestSize(20), greaterThanOrEqualTo(32));
    });

    test('the buttons and the app\'s name each limit the clock only while they are shown', () {
      final config = glassTheme().config;
      int? largest(Map<String, Object?> more) =>
          ClockRoom.of({...config, ...more}, appNames: const ['YouTube', 'Prime Video']).largestSize(20);
      expect(largest(const {}), ClockKeys.sizeMax, reason: 'neither: as big as the slider goes');
      final bar = ClockRoom.of({...config, 'top_buttons': true});
      expect(bar.hasBar, isTrue);
      expect(largest(const {'top_buttons': true}), lessThan(ClockKeys.sizeMax));
      expect(largest(const {'dock_title': true}), lessThan(largest(const {'top_buttons': true})!));
    });

    test('with the app\'s name above the dock, that limit is back', () {
      final room = ClockRoom.of({...glassTheme().config, 'dock_title': true}, appNames: const ['YouTube']);
      expect(room.heroOut, isNotNull);
    });
  });

  group('Roboto Flex Tall', () {
    test('goes as the variable font with its axes, and reads back the same', () {
      const f = PlaceFont(TvFont.robotoFlex, axes: {'opsz': 144, 'wdth': 63, 'wght': 510});
      final enc = FontKeys.encode(f, FontPlace.clock, big: true)!;
      expect(enc, {
        'file': 'fonts/roboto_flex.ttf',
        'axes': {'opsz': 144, 'wdth': 63, 'wght': 510},
      });
      final back = FontKeys.pickOf({'clock': enc}, FontPlace.clock)!;
      expect(back.flexAxes, isTrue);
      expect(back.axes, f.axes);
      expect(back.family, RobotoFlexAxes.family);
      expect(back.digitShare, RobotoFlexAxes.digitShare);
      expect(
        FontKeys.appFilesFor({
          'fonts': {'clock': enc},
        }),
        {'fonts/roboto_flex.ttf'},
      );
      expect(FontKeys.encode(const PlaceFont(TvFont.robotoFlex), FontPlace.line, big: true), {
        'bundled': 'roboto_flex',
      });
    });

    test('the file it sends is Roboto Flex with every axis', () {
      final bytes = File('assets/fonts/RobotoFlexVariable.ttf').readAsBytesSync();
      expect(ascii.decode(bytes.sublist(12, 4096), allowInvalid: true), contains('fvar'));
      expect(TvFont.files[RobotoFlexAxes.file], 'assets/fonts/RobotoFlexVariable.ttf');
    });
  });

  group('the editor', () {
    test('the Glass theme goes whole: its pictures, its font, and the keys that name them', () async {
      final c = SetupController(env)..selectedTheme = glassTheme();
      final e = EditorController(c);
      await e.loadFonts();
      final t = e.draft();
      expect(t.check(), isEmpty);
      expect(t.files.keys, containsAll([GlassLook.stripFile, GlassLook.rimFile, 'fonts/roboto_flex.ttf']));
      expect(sent(e)['glass_strip'], GlassLook.stripFile);
      expect(e.glassPictures, isNotNull, reason: 'the theme\'s own pictures stand at once');
      e.dispose();
    });

    test('the glass dock on Dusk Peaks: pictures made for it, and off again brings the buttons back', () async {
      final e = EditorController(SetupController(env));
      expect(e.canSet(adjustments.firstWhere((a) => a.key == 'top_buttons')), isFalse);
      e.setGlassDock(true);
      expect(e.glassLook.intensity, 100);
      expect(e.glassLook.plainFocus, isTrue);
      e.set(adjustments.firstWhere((a) => a.key == 'top_buttons'), false);
      e.setGlassClearness(130);
      expect((e.glassLook.transparency, e.glassLook.clear), (100, 30));
      await e.glassReady();
      expect(e.glassPictures, isNotNull);
      final t = e.draft();
      expect(t.check(), isEmpty);
      expect(ThemePack.pictureSize(t.files[GlassLook.stripFile]!), (1920, 367));
      expect(sent(e)['glass_rim'], GlassLook.rimFile);
      expect(sent(e)['top_buttons'], isFalse);

      e.setGlassDock(false);
      expect(sent(e)['icon_dock'], isNot(isTrue));
      expect(sent(e).containsKey('top_buttons'), isFalse, reason: 'back to the theme\'s own: shown');
      expect(sent(e).containsKey('glass_strip'), isFalse);
      expect(e.draft().files.containsKey(GlassLook.stripFile), isFalse);
      e.dispose();
    });
  });
}
