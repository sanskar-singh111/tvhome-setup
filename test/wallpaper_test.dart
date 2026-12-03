// The Wallpaper page's photo: cropped to 16:9 inside the photo, turned the right way up, made into a 1920 x 1080 JPEG
// with nothing of the original's EXIF or location, within the launcher's limits; wallpaper_dim as the launcher reads
// it; the warning when the photo is bright behind the clock; and what Put on TV sends.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/home_look.dart';
import 'package:tvsetup/editor/wallpaper_photo.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/photos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SetupEnvironment env;
  setUpAll(() async {
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-wallpaper'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  group('the crop', () {
    const landscape = ui.Size(4000, 3000), portrait = ui.Size(3000, 4000), wide = ui.Size(4000, 1000);

    test('starts as the largest 16:9 part, in the middle', () {
      expect(const PhotoCrop().rectIn(landscape), const ui.Rect.fromLTWH(0, 375, 4000, 2250));
      expect(const PhotoCrop().rectIn(portrait), const ui.Rect.fromLTWH(0, 1156.25, 3000, 1687.5));
      final r = const PhotoCrop().rectIn(wide);
      expect(r.height, 1000);
      expect(r.width, closeTo(1777.8, 0.1));
      expect(r.center, const ui.Offset(2000, 500));
    });

    test('is always 16:9 and never leaves the photo', () {
      for (final c in const [
        PhotoCrop(cx: 0, cy: 0),
        PhotoCrop(cx: 1, cy: 1, zoom: 2),
        PhotoCrop(cx: -3, cy: 5, zoom: 9),
        PhotoCrop(zoom: 0.2),
      ]) {
        for (final s in [landscape, portrait, wide]) {
          final r = c.rectIn(s);
          expect(r.width / r.height, closeTo(16 / 9, 1e-9));
          expect(
            r.left >= -1e-9 && r.top >= -1e-9 && r.right <= s.width + 1e-9 && r.bottom <= s.height + 1e-9,
            isTrue,
            reason: '$c in $s gave $r',
          );
        }
      }
    });

    test('moves by the photo\'s pixels and stops at its edges', () {
      final c = const PhotoCrop().movedBy(const ui.Offset(0, 100), landscape);
      expect(c.rectIn(landscape).top, 475);
      final far = c.movedBy(const ui.Offset(0, 5000), landscape);
      expect(far.rectIn(landscape).bottom, 3000);
      // Back up from the edge moves straight away: the centre was kept inside, not past the edge.
      expect(far.movedBy(const ui.Offset(0, -10), landscape).rectIn(landscape).bottom, 2990);
    });

    test('zooms about a point, which stays where it is in the frame', () {
      const keep = ui.Offset(1000, 1000);
      final before = const PhotoCrop().rectIn(landscape);
      final z = const PhotoCrop().zoomedTo(2, landscape, keep: keep);
      final after = z.rectIn(landscape);
      expect(after.width, 2000);
      expect((keep.dx - after.left) / after.width, closeTo((keep.dx - before.left) / before.width, 1e-9));
      expect((keep.dy - after.top) / after.height, closeTo((keep.dy - before.top) / before.height, 1e-9));
      expect(const PhotoCrop().zoomedTo(99, landscape).zoom, PhotoRules.maxZoom);
      expect(const PhotoCrop().zoomedTo(0.1, landscape).zoom, 1);
    });
  });

  group('the TV\'s picture', () {
    test('opens the photo the right way up, and the TV gets 1920 x 1080 with no EXIF and no location', () async {
      final bytes = testPhoto(width: 2400, height: 1800);
      // What the phone's photo carries, to be sure there is something to strip.
      final exif = img.decodeJpgExif(bytes)!;
      expect(exif.imageIfd.orientation, 6);
      expect(exif.gpsIfd.isEmpty, isFalse);
      expect(latin1.decode(bytes, allowInvalid: true), contains(testCameraMake));

      final src = await openPhoto(bytes);
      expect((src.width, src.height), (2400, 1800), reason: 'stored sideways, turned upright by its EXIF');
      // The red marker drawn at the top right is at the top right once opened.
      final px = (await src.image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      int at(int x, int y) => (y * src.image.width + x) * 4;
      final tr = at(src.image.width - 10, 10), tl = at(10, 10);
      expect(px[tr] > 180 && px[tr + 1] < 80, isTrue, reason: 'top right should be red');
      expect(px[tl + 1] > 150, isTrue, reason: 'top left should be sky');

      final p = await preparePhoto(src, const PhotoCrop());
      expect(ThemePack.pictureSize(p.jpeg), (1920, 1080));
      expect(p.quality, 90);
      expect(p.jpeg.length, lessThanOrEqualTo(PhotoRules.budget));
      // No APP1 (EXIF or XMP) segment at all, and none of the original's words.
      expect(_segments(p.jpeg), isNot(contains(0xE1)));
      final text = latin1.decode(p.jpeg, allowInvalid: true);
      expect(text, isNot(contains('Exif')));
      expect(text, isNot(contains(testCameraMake)));
      expect(img.decodeJpgExif(p.jpeg)?.isEmpty ?? true, isTrue);
      // Within the launcher's limits, and a theme carrying it passes the app's own check.
      expect(1920 * 1080, lessThanOrEqualTo(PhotoRules.launcherMaxPixels));
      expect(p.jpeg.length, lessThan(PhotoRules.launcherMaxBytes));
      src.dispose();
    });

    test('a small crop of a small photo is marked soft', () async {
      final src = await openPhoto(testPhoto(width: 1200, height: 900, sideways: false));
      expect((await preparePhoto(src, const PhotoCrop())).soft, isTrue);
      src.dispose();
    });

    test('a file that isn\'t a picture says so in words', () async {
      expect(
        () => openPhoto(Uint8List.fromList(utf8.encode('not a photo at all'))),
        throwsA(isA<PhotoProblem>().having((p) => p.message, 'message', contains('isn\'t a picture'))),
      );
    });

    test('the theme check refuses a picture larger than the launcher shows', () {
      final big = img.encodeJpg(img.Image(width: 4000, height: 3000), quality: 10);
      final t = ThemePack(env.themes.first.manifest, {...env.themes.first.files, 'wallpaper.jpg': big});
      expect(t.check().join(), contains('4000 x 3000'));
      expect(env.themes.first.check(), isEmpty);
    });
  });

  group('brightness', () {
    test('wallpaper_dim as the launcher reads it: 0 to 90, anything else ignored', () {
      expect(HomeLook.fromConfig({'wallpaper_dim': 40}).wallpaperDim, 40);
      expect(HomeLook.fromConfig({'wallpaper_dim': 95}).wallpaperDim, 0);
      expect(HomeLook.fromConfig({'wallpaper_dim': '40'}).wallpaperDim, 0);
      expect(HomeLook.fromConfig({}).wallpaperDim, 0);
    });

    test('a bright sky behind the clock warns, and the dim that fixes it is offered', () async {
      final bright = await openPhoto(testPhoto());
      final dark = await openPhoto(testPhoto(bright: false));
      final b = (await preparePhoto(bright, const PhotoCrop())).clock;
      final d = (await preparePhoto(dark, const PhotoCrop())).clock;
      expect(ClockTone.tooBright(b, 0), isTrue);
      final enough = ClockTone.enoughDim(b)!;
      expect(enough, inInclusiveRange(5, 90));
      expect(ClockTone.tooBright(b, enough), isFalse);
      expect(ClockTone.tooBright(b, enough - 5), isTrue);
      expect(ClockTone.tooBright(d, 0), isFalse);
      bright.dispose();
      dark.dispose();
    });

    test('the shipped themes\' own pictures are fine behind the clock', () async {
      for (final t in env.themes) {
        final codec = await ui.instantiateImageCodec(t.files['wallpaper.jpg']!, targetWidth: 960);
        final frame = await codec.getNextFrame();
        expect(ClockTone.tooBright(await clockSamplesOf(frame.image), 0), isFalse, reason: t.manifest.id);
      }
    });
  });

  group('the editor', () {
    EditorController editor() => EditorController(SetupController(env)..openDemo());
    Map<String, dynamic> config(EditorController e) =>
        jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;

    test('a photo replaces wallpaper.jpg, per theme, and Reset puts the theme\'s own back', () async {
      final e = editor();
      final own = e.theme.files['wallpaper.jpg']!;
      expect(e.unsent, isFalse);
      await e.usePhoto(testPhoto());
      expect(e.photo, isNotNull);
      expect(e.unsent, isTrue);
      expect(e.hasOverrides, isTrue);
      // The first preparation runs on its own; wait for it.
      while (!e.photo!.ready) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final sent = e.draft().files['wallpaper.jpg']!;
      expect(md5.convert(sent), md5.convert(e.photo!.prepared!.jpeg));
      expect(md5.convert(sent), isNot(md5.convert(own)));
      expect(config(e)['wallpaper'], isTrue);
      expect(e.draft().check(), isEmpty);
      expect(e.miniTvPhoto?.src, const PhotoCrop().rectIn(e.photo!.source.size));

      // Another theme keeps its own picture.
      e.chooseTheme(env.themes[1]);
      expect(e.photo, isNull);
      expect(md5.convert(e.draft().files['wallpaper.jpg']!), md5.convert(env.themes[1].files['wallpaper.jpg']!));
      e.chooseTheme(env.themes[0]);
      expect(e.photo, isNotNull);

      // Moving the crop: shown at once on the mini TV, made for the TV once it settles.
      e.setCrop(e.photo!.crop.zoomedTo(2, e.photo!.source.size), moving: true);
      expect(e.miniTvPhoto!.live, isTrue);
      expect(e.photo!.ready, isFalse);
      e.setCrop(e.photo!.crop);
      expect(e.miniTvPhoto!.live, isFalse);
      while (!e.photo!.ready) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(md5.convert(e.draft().files['wallpaper.jpg']!), isNot(md5.convert(sent)));

      e.reset();
      expect(e.photo, isNull);
      expect(md5.convert(e.draft().files['wallpaper.jpg']!), md5.convert(own));
      expect(e.unsent, isFalse);
    });

    test('the dim is a config key, kept per theme, and the theme check allows it', () {
      final e = editor();
      e.setWallpaperDim(35);
      expect(e.wallpaperDim, 35);
      expect(config(e)['wallpaper_dim'], 35);
      expect(e.draft().check(), isEmpty);
      expect(e.config['wallpaper_dim'], 35, reason: 'the mini TV reads it');
      e.setWallpaperDim(0);
      expect(config(e).containsKey('wallpaper_dim'), isFalse, reason: 'the theme\'s own value again: no change');
    });

    test('a file that isn\'t a photo leaves the theme as it was, with the reason', () async {
      final e = editor();
      await e.usePhoto(Uint8List.fromList([1, 2, 3]));
      expect(e.photo, isNull);
      expect(e.photoProblem, contains('isn\'t a picture'));
      expect(e.unsent, isFalse);
    });
  });
}

/// The JPEG's marker segments before the picture data, as their second byte (0xE0 APP0, 0xE1 APP1, ...).
List<int> _segments(Uint8List j) {
  final out = <int>[];
  var i = 2;
  while (i + 4 < j.length && j[i] == 0xFF) {
    final m = j[i + 1];
    if (m == 0xDA) break; // start of scan
    out.add(m);
    i += 2 + (j[i + 2] << 8 | j[i + 3]);
  }
  return out;
}
