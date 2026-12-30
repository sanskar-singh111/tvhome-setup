// A photo of the person's own as the wallpaper, and the app opened again. The photo is never kept on this device, so
// the editor opens without it and reads it from the TV once that answers: then the mini TV shows it, like the glass,
// and the Wallpaper page says it's theirs. The whole app, against a fake TV that runs its real commands
// (support/sh_tv.dart), measured rather than compared to a golden, so it runs everywhere.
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
import 'package:tvsetup/editor/mini_tv.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/form_factor.dart';

import 'support/fonts.dart';
import 'support/own_photo.dart';
import 'support/photos.dart';
import 'support/sh_tv.dart';

void main() {
  const host = '192.168.1.50';
  late List<ThemePack> themes;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
  });

  testWidgets('the mini TV never takes the last picture for the next one', (t) async {
    final black = MemoryImage((await t.runAsync(() => plainPicture(const Color(0xFF000000))))!);
    final white = MemoryImage((await t.runAsync(() => plainPicture(const Color(0xFFFFFFFF))))!);
    Widget tv(ImageProvider wallpaper) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: RepaintBoundary(
          child: SizedBox(
            width: 640,
            child: MiniTv(
              config: const {'wallpaper': true, 'ambient_glow': false},
              wallpaper: wallpaper,
              apps: const [],
              now: DateTime(2026, 11, 9, 20, 15),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(tv(black));
    await settleFrames(t);
    expect(await miniTvWallpaper(t), lessThan(5));
    await t.pumpWidget(tv(white));
    await settleFrames(t);
    expect(await miniTvWallpaper(t), greaterThan(250));
    await t.pumpWidget(tv(black));
    await settleFrames(t);
    expect(await miniTvWallpaper(t), lessThan(5));
  });

  SetupEnvironment env(ShNetwork net, Directory folder) => SetupEnvironment(
    supportFolder: folder,
    secrets: MemorySecretStore(),
    launcher: LauncherInfo.current,
    launcherApk: Uint8List(1),
    themes: themes,
    openLink: net.open,
    scan: net.scan,
    fixedTime: DateTime(2026, 11, 9, 20, 15),
  );

  for (final (what, size) in [('a computer', const Size(1440, 900)), ('a phone', const Size(412, 915))]) {
    testWidgets('on $what, my own photo comes back from the TV when the app opens again', (t) async {
      final net = ShNetwork(), folder = Directory.systemTemp.createTempSync('tvsetup-photo');
      addTearDown(() => folder.deleteSync(recursive: true));
      final tv = net.at[host] = ShTv()
        ..identify(serial: 'MOOQ3SERIAL00017', androidId: 'a1b2c3d4e5f60718', name: 'Living room');
      net.trusting.add(tv);
      await t.runAsync(() async {
        final c = SetupController(env(net, folder));
        await c.connect(FoundTv(host: host, port: 5555, name: 'TV', by: FoundBy.typed));
        await c.goReview();
        await c.makeChanges();
        expect(c.step, SetupStep.done, reason: c.failure);
        c.openEditor();
        final e = EditorController(c);
        expect(await e.loadFromTv(), isTrue);
        e.chooseTheme(c.themes.firstWhere((x) => x.manifest.id == 'glass'));
        await e.usePhoto(testPhoto());
        await e.putOnTv();
        expect(e.send, SendState.sent, reason: '${e.sendMessage}\n${c.log.lines.join('\n')}');
        e.dispose();
        c.dispose();
      });
      final photo = tv.files(LauncherInfo.current.package)['wallpaper.jpg']!;

      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Future<EditorController> open() async {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(
          TvSetupApp(
            key: UniqueKey(),
            env: env(net, folder),
            a11y: const A11yPrefs(reduceMotion: true),
            formFactor: size.width < 600 ? FormFactor.phone : null,
          ),
        );
        await pumpUntil(t, () => find.byType(EditorScreen).evaluate().isNotEmpty);
        return t.widget<EditorScreen>(find.byType(EditorScreen)).e;
      }

      Future<void> wallpaperPage(EditorController e) async {
        e.showPage(EditorPage.wallpaper);
        await settleFrames(t);
      }

      // The TV is off: the photo isn't here, and the page says whose it is and when it comes back.
      net.at.clear();
      var e = await open();
      await pumpUntil(t, () => e.tvLoad == TvLoad.saved && e.setup.savedLink == SavedLink.notFound);
      if (find.text('Keep editing').evaluate().isNotEmpty) await t.tap(find.text('Keep editing'));
      await wallpaperPage(e);
      expect(find.text('The theme\'s own picture is on the TV.'), findsNothing);
      expect(find.text('Your own photo is on the TV. It shows here once the TV is connected.'), findsOneWidget);

      // It answers behind the editor, which was painted without the photo until now.
      net.at[host] = tv;
      e.setup.connectSaved();
      await pumpUntil(t, () => e.tvLoad == TvLoad.ready, why: () => e.setup.log.lines.join('\n'));
      await settleFrames(t);
      expect(e.theme.wallpaper, photo);
      expect(find.text('Your own photo is on the TV.'), findsOneWidget);
      expect(find.text('Choose another photo'), findsOneWidget);
      expect(e.clockSamples, isNotEmpty);
      expect(await miniTvWallpaper(t), greaterThan(150), reason: 'the photo\'s pale sky');

      // Straight on, as most launches are: the TV answers at once.
      e = await open();
      await pumpUntil(t, () => e.tvLoad == TvLoad.ready, why: () => e.setup.log.lines.join('\n'));
      await settleFrames(t);
      expect(await miniTvWallpaper(t), greaterThan(150), reason: 'the photo\'s pale sky');
      expect(e.unsent, isFalse);

      // Another theme's picture is the theme's own.
      e.chooseTheme(e.setup.themes.firstWhere((x) => x.manifest.id == 'ruska'));
      await wallpaperPage(e);
      expect(find.text('Your own photo is on the TV.'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
}
