@Tags(['golden'])
library;

// The Night light page on a computer and a phone, and the offer to put the TV's colours back, through the real app
// against a fake TV with a picture like a Xiaomi's (support/sh_tv.dart). Rendered to test/goldens/, as in
// screens_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/night_light.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/editor_screen.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/form_factor.dart';

import 'support/fonts.dart';
import 'support/sh_tv.dart';

void main() {
  const host = '192.168.1.50';
  const launcher = LauncherInfo(
    package: 'io.github.sanskar_singh111.tvhome',
    versionName: '2.13',
    minSdk: 26,
    activity: 'com.gathin.tvhome.MainActivity',
  );
  late List<ThemePack> themes;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SetupController.warmSecondLook = Duration.zero;
    await loadFonts();
    themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 14; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
  }

  Future<void> golden(WidgetTester t, String name) async {
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/$name.png'));
  }

  SetupEnvironment env(ShNetwork net, Directory folder) => SetupEnvironment(
    supportFolder: folder,
    secrets: MemorySecretStore(),
    launcher: launcher,
    launcherApk: Uint8List(1),
    themes: themes,
    openLink: net.open,
    scan: net.scan,
    fixedTime: DateTime(2026, 11, 9, 20, 15),
  );

  for (final (prefix, size) in [('', const Size(1440, 900)), ('p', const Size(412, 915))]) {
    testWidgets('${prefix}39 Night light, then colours left behind', (t) async {
      final net = ShNetwork(), folder = Directory.systemTemp.createTempSync('tvsetup-night');
      addTearDown(() => folder.deleteSync(recursive: true));
      final tv = net.at[host] = ShTv(launcher: launcher)
        ..identify(serial: 'MOOQ3SERIAL00017', androidId: 'a1b2c3d4e5f60718', name: 'Living room')
        ..pictures({9: 3, 15: 2}, mode: 9);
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
        e.dispose();
        c.dispose();
      });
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
        await t.runAsync(() async {
          final context = t.element(find.byType(TvSetupApp));
          for (final p in themes) {
            await precacheImage(wallpaperOf(p), context);
          }
        });
        await until(t, () => find.byType(EditorScreen).evaluate().isNotEmpty);
        final e = t.widget<EditorScreen>(find.byType(EditorScreen)).e;
        await until(t, () => e.tvLoad == TvLoad.ready || e.setup.warmLeft != null);
        await settle(t);
        return e;
      }

      final e = await open();
      if (prefix.isEmpty) {
        e.showPage(EditorPage.night);
      } else {
        await t.tap(find.text('Night light'));
      }
      await until(t, () => e.night.now != null);
      await settle(t);
      await golden(t, '${prefix}39-night-light');
      e.night.setSchedule(NightSchedule.custom);
      await until(t, () => e.night.now!.settings.schedule == NightSchedule.custom && !e.night.sending);
      tv
        ..folder(launcher.package).createSync(recursive: true)
        ..warm(9);
      File('${tv.folder(launcher.package).path}/${NightSettings.stateFile}')
          .writeAsStringSync(jsonEncode({'state': 'on', 'at': 0, 'way': 'colours', 'manual': false}));
      await until(t, () => e.night.now!.state == 'on');
      await settle(t);
      await golden(t, '${prefix}39b-night-light-on');

      // Night light off, and a preview showing.
      e.night.setSchedule(NightSchedule.off);
      await until(t, () => e.night.now!.settings.schedule == NightSchedule.off && !e.night.sending);
      e.night.setPreview(true);
      e.night.setWarmth(520);
      File('${tv.folder(launcher.package).path}/${NightSettings.stateFile}')
          .writeAsStringSync(jsonEncode({'state': 'on', 'at': 0, 'way': 'colours', 'manual': false, 'preview': true}));
      await until(t, () => e.night.now!.preview && e.night.now!.settings.warmth == 520 && !e.night.sending);
      expect(e.night.now!.settings.previewAt, greaterThan(0));
      expect(find.text('Showing the preview'), findsOneWidget);
      if (prefix.isNotEmpty) await t.ensureVisible(find.text('Turn on until tomorrow'));
      await settle(t);
      await golden(t, '${prefix}39c-night-light-preview');

      // A TV that still has launcher 2.12: Night light works, the preview asks for the update.
      tv.version = '2.12';
      await until(t, () => !e.night.canPreview);
      await settle(t);
      expect(e.night.ready, isTrue);
      expect(find.text('Needs the newer launcher'), findsOneWidget);
      tv.version = '2.13';

      // The launcher is removed with the picture warm.
      await t.runAsync(() => tv.run('pm uninstall ${launcher.package}'));
      final again = await open();
      await until(t, () => again.setup.warmLeft != null);
      await settle(t);
      expect(find.text('The TV\'s picture is still warm'), findsOneWidget);
      await golden(t, '${prefix}40-still-warm');
      await t.tap(find.text('Put the colours back'));
      await until(t, () => find.text('The TV\'s colours are back').evaluate().isNotEmpty);
      expect(tv.picture['9.temp'], '3');
    });
  }
}
