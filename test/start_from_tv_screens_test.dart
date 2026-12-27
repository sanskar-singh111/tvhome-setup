@Tags(['golden'])
library;

// The screens of Start from this TV, driven through the real app against a fake TV (support/sh_tv.dart) with a made-up
// theme shaped like TV Studio's: what was found and the two choices, the editor on the TV's own theme, its lists, and
// the questions before Put on TV. Rendered to test/goldens/, as in screens_test.dart.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/editor_screen.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/form_factor.dart';

import 'support/fonts.dart';
import 'support/sh_tv.dart';
import 'support/studio_theme.dart';

void main() {
  const desktop = Size(1440, 900), phone = Size(412, 915), small = Size(360, 640);
  late List<ThemePack> themes;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
  });

  /// Real work (the fake TV's commands, decoding) and frames in turn, until [done].
  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 14; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<SetupController> review(WidgetTester t, ShTv tv) async => (await t.runAsync(() async {
    final c = SetupController(
      SetupEnvironment(
        supportFolder: Directory.systemTemp.createTempSync('tvsetup-phone'),
        secrets: MemorySecretStore(),
        launcher: LauncherInfo.current,
        launcherApk: Uint8List(1),
        themes: themes,
        openLink: linksTo(tv),
        fixedTime: DateTime(2026, 11, 9, 20, 15),
      ),
    );
    await c.connect(const FoundTv(host: '192.168.1.50', port: 5555, name: 'TV', by: FoundBy.typed));
    await c.goReview();
    expect(c.step, SetupStep.review, reason: c.checkError);
    return c;
  }))!;

  Future<void> show(WidgetTester t, SetupController c, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final form = size.width < 600 ? FormFactor.phone : null;
    await t.pumpWidget(
      TvSetupApp(env: c.env, controller: c, a11y: const A11yPrefs(reduceMotion: true), formFactor: form),
    );
    await t.runAsync(() async {
      final context = t.element(find.byType(TvSetupApp));
      for (final p in themes) {
        await precacheImage(wallpaperOf(p), context);
      }
    });
    await settle(t);
  }

  Future<EditorController> editor(WidgetTester t, ShTv tv, Size size) async {
    final c = await review(t, tv);
    await t.runAsync(c.makeChanges);
    expect(c.step, SetupStep.done, reason: c.failure);
    c.openEditor();
    await show(t, c, size);
    final e = t.widget<EditorScreen>(find.byType(EditorScreen)).e;
    await until(t, () => e.tvLoad == TvLoad.ready);
    await settle(t);
    return e;
  }

  Future<void> golden(WidgetTester t, String name) async {
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/$name.png'));
  }

  ShTv studioTv() => ShTv(home: 'com.gathin.tvhome/.MainActivity')..put('com.gathin.tvhome', studioTheme());

  for (final (prefix, size) in [('', desktop), ('p', phone)]) {
    testWidgets('${prefix}25 what was found: Keep and edit is picked, Start fresh shows the themes', (t) async {
      final c = await review(t, studioTv());
      await show(t, c, size);
      expect(
        find.text(
          'Found on this TV: 4 watchlist titles, 6 mood titles, 6 dock apps, your own clock font, your own wallpaper',
        ),
        findsOneWidget,
      );
      expect(find.text('Dusk Peaks'), findsNothing);
      await golden(t, '${prefix}25-found-on-this-tv');
      await t.tap(find.text('Start fresh from a theme'));
      await settle(t);
      expect(find.text('Dusk Peaks'), findsOneWidget);
      await golden(t, '${prefix}25b-start-fresh');
    });

    testWidgets('${prefix}26 the editor on the TV\'s own theme, and its questions before Put on TV', (t) async {
      final tv = studioTv();
      final e = await editor(t, tv, size);
      expect(find.text('Your TV'), findsWidgets);
      expect(e.unsent, isFalse);
      await golden(t, '${prefix}26-editor-from-your-tv');

      e.showPage(EditorPage.watchlist);
      if (size == phone) {
        await t.tap(find.text('Watchlist').first);
        await settle(t);
      }
      await settle(t);
      await golden(t, '${prefix}27-watchlist-from-your-tv');
      if (size == phone) {
        await t.tap(find.text('Moods').first);
      } else {
        e.showPage(EditorPage.moods);
      }
      await settle(t);
      await t.ensureVisible(find.text('Rainy day'));
      await settle(t);
      await t.tap(find.text('Rainy day'));
      await settle(t);
      expect(find.text('Deck 2'), findsOneWidget);
      await golden(t, '${prefix}28-moods-from-your-tv');

      if (size == phone) {
        await t.tap(find.text('Moods').first); // closes the sheet
        await settle(t);
      }

      // One of this app's themes in its place: asked first, and no is the default.
      final before = tv.files(LauncherInfo.current.package);
      e.chooseTheme(themes.first);
      await settle(t);
      await t.tap(find.text('Put on TV'));
      await settle(t);
      expect(find.text('Replace your TV\'s theme?'), findsOneWidget);
      await golden(t, '${prefix}29-replace-tv-theme');
      await t.tap(find.text('Keep my TV\'s theme'));
      await settle(t);
      expect(e.send, SendState.idle);
      expect(tv.files(LauncherInfo.current.package).keys, before.keys);

      // The TV changed meanwhile.
      e.chooseTheme(e.setup.themes.first);
      e.setWallpaperDim(20);
      final theirs = String.fromCharCodes(before['config.json']!)
          .replaceFirst('"What now?"', '"Tonight?"')
          .replaceFirst('"columns":6', '"columns":5');
      tv.put(LauncherInfo.current.package, {'config.json': theirs.codeUnits});
      await settle(t);
      await t.tap(find.text('Put on TV'));
      await until(t, () => e.changedOnTv != null);
      await settle(t);
      expect(find.text('Your TV\'s theme has changed'), findsOneWidget);
      expect(find.textContaining(': the mood cards and the dock.'), findsOneWidget);
      await golden(t, '${prefix}30-changed-on-the-tv');
      await t.tap(find.text('Reload from the TV'));
      await t.pump();
      await until(t, () => e.tvLoad == TvLoad.ready);
      await settle(t);
      expect(e.config['columns'], 5);
      expect(e.wallpaperDim, 20);
      expect(e.unsent, isTrue);
    });

    testWidgets('${prefix}31 reading the TV\'s theme, and when it can\'t be read', (t) async {
      final tv = studioTv();
      final c = await review(t, tv);
      await t.runAsync(c.makeChanges);
      tv.cutReads = 1000;
      c.openEditor();
      await show(t, c, size);
      final e = t.widget<EditorScreen>(find.byType(EditorScreen)).e;
      await until(t, () => e.tvLoad == TvLoad.failed);
      await settle(t);
      expect(find.text('Try again'), findsOneWidget);
      await golden(t, '${prefix}31-tv-theme-not-read');
      tv.cutReads = 0;
      await t.tap(find.text('Try again'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Reading your TV\'s theme'), findsOneWidget);
      await until(t, () => e.tvLoad == TvLoad.ready);
    });
  }

  testWidgets('nothing overflows on the smallest phone', (t) async {
    final c = await review(t, studioTv());
    await show(t, c, small);
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('Start fresh from a theme'));
    await t.tap(find.text('Start fresh from a theme'));
    await settle(t);
    expect(t.takeException(), isNull);
  });
}
