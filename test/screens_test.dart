@Tags(['golden'])
library;

// Renders every setup step, the Undo everything dialog and the reduced-transparency look to test/goldens/, at
// 1440 x 900. Run with --update-goldens after a deliberate design change and look at the pictures.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart';
import 'package:tvsetup/editor/monitor_page.dart';
import 'package:tvsetup/editor/privacy.dart';
import 'package:tvsetup/core/glass.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_journal.dart';
import 'package:tvsetup/core/theme_choice.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/core/weather_places.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/tmdb.dart';
import 'package:tvsetup/editor/clock_look.dart';
import 'package:tvsetup/editor/dock_page.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/editor_screen.dart';
import 'package:tvsetup/editor/fonts_page.dart';
import 'package:tvsetup/editor/mini_tv.dart';
import 'package:tvsetup/editor/mini_tv_shelf.dart';
import 'package:tvsetup/editor/wallpaper_page.dart';
import 'package:tvsetup/editor/watchlist_state.dart';
import 'package:tvsetup/core/watchlist.dart';
import 'package:tvsetup/ui/field.dart';
import 'package:tvsetup/platform/cut_out.dart';
import 'package:tvsetup/setup/setup_flow.dart';
import 'package:tvsetup/setup/step_card.dart';
import 'package:tvsetup/setup/theme_question.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/setup/undo_dialog.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/backdrop.dart';
import 'package:tvsetup/ui/buttons.dart';
import 'package:tvsetup/ui/controls.dart';
import 'package:tvsetup/ui/form_factor.dart';
import 'package:tvsetup/ui/glass.dart';
import 'package:tvsetup/editor/mini_apps.dart';
import 'package:tvsetup/ui/icons.dart';
import 'package:tvsetup/ui/tokens.dart';
import 'package:tvsetup/ui/wallpaper_tone.dart';

import 'core_test.dart' show deviceDump;
import 'support/app_pictures.dart';
import 'support/fonts.dart';
import 'support/night_wave.dart';
import 'support/photos.dart';
import 'support/monitor_tv.dart';
import 'support/cutter.dart';
import 'support/posters.dart';
import 'support/tmdb_account.dart';
import 'watchlist_test.dart' show fakeToken, fakeV3, goodTmdb;

class DemoController extends SetupController {
  DemoController(super.env, {this.launcherWasThere = false});
  final bool launcherWasThere;

  /// Screenshots show a connected TV.
  @override
  bool get connected => true;

  /// TV Monitor's pretend TV; none unless a test gives one.
  TvShell? monitorTv;
  @override
  TvShell? get monitorShell => demo ? null : monitorTv;
  @override
  Future<({List<String> lines, bool canRemove})> undoPlan({required bool removeLauncher}) async => launcherWasThere
      ? (
          lines: [
            'Put the accessibility settings back as they were.',
            'Keep the launcher, which was on the TV before this app.',
            'Put its theme back as it was: 281 files, each checked against the copy saved before setup.',
          ],
          canRemove: false,
        )
      : (
          lines: [
            'Turn the Android TV Home screen back on and make it Home again.',
            'Put the accessibility settings back as they were.',
            removeLauncher ? 'Remove the launcher and its theme.' : 'Take back the permissions the launcher was given.',
            'Check that Home opens the TV\'s own Home screen.',
          ],
          canRemove: true,
        );
}

/// Vision's stand-in with its pictures drawn beforehand: a widget test can't wait for them.
class _StillCutter extends FakeCutter {
  _StillCutter(List<Uint8List> figures, this.behind) : super(figures: figures);
  final Uint8List behind;
  @override
  Future<Uint8List> scene(Uint8List picture) async => behind;
}

void main() {
  late SetupEnvironment env;
  const launcher = LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    env = SetupEnvironment(
      // A fixed name: the backup folder's path is printed in a dialog screenshot.
      supportFolder: Directory('${Directory.systemTemp.path}/tvsetup-shots')..createSync(recursive: true),
      secrets: MemorySecretStore(),
      launcher: launcher,
      launcherApk: Uint8List(1),
      themes: themes,
      wallpaperLuminance: {for (final t in themes) t.manifest.id: await measureLuminance(t.files['wallpaper.jpg']!)},
      fixedTime: DateTime(2026, 11, 9, 20, 15),
    );
  });

  DemoController controllerAt(SetupStep step, {int theme = 0, bool launcherWasThere = false}) {
    final c = DemoController(env, launcherWasThere: launcherWasThere)
      ..step = step
      ..selectedTheme = theme == 0 ? env.defaultTheme : env.themes[theme];
    c.found.addAll(const [
      FoundTv(host: '192.168.1.42', port: 5555, name: 'Android TV', by: FoundBy.networkDebugging),
      FoundTv(host: '192.168.1.57', port: 0, name: 'Living Room TV', by: FoundBy.remoteService),
    ]);
    c.scanning = true;
    c.target = c.found.first;
    c.fingerprint = '8B:2A:F5:35:55:C4:B5:ED:2D:0B:34:0B:AC:8E:D5:89';
    c.linkState = LinkState.awaitingAllow;
    c.profile = DeviceProfile(DeviceInfo.parse(deviceDump()), launcher);
    c.playback = Playback.parse(
      '@@front\n mCurrentFocus=Window{1 u0 com.google.android.tvlauncher/.Main}\n'
      '@@media\nSessions Stack - have 0 sessions:\n@@tvinput\nsessionStateMap:\n',
    );
    final installer = Installer(
      tv: _NoTv(),
      profile: c.profile!,
      launcher: launcher,
      apk: Uint8List(1),
      theme: c.selectedTheme,
      backupFolder: env.supportFolder,
      log: c.log,
    );
    c.plan = installer.plan(remoteSums: const {});
    return c;
  }

  Future<void> shoot(
    WidgetTester tester,
    SetupController c,
    String name, {
    A11yPrefs a11y = const A11yPrefs(),
    Size size = const Size(1440, 900),
    bool compare = true,
    FormFactor? formFactor,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(TvSetupApp(env: env, controller: c, a11y: a11y, formFactor: formFactor));
    await tester.runAsync(() async {
      final context = tester.element(find.byType(TvSetupApp));
      for (final t in env.themes) {
        await precacheImage(wallpaperOf(t), context);
      }
    });
    await waitForNightWave(tester);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    if (compare) await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/$name.png'));
  }

  testWidgets('1 find tv', (t) async => shoot(t, controllerAt(SetupStep.findTv), '1-find-tv'));
  testWidgets('2 allow', (t) async => shoot(t, controllerAt(SetupStep.allow), '2-allow-on-tv'));
  testWidgets('3 model', (t) async => shoot(t, controllerAt(SetupStep.modelCheck), '3-model-check'));
  testWidgets('3c model on Ruska', (t) async {
    await shoot(t, controllerAt(SetupStep.modelCheck, theme: 1), '3c-model-check-ruska');
  });
  testWidgets('24 privacy, from Find TV, in the shortest window', (t) async {
    await shoot(t, controllerAt(SetupStep.findTv), '', size: const Size(960, 640), compare: false);
    await t.tap(find.text('Privacy'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(Privacy.summary), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/24-privacy.png'));
  });
  testWidgets('9 buttons, enabled and disabled', (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Widget row(String title, bool on) => Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Type.label),
          const SizedBox(height: Space.m),
          Row(
            children: [
              AppButton(label: 'Continue', icon: AppIcons.arrowRight, onPressed: on ? () {} : null),
              const SizedBox(width: Space.m),
              AppButton.secondary(label: 'Check again', onPressed: on ? () {} : null),
              const SizedBox(width: Space.m),
              AppButton.danger(label: 'Undo everything', onPressed: on ? () {} : null),
            ],
          ),
        ],
      ),
    );
    final theme = env.defaultTheme;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: A11y(
          prefs: const A11yPrefs(),
          child: WallpaperToneScope(
            dark: WallpaperTone.isDark(env.wallpaperLuminance[theme.manifest.id]!),
            child: WallpaperBackdrop(
              image: wallpaperOf(theme),
              dim: WallpaperTone.dimFor(env.wallpaperLuminance[theme.manifest.id]!),
              child: Center(
                child: SizedBox(
                  width: 560,
                  child: Glass(
                    padding: const EdgeInsets.fromLTRB(32, 32, 32, 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [row('Enabled', true), row('Disabled: the same buttons at 40% opacity', false)],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.runAsync(() => precacheImage(wallpaperOf(theme), t.element(find.byType(Glass))));
    await t.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(Directionality).first, matchesGoldenFile('goldens/9-buttons-disabled.png'));
  });
  testWidgets('3e model when the launcher is already installed', (t) async {
    final c = controllerAt(SetupStep.modelCheck)
      ..profile = DeviceProfile(DeviceInfo.parse(deviceDump(launcherLine: '    versionName=2.4')), launcher);
    await shoot(t, c, '3e-model-check-installed');
    expect(find.text('Already installed, version 2.4. Setup updates it to version 2.6.'), findsOneWidget);
  });
  testWidgets('3d model at the smallest window', (t) async {
    await shoot(t, controllerAt(SetupStep.modelCheck), '3d-model-check-960x640', size: const Size(960, 640));
  });
  testWidgets('3b playing', (t) async {
    final c = controllerAt(SetupStep.modelCheck);
    c.playback = Playback.parse(
      '@@front\n mCurrentFocus=Window{1 u0 com.netflix.ninja/.Main}\n'
      '@@media\nSessions Stack\n package=com.netflix.ninja\n state=PlaybackState {state=3}\n@@tvinput\nsessionStateMap:\n',
    );
    await shoot(t, c, '3b-model-check-playing');
  });
  testWidgets('4 review', (t) async {
    final c = controllerAt(SetupStep.review, theme: 1);
    await shoot(t, c, '4-review-changes');
  });
  testWidgets('5 installing', (t) async {
    final c = controllerAt(SetupStep.installing);
    for (final (i, ch) in c.plan.indexed) {
      c.progress[ch.id] = i < 3 ? TaskStatus.done : (i == 3 ? TaskStatus.running : TaskStatus.waiting);
    }
    await shoot(t, c, '5-installing');
  });
  testWidgets('5b failed', (t) async {
    final c = controllerAt(SetupStep.installing);
    for (final (i, ch) in c.plan.indexed) {
      c.progress[ch.id] = i < 3 ? TaskStatus.done : (i == 3 ? TaskStatus.failed : TaskStatus.waiting);
    }
    c.failure = 'Something is playing on the TV. Stop it first.';
    await shoot(t, c, '5b-installing-stopped');
  });
  testWidgets('6 done', (t) async => shoot(t, controllerAt(SetupStep.done), '6-done'));
  testWidgets('7 undo dialog', (t) async {
    final c = controllerAt(SetupStep.done);
    await shoot(t, c, '6-done');
    showUndoDialog(t.element(find.text('Your TV is ready')), c);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/7-undo-everything.png'));
  });
  testWidgets('7b undo when the launcher was already there', (t) async {
    final c = controllerAt(SetupStep.done, launcherWasThere: true);
    await shoot(t, c, '6-done');
    showUndoDialog(t.element(find.text('Your TV is ready')), c);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/7b-undo-launcher-was-there.png'));
  });
  for (final size in const [Size(1440, 900), Size(960, 640)]) {
    testWidgets('10 editor at $size', (t) async {
      final c = controllerAt(SetupStep.done)..editing = true;
      await shoot(t, c, '10-editor-${size.width.toInt()}x${size.height.toInt()}', size: size);
    });
  }
  testWidgets('10b editor with changes', (t) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    await shoot(t, c, '10-editor-1440x900'); // before the changes: same as the plain editor
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Names under every app'));
    await t.tap(find.byWidgetPredicate((w) => w is AppButton && w.label == 'More'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/10b-editor-changed.png'));
  });
  testWidgets('13 editor with the TV\'s app pictures', (t) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    final pictures = await t.runAsync(() => appPictures(MiniApps.forTv(c.profile!.info.tvApps)));
    c.appArt = pictures!;
    // The TV's own label names a tile; this TV has only dock apps, which keep their order.
    final before = [for (final a in MiniApps.forTv(c.profile!.info.tvApps)) a.package];
    c.appLabels = {before[1]: 'Its TV label'};
    await shoot(t, c, 'editor with pictures', compare: false);
    // Decoded off the UI thread, then shown in one dock repaint. Each decode step answers in real time and goes on
    // at the next pump.
    for (var i = 0; i < 30; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
    final tv = t.widget<MiniTv>(find.byType(MiniTv));
    expect(tv.art.length, tv.apps.length, reason: 'every app has its picture');
    expect([for (final a in tv.apps) a.package], before);
    expect(tv.apps[1].name, 'Its TV label');
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/13-editor-app-pictures.png'));
  });
  // ---- The Dock page ----

  /// The editor on a TV with the launcher's dock apps and a few more, each with a picture from the TV.
  Future<DemoController> dockTv(WidgetTester t) async {
    final c = controllerAt(SetupStep.done)
      ..editing = true
      ..homeApps = MiniApps.demoApps;
    c.appArt = (await t.runAsync(() => appPictures(MiniApps.forTv(MiniApps.demoApps))))!;
    return c;
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 30; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  List<String> dockShown(WidgetTester t) {
    final tv = t.widget<MiniTv>(find.byType(MiniTv));
    return [for (final a in tv.apps.take(5)) a.name];
  }

  testWidgets('14c the Dock page: the glass dock on, with no buttons at the top, live on the mini TV', (t) async {
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the glass dock', compare: false);
    await settle(t);
    await t.tap(find.text('Dock'));
    await settle(t);
    Map<String, Object?> cfg() => t.widget<MiniTv>(find.byType(MiniTv)).config;
    GlassSwitch toggle(String label) =>
        t.widget<GlassSwitch>(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == label));
    toggle('Glass dock').onChanged!(true);
    await settle(t);
    expect(cfg()['icon_dock'], isTrue);
    expect(cfg()['plain_focus'], isTrue);
    expect(cfg()['glass_intensity'], 100);
    expect(find.text('Clearness'), findsOneWidget);
    // The pictures are made off the UI thread: real time for the isolate, then a frame to take them.
    await t.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 60 && t.widget<MiniTv>(find.byType(MiniTv)).glass == null; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
    }
    expect(t.widget<MiniTv>(find.byType(MiniTv)).glass, isNotNull);
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump();
    }
    // The buttons at the top go too, on the Theme page's Adjust.
    await t.tap(find.text('Theme').first);
    await settle(t);
    toggle('Buttons at the top').onChanged!(false);
    await settle(t);
    expect(cfg()['top_buttons'], isFalse);
    await t.tap(find.text('Dock'));
    await settle(t);
    // Which apps sit before Settings: each row says, and the note under the list.
    final scroller = find.byType(Scrollable).last;
    await t.scrollUntilVisible(find.textContaining('Place 1, before Settings'), 200, scrollable: scroller);
    await settle(t);
    await t.scrollUntilVisible(find.textContaining('sit before Settings and More apps'), 200, scrollable: scroller);
    await settle(t);
    expect(
      find.text(
        'The first 4 apps on this list sit before Settings and More apps. The other place in the row shows the TV\'s '
        'next app after More apps, small. Every other app is in More apps.',
      ),
      findsOneWidget,
    );
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/14d-editor-glass-dock-places.png'));
    await t.scrollUntilVisible(find.text('Glass dock'), -200, scrollable: find.byType(Scrollable).last);
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/14c-editor-glass-dock.png'));
  });

  testWidgets('14 the Dock page: drag to reorder, glow colour and a line, all on the mini TV at once', (t) async {
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Dock page', compare: false);
    await settle(t);
    await t.tap(find.text('Dock'));
    await settle(t);
    expect(find.text('Drag an app to move it.'), findsOneWidget);
    expect(dockShown(t), ['YouTube', 'Netflix', 'JioHotstar', 'Prime Video', 'Disney+']);

    // Picking Netflix focuses it on the mini TV.
    await t.tap(find.widgetWithText(DockRow, 'Netflix'));
    await settle(t);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).focus, 1);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/14-editor-dock.png'));

    // With a mouse, a row moves straight away: YouTube dragged below Prime Video.
    final from = t.getCenter(find.widgetWithText(DockRow, 'YouTube'));
    final to = t.getCenter(find.widgetWithText(DockRow, 'Prime Video'));
    final g = await t.startGesture(from, kind: ui.PointerDeviceKind.mouse);
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset(from.dx, from.dy + (to.dy - from.dy) * i / 10));
      await t.pump(const Duration(milliseconds: 30));
    }
    await g.up();
    await settle(t);
    expect(dockShown(t), ['Netflix', 'JioHotstar', 'Prime Video', 'YouTube', 'Disney+']);
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);

    // A colour by hand: the switch off, then a swatch. The glow is off in Dusk Peaks: it can be turned on here.
    final fromPicture = find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Glow colour from its picture');
    await t.ensureVisible(fromPicture);
    await t.tap(fromPicture);
    await settle(t);
    await t.ensureVisible(find.bySemanticsLabel('Glow colour #1DB954'));
    await t.tap(find.bySemanticsLabel('Glow colour #1DB954'));
    await settle(t);
    await t.ensureVisible(find.text('Turn the glow on'));
    await t.tap(find.text('Turn the glow on'));
    await settle(t);
    final tv = t.widget<MiniTv>(find.byType(MiniTv));
    expect(tv.apps.first.glowColor, const Color(0xFF1DB954));
    expect(tv.config['app_glow'], isTrue);

    // A line above the dock, typed: the mini TV shows it as it's typed.
    await t.ensureVisible(find.text('Add a line'));
    await t.tap(find.text('Add a line'));
    await settle(t);
    await t.enterText(find.byType(EditableText).last, 'Still watching?');
    await settle(t);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).config['dock_taglines'], {
      'com.netflix.ninja': ['Still watching?'],
    });
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/14b-editor-dock-changed.png'));
  });

  /// Opens the Wallpaper page and uses the test photo, waiting until the TV's picture is made.
  Future<void> usePhotoOnPage(WidgetTester t, {bool bright = true}) async {
    wallpaperPicker = () async => testPhoto(bright: bright);
    addTearDown(() => wallpaperPicker = () async => null);
    if (find.text('Use my own photo').evaluate().isEmpty) {
      await t.tap(find.text('Wallpaper'));
      await settle(t);
    }
    await t.ensureVisible(find.text('Use my own photo'));
    await t.tap(find.text('Use my own photo'));
    for (var i = 0; i < 200 && find.text('Ready for the TV').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 30));
    }
    expect(find.text('Ready for the TV'), findsOneWidget);
    await settle(t);
  }

  testWidgets('15 the Wallpaper page: a photo of my own, cropped on the mini TV, bright behind the clock', (t) async {
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Wallpaper page', compare: false);
    await settle(t);
    await t.tap(find.text('Wallpaper'));
    await settle(t);
    expect(find.text('Use my own photo'), findsOneWidget);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/15-editor-wallpaper.png'));

    await usePhotoOnPage(t);
    final tv = t.widget<MiniTv>(find.byType(MiniTv));
    expect(tv.photo, isNotNull);
    expect(tv.photo!.src.width / tv.photo!.src.height, closeTo(16 / 9, 1e-6));
    expect(find.text('Very bright behind the clock'), findsOneWidget);
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);

    // Dragging the frame moves the crop, live on the mini TV.
    final box = find.byType(CropBox);
    final before = tv.photo!.src;
    final g = await t.startGesture(t.getCenter(box));
    for (var i = 1; i <= 8; i++) {
      await g.moveBy(const Offset(0, 6));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(t.widget<MiniTv>(find.byType(MiniTv)).photo!.live, isTrue);
    await g.up();
    await settle(t);
    final after = t.widget<MiniTv>(find.byType(MiniTv)).photo!;
    expect(after.live, isFalse);
    expect(after.src.top, greaterThan(before.top));
    for (var i = 0; i < 200 && find.text('Ready for the TV').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 30));
    }
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/15b-editor-wallpaper-photo.png'));

    // The offered dim fixes it.
    final dimTo = find.textContaining(RegExp(r'^Dim to \d+%$'));
    await t.ensureVisible(dimTo);
    await t.tap(dimTo);
    await settle(t);
    expect(find.text('Very bright behind the clock'), findsNothing);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).config['wallpaper_dim'], greaterThan(0));
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/15c-editor-wallpaper-dimmed.png'));
  });

  testWidgets('12 look around without a TV', (t) async {
    // A first launch: no TV found or connected yet. scanning stands in for a scan, so the test never touches the
    // network.
    final c = DemoController(env)..scanning = true;
    await shoot(t, c, 'find tv before looking around', compare: false);
    await t.tap(find.text('Look around without a TV'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(c.demo && c.editing && !c.scanning, isTrue);
    expect(find.text('No TV connected'), findsOneWidget);
    expect(find.text('Connect a TV to apply this'), findsOneWidget);
    AppButton button(String label) =>
        t.widget<AppButton>(find.byWidgetPredicate((w) => w is AppButton && w.label == label));
    expect(find.text('Put on TV'), findsNothing, reason: 'without a TV only the note shows');
    expect(button('Undo everything').onPressed, isNull);
    expect(button('Backup folder').onPressed, isNull, reason: 'there is no backup without a TV');
    expect(button('Find a TV').onPressed, isNotNull);

    // Theme picks, Adjust and the mini TV all work.
    await t.tap(find.text('Ruska'));
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Names under every app'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(c.selectedTheme.manifest.id, 'ruska');
    final tv = t.widget<MiniTv>(find.byType(MiniTv));
    expect(tv.config['always_show_names'], isTrue);
    expect(tv.config['dock_opacity'], 70, reason: 'Ruska\'s own value');
    expect(tv.apps.map((a) => a.name).take(5), ['YouTube', 'Netflix', 'JioHotstar', 'Prime Video', 'Disney+']);
    expect(tv.art, isEmpty, reason: 'letter tiles without a TV');
    expect(find.text('Put on TV'), findsNothing, reason: 'still nothing to send to');
    expect(find.text('Connect a TV to apply this'), findsOneWidget);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/12-editor-without-tv.png'));
  });

  /// A TV that doesn't let the shell read its theme (one it can read: start_from_tv_screens_test.dart).
  DemoController withOwnTheme(SetupStep step) =>
      controllerAt(step)..existingPictures = const ExistingPictures.unreadable();

  // Every setup screen at the smallest window and at full size: nothing overflows, and every button under the card
  // (Back, the next step) is wholly on screen, however long the step's content. The pictures go to
  // build/setup_sizes/ for looking over; Review changes at 960 x 640 is also kept as a screenshot.
  final setupScreens = <String, DemoController Function()>{
    'find-tv-with-steps': () => controllerAt(SetupStep.findTv),
    'allow': () => controllerAt(SetupStep.allow),
    'model-check': () => controllerAt(SetupStep.modelCheck),
    'model-check-playing': () => controllerAt(SetupStep.modelCheck)
      ..playback = Playback.parse(
        '@@front\n mCurrentFocus=Window{1 u0 com.netflix.ninja/.Main}\n'
        '@@media\nSessions Stack\n package=com.netflix.ninja\n state=PlaybackState {state=3}\n@@tvinput\nsessionStateMap:\n',
      ),
    'review': () => controllerAt(SetupStep.review, theme: 1),
    'review-keeping-theme': () {
      final c = withOwnTheme(SetupStep.review)..themeChoice = ThemeChoice.keep;
      c.plan = Installer(
        tv: _NoTv(),
        profile: c.profile!,
        launcher: launcher,
        apk: Uint8List(1),
        theme: null,
        backupFolder: env.supportFolder,
        log: c.log,
      ).plan(remoteSums: const {}, keeping: c.existingPictures);
      return c;
    },
    'installing': () {
      final c = controllerAt(SetupStep.installing);
      for (final (i, ch) in c.plan.indexed) {
        c.progress[ch.id] = i < 3 ? TaskStatus.done : (i == 3 ? TaskStatus.running : TaskStatus.waiting);
      }
      return c;
    },
    'installing-stopped': () {
      final c = controllerAt(SetupStep.installing);
      for (final (i, ch) in c.plan.indexed) {
        c.progress[ch.id] = i < 3 ? TaskStatus.done : (i == 3 ? TaskStatus.failed : TaskStatus.waiting);
      }
      c.failure = 'Something is playing on the TV. Stop it first.';
      return c;
    },
    'done': () => controllerAt(SetupStep.done),
  };
  for (final size in const [Size(960, 640), Size(1440, 900)]) {
    for (final e in setupScreens.entries) {
      testWidgets('${e.key} at $size keeps its buttons on screen', (t) async {
        final c = e.value();
        final name = '${e.key}-${size.width.toInt()}x${size.height.toInt()}';
        final keep = e.key == 'review' && size.width == 960;
        await shoot(t, c, keep ? '4c-review-changes-960x640' : name, size: size, compare: keep);
        if (e.key == 'find-tv-with-steps') {
          // The longest step: Find TV with the steps for turning on debugging open.
          await t.tap(find.text('How to turn on debugging'));
          for (var i = 0; i < 10; i++) {
            await t.pump(const Duration(milliseconds: 60));
          }
        }
        expect(t.takeException(), isNull);
        final view = Offset.zero & size;
        final buttons = find
            .byWidgetPredicate((w) => w is AppButton)
            .evaluate()
            .where((el) => Scrollable.maybeOf(el) == null);
        if (e.key != 'installing') expect(buttons, isNotEmpty, reason: 'only a running install has no buttons');
        for (final el in buttons) {
          final r = t.getRect(find.byElementPredicate((x) => x == el));
          expect(
            view.contains(r.topLeft) && view.contains(r.bottomRight - const Offset(1, 1)),
            isTrue,
            reason: '${(el.widget as AppButton).label} at $r is outside the ${size.width} x ${size.height} window',
          );
        }
        if (e.key == 'review') {
          // Scrolling the list moves the list only: Back and Make these changes stay where they are, and the last
          // change comes into view.
          Rect at(String label) => t.getRect(find.byWidgetPredicate((w) => w is AppButton && w.label == label));
          final back = at('Back'), make = at('Make these changes');
          await t.drag(find.text('On the TV'), const Offset(0, -2000));
          for (var i = 0; i < 20; i++) {
            await t.pump(const Duration(milliseconds: 50)); // Night Wave never settles
          }
          expect([at('Back'), at('Make these changes')], [back, make]);
          final last = t.getRect(find.text(c.plan.last.title));
          expect(last.bottom, lessThanOrEqualTo(back.top), reason: 'the last change shows above the buttons');
          await t.drag(find.text(c.plan.last.title), const Offset(0, 2000));
          for (var i = 0; i < 20; i++) {
            await t.pump(const Duration(milliseconds: 50)); // Night Wave never settles
          }
        }
        final image = await captureImage(t.element(find.byType(TvSetupApp)));
        final png = await t.runAsync(() async => (await image.toByteData(format: ui.ImageByteFormat.png))!);
        File('build/setup_sizes/$name.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  }

  testWidgets('11 replace theme question', (t) async {
    final c = withOwnTheme(SetupStep.review);
    await shoot(t, c, 'review behind the question', compare: false);
    askThemeQuestion(t.element(find.byType(SetupFlow)), c);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/11-replace-theme-question.png'));
  });
  testWidgets('11b review after keeping the theme', (t) async {
    final c = withOwnTheme(SetupStep.review)..themeChoice = ThemeChoice.keep;
    c.plan = Installer(
      tv: _NoTv(),
      profile: c.profile!,
      launcher: launcher,
      apk: Uint8List(1),
      theme: null,
      backupFolder: env.supportFolder,
      log: c.log,
    ).plan(remoteSums: const {}, keeping: c.existingPictures);
    await shoot(t, c, '11b-review-keeping-theme');
  });
  testWidgets('11c editor keeping the theme', (t) async {
    final c = withOwnTheme(SetupStep.done)
      ..themeChoice = ThemeChoice.keep
      ..editing = true;
    await shoot(t, c, '11c-editor-keeping-theme');
  });
  testWidgets('8 reduced transparency', (t) async {
    await shoot(
      t,
      controllerAt(SetupStep.modelCheck),
      '8-reduced-transparency',
      a11y: const A11yPrefs(reduceTransparency: true, reduceMotion: true),
    );
  });

  // ---- Phone (the Android app on a phone): setup cards fill the screen under the step bar; the editor has the mini
  // TV on top and Adjust as a sheet. 412 x 915 is a Pixel 6a in dp; 360 x 640 is the smallest phone it should fit.
  const phone = Size(412, 915);
  Future<void> shootPhone(WidgetTester t, SetupController c, String name, {Size size = phone, bool compare = true}) =>
      shoot(t, c, name, size: size, formFactor: FormFactor.phone, compare: compare);

  testWidgets('p1 find tv', (t) async => shootPhone(t, controllerAt(SetupStep.findTv), 'p1-find-tv'));
  testWidgets('p24 privacy on a phone', (t) async {
    await shootPhone(t, controllerAt(SetupStep.findTv), '', compare: false);
    await t.ensureVisible(find.text('Privacy'));
    await t.tap(find.text('Privacy'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(Privacy.summary), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p24-privacy.png'));
  });
  testWidgets('p1b find tv after a cut-off setup', (t) async {
    final c = controllerAt(SetupStep.findTv)
      ..unfinished = UnfinishedSetup(
        tvId: 'x',
        name: 'Living Room TV',
        host: '192.168.1.42',
        port: 5555,
        startedAt: DateTime(2026, 11, 15),
        steps: const [
          (id: 'backup', title: 'Save how the TV is set up now'),
          (id: 'home', title: 'Make it the Home screen'),
        ],
        done: const {'backup', 'install'},
      );
    await shootPhone(t, c, 'p1b-find-tv-unfinished');
  });
  testWidgets('p2 allow', (t) async => shootPhone(t, controllerAt(SetupStep.allow), 'p2-allow-on-tv'));
  testWidgets(
    'p2b allow, Back tapped while waiting',
    (t) async => shootPhone(t, controllerAt(SetupStep.allow)..confirmingStop = true, 'p2b-allow-stop-waiting'),
  );
  testWidgets('p3 model', (t) async => shootPhone(t, controllerAt(SetupStep.modelCheck), 'p3-model-check'));
  testWidgets('p4 review', (t) async => shootPhone(t, controllerAt(SetupStep.review, theme: 1), 'p4-review-changes'));
  testWidgets('p5 installing', (t) async {
    final c = controllerAt(SetupStep.installing);
    for (final (i, ch) in c.plan.indexed) {
      c.progress[ch.id] = i < 3 ? TaskStatus.done : (i == 3 ? TaskStatus.running : TaskStatus.waiting);
    }
    await shootPhone(t, c, 'p5-installing');
  });
  testWidgets('p5b failed', (t) async {
    final c = controllerAt(SetupStep.installing);
    for (final (i, ch) in c.plan.indexed) {
      c.progress[ch.id] = i < 3 ? TaskStatus.done : (i == 3 ? TaskStatus.failed : TaskStatus.waiting);
    }
    c.failure = 'Something is playing on the TV. Stop it first.';
    await shootPhone(t, c, 'p5b-installing-stopped');
  });
  testWidgets('p6 done', (t) async => shootPhone(t, controllerAt(SetupStep.done), 'p6-done'));
  testWidgets('p7 undo dialog', (t) async {
    final c = controllerAt(SetupStep.done);
    await shootPhone(t, c, 'p6-done');
    showUndoDialog(t.element(find.text('Your TV is ready')), c);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p7-undo-everything.png'));
  });
  testWidgets('p10 editor', (t) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    await shootPhone(t, c, 'p10-editor');
  });
  testWidgets('p10b editor with Adjust open', (t) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    await shootPhone(t, c, 'p10-editor');
    await t.tap(pageName('Adjust'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p10b-editor-adjust-open.png'));
  });
  final putOnTv = find.widgetWithText(AppButton, 'Put on TV');

  /// The mini TV, the line under it and the sheet's top, from the top down.
  (Rect, Rect, double) stack(WidgetTester t) => (
    t.getRect(find.byType(MiniTv)),
    t.getRect(find.byType(SendStatus)),
    t.getRect(find.ancestor(of: pageName('Adjust'), matching: find.byType(Glass))).top,
  );

  testWidgets('p10d Put on TV in the open sheet\'s header, the line under the mini TV clear of the sheet', (t) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    await shootPhone(t, c, 'phone editor before Put on TV', compare: false);
    expect(find.text('Up to date'), findsOneWidget);
    expect(putOnTv, findsNothing);
    await t.tap(pageName('Clock'));
    await settle(t);
    await t.tap(find.text('Ruska'), warnIfMissed: false); // under the sheet: nothing
    final e = t.widget<EditorScreen>(find.byType(EditorScreen)).e;
    e.setClockSize(40);
    await settle(t);
    final (tv, line, sheet) = stack(t);
    expect(line.top - tv.bottom, greaterThanOrEqualTo(Space.m));
    expect(sheet - line.bottom, greaterThanOrEqualTo(Space.m));
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);
    // On the right of the theme's name, on the same line, and at least 44 px to hit.
    final put = t.getRect(putOnTv), name = t.getRect(find.textContaining(', changed'));
    expect(put.height, Sizes.minTap);
    expect(put.left, greaterThan(name.left));
    expect(put.center.dy, closeTo(name.center.dy, 1));
    expect(put.top, greaterThan(sheet));
    expect(putOnTv.hitTestable(), findsOneWidget);
    // While it's on its way, that is what it says.
    e.send = SendState.sending;
    e.showPage(EditorPage.dock);
    await settle(t);
    expect(find.text('Sending'), findsOneWidget);
    expect(putOnTv, findsNothing);
    e.send = SendState.idle;
    e.showPage(EditorPage.clock);
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p10d-editor-put-on-tv.png'));
    // To a screen reader the button is a button of its own, not part of the header.
    final semantics = t.ensureSemantics();
    expect(
      t.getSemantics(putOnTv),
      matchesSemantics(label: 'Put on TV', isButton: true, hasTapAction: true, isEnabled: true, hasEnabledState: true),
    );
    semantics.dispose();
  });
  testWidgets('p10e on a small phone the line fades out under the open sheet, and a failure closes it', (t) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    await shootPhone(t, c, 'small phone editor', size: const Size(360, 640), compare: false);
    double shown() => t
        .widget<FadeTransition>(find.ancestor(of: find.byType(SendStatus), matching: find.byType(FadeTransition)).first)
        .opacity
        .value;
    final (tv, line, closed) = stack(t);
    expect(shown(), 1);
    expect(line.top - tv.bottom, greaterThanOrEqualTo(Space.m));
    await t.tap(pageName('Adjust'));
    await settle(t);
    expect(shown(), 0, reason: 'never half under the sheet');
    expect(stack(t).$3, lessThan(closed));
    expect(find.text('Up to date').hitTestable(), findsOneWidget);
    t.widget<EditorScreen>(find.byType(EditorScreen)).e.chooseTheme(env.themes[1]);
    await settle(t);
    await t.tap(putOnTv);
    await settle(t);
    expect(find.textContaining('isn\'t connected'), findsOneWidget);
    expect(shown(), 1);
    expect(stack(t).$3, greaterThan(stack(t).$2.bottom - 60), reason: 'the sheet is down');
    expect(t.takeException(), isNull);
  });
  testWidgets('p10f the glass dock on a phone: the apps\' own square icons, never a cropped banner', (t) async {
    final c = controllerAt(SetupStep.done, theme: 2)
      ..editing = true
      ..homeApps = MiniApps.demoApps;
    final apps = MiniApps.forTv(MiniApps.demoApps);
    await t.runAsync(() async {
      c.appArt = {for (final a in apps) a.package: await pictureOf(a, banner: true)};
      // The third app's icon can't be read: its banner lies across the tile, whole.
      c.dockIcons = {
        for (final (i, a) in apps.indexed)
          if (i != 2) a.package: await pictureOf(a, banner: false),
      };
    });
    await shootPhone(t, c, 'phone editor before the icons', compare: false);
    await settle(t);
    final icons = t.widget<MiniTv>(find.byType(MiniTv)).icons;
    expect(icons.apps, hasLength(c.dockIcons.length));
    expect(icons.corners[apps.first.package], const Color(0xFFF4F4F4));
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p10f-editor-glass-dock.png'));
  });
  testWidgets('p12 look around without a TV on a phone: the note, no Put on TV', (t) async {
    final c = DemoController(env)
      ..demo = true
      ..editing = true;
    await shootPhone(t, c, 'p12-editor-without-tv');
    expect(find.text('Connect a TV to apply this'), findsOneWidget);
    expect(find.text('Put on TV'), findsNothing);
  });
  testWidgets('p14 the Dock page on a phone: touch and hold to move an app', (t) async {
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Dock page', compare: false);
    await settle(t);
    await t.tap(pageName('Dock'));
    await settle(t);
    expect(find.text('Touch and hold an app, then drag it to move it.'), findsOneWidget);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p14-editor-dock.png'));

    // A plain drag scrolls the sheet; touch and hold, then drag, moves the app.
    final from = t.getCenter(find.widgetWithText(DockRow, 'Netflix'));
    final to = t.getCenter(find.widgetWithText(DockRow, 'YouTube'));
    final g = await t.startGesture(from);
    await t.pump(const Duration(milliseconds: 600));
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset(from.dx, from.dy + (to.dy - from.dy - 20) * i / 10));
      await t.pump(const Duration(milliseconds: 30));
    }
    await g.up();
    await settle(t);
    expect(dockShown(t).take(2), ['Netflix', 'YouTube']);
    expect(t.takeException(), isNull);
  });

  testWidgets('p15 the Wallpaper page on a phone: the photo cropped, the mini TV above the sheet', (t) async {
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Wallpaper page', compare: false);
    await settle(t);
    await usePhotoOnPage(t);
    expect(find.text('Drag the frame to move it. Pinch to zoom.'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p15-editor-wallpaper.png'));
  });
  testWidgets('p15b the sheet\'s nine page names all fit the smallest phone, changed', (t) async {
    final c = await dockTv(t);
    await shootPhone(t, c, 'small phone editor', size: const Size(360, 640), compare: false);
    await settle(t);
    await t.tap(pageName('Wallpaper'));
    await settle(t);
    await t.ensureVisible(find.text('Dim the wallpaper'));
    await t.tap(find.byWidgetPredicate((w) => w is GlassSlider && w.label == 'Dim the wallpaper'));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.text('Dusk Peaks, changed'), findsOneWidget);
    // Above the page names, whole and on screen.
    final name = t.getRect(find.text('Dusk Peaks, changed'));
    expect(name.left, greaterThanOrEqualTo(0));
    expect(name.right, lessThanOrEqualTo(360));
    expect(name.bottom, lessThanOrEqualTo(t.getRect(find.text('Wallpaper').first).top));
    // Every page's name on screen at once, in two rows, nothing to scroll sideways, each a full-height target.
    final tops = <double>{}, sizes = <double?>{};
    for (final p in ['Adjust', 'Dock', 'Wallpaper', 'Clock', 'Fonts', 'Screensaver', 'Weather', 'Watchlist', 'Moods']) {
      final r = t.getRect(find.text(p).first);
      sizes.add(t.widget<Text>(find.text(p).first).style?.fontSize);
      expect(r.left, greaterThanOrEqualTo(Space.xl - 0.5), reason: p);
      expect(r.right, lessThanOrEqualTo(360 - Space.xl + 0.5), reason: p);
      final target = t.getRect(find.ancestor(of: find.text(p).first, matching: find.byType(GestureDetector)).first);
      tops.add(target.top.roundToDouble());
      expect(target.height, greaterThanOrEqualTo(44), reason: p);
    }
    expect(tops.length, 2);
    expect(sizes.length, 1, reason: 'every name the same size');
    expect(find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right), findsNothing);
  });
  // ---- The Clock and Screensaver pages ----

  Map<String, Object?> tvConfig(WidgetTester t) => t.widget<MiniTv>(find.byType(MiniTv)).config;

  Future<void> tapCard(WidgetTester t, String title) async {
    await t.ensureVisible(find.text(title));
    await t.tap(find.text(title));
    await settle(t);
  }

  testWidgets('16 the Clock page: small or big, its size and font, live on the mini TV', (t) async {
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Clock page', compare: false);
    await settle(t);
    await t.tap(find.text('Clock').first);
    await settle(t);
    expect(find.text('Greeting and date'), findsOneWidget);
    expect(find.text('Size, position and opacity are for the big clock.'), findsOneWidget);
    expect(find.text('Change it on the Fonts page'), findsOneWidget, reason: 'the Fonts page owns every font');
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/16-editor-clock.png'));

    await tapCard(t, 'Big');
    expect(tvConfig(t)['big_clock'], isTrue);
    expect(find.text('Greeting and date'), findsNothing);
    await t.tap(find.byWidgetPredicate((w) => w is GlassSlider && w.label == 'Size'));
    await settle(t);
    expect(tvConfig(t)['big_clock_size'], isNot(ClockKeys.sizeDefault));
    // The font is chosen on the Fonts page, which the Clock page's font row opens.
    await tapCard(t, 'Change it on the Fonts page');
    expect(find.text('Only use fonts you\'re allowed to use.'), findsOneWidget);
    await t.ensureVisible(find.text('Inter').first);
    await t.tap(find.text('Inter').first);
    await settle(t);
    expect(tvConfig(t)['fonts'], {
      'clock': {'bundled': 'inter'},
    });
    await t.tap(find.text('Clock').first);
    await settle(t);
    await t.ensureVisible(find.text('Change it on the Fonts page'));
    await settle(t);
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/16b-editor-clock-big.png'));
  });

  testWidgets('16e the Clock page: glass digits, milkiness and shine, live on the mini TV', (t) async {
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the glass digits', compare: false);
    await settle(t);
    await t.tap(find.text('Clock').first);
    await settle(t);
    await tapCard(t, 'Big');
    GlassSwitch toggle(String label) =>
        t.widget<GlassSwitch>(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == label));
    toggle('Glass digits').onChanged!(true);
    await settle(t);
    expect(tvConfig(t)['big_clock_glass'], 'scene/clock-glass.jpg');
    expect(find.text('Milkiness'), findsOneWidget, reason: 'opacity is how milky the glass is');
    expect(find.text('Shine'), findsOneWidget);
    // The picture is made off the UI thread: real time for the isolate, then frames to take and decode it.
    await t.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 60 && t.widget<MiniTv>(find.byType(MiniTv)).clockGlass == null; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
    }
    expect(t.widget<MiniTv>(find.byType(MiniTv)).clockGlass, isNotNull);
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump();
    }
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/16e-editor-clock-glass.png'));
  });

  testWidgets('17 the Screensaver page: on, what it shows, the remote\'s button, and Preview on TV', (t) async {
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Screensaver page', compare: false);
    await settle(t);
    await t.tap(find.text('Screensaver').first);
    await settle(t);
    // Off by default: the remote's button and the preview still show, with why the preview can't run.
    expect(find.text('Starts after'), findsNothing);
    expect(find.text('Show it from the remote'), findsOneWidget, reason: 'the MiTV-MOOQ3 has the PatchWall button');
    expect(find.text('Turn the screensaver on to see it on the TV.'), findsOneWidget);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).idle, isFalse);

    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Screensaver'));
    await settle(t);
    await tapCard(t, 'Big clock');
    expect(tvConfig(t)['idle_fade_minutes'], SaverKeys.minutesWhenOn);
    expect(tvConfig(t)['screensaver'], 'clock');
    expect(t.widget<MiniTv>(find.byType(MiniTv)).idle, isTrue, reason: 'the mini TV shows the screensaver');
    expect(find.text('Put your changes on the TV first, then preview them.'), findsOneWidget);
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/17-editor-screensaver.png'));

    // My own photo: the picker opens, the photo is cropped here like the wallpaper's, and shows on the mini TV.
    wallpaperPicker = () async => testPhoto(bright: false);
    addTearDown(() => wallpaperPicker = () async => null);
    await tapCard(t, 'My own photo');
    for (var i = 0; i < 200 && find.text('Ready for the TV').evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 30));
    }
    expect(find.text('Ready for the TV'), findsOneWidget);
    expect(tvConfig(t)['screensaver'], 'slideshow');
    expect(t.widget<MiniTv>(find.byType(MiniTv)).saverPhoto, isNotNull);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).photo, isNull, reason: 'the wallpaper keeps the theme\'s picture');
    await t.ensureVisible(find.text('Show it from the remote'));
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Show it from the remote'));
    await settle(t);
    expect(tvConfig(t)['idle_key'], isTrue);
    expect(tvConfig(t)['idle_key_scancodes'], [580]);
    expect(find.text('Presses'), findsOneWidget);
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/17b-editor-screensaver-photo.png'));
  });

  testWidgets('17d a big Home clock: the screensaver\'s clock is off the list, and both at once offer the wallpaper', (
    t,
  ) async {
    const note = 'Your Home clock is already big; it stays on screen behind the screensaver';
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the double clock', compare: false);
    await settle(t);
    // The screensaver's clock first, then the big clock on Home: both at once, as a theme can have them.
    await t.tap(find.text('Screensaver').first);
    await settle(t);
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Screensaver'));
    await settle(t);
    await tapCard(t, 'Big clock');
    expect(tvConfig(t)['screensaver'], 'clock');
    await t.tap(find.text('Clock').first);
    await settle(t);
    await tapCard(t, 'Big');
    expect(tvConfig(t)['big_clock'], isTrue);
    expect(find.text(note), findsOneWidget, reason: 'the Clock page says so too');
    await t.tap(find.text('Screensaver').first);
    await settle(t);
    expect(find.text(note), findsOneWidget);
    expect(find.text('Use the wallpaper instead'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/17d-editor-screensaver-two-clocks.png'));

    await t.tap(find.text('Use the wallpaper instead'));
    await settle(t);
    expect(SaverLook.fromConfig(tvConfig(t)).shows, SaverShows.wallpaper);
    expect(find.text('Use the wallpaper instead'), findsNothing);
    expect(find.text('$note.'), findsOneWidget, reason: 'the one-line note stays');
    // The big clock option is greyed out and does nothing.
    final card = find.ancestor(of: find.text('Big clock'), matching: find.byType(ChoiceCard));
    expect(t.widget<ChoiceCard>(card).onTap, isNull);
    await t.tap(find.text('Big clock'), warnIfMissed: false);
    await settle(t);
    expect(SaverLook.fromConfig(tvConfig(t)).shows, SaverShows.wallpaper);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/17e-editor-screensaver-big-home-clock.png'));
  });

  testWidgets('17c without a TV: the remote\'s button and the preview say why they aren\'t here', (t) async {
    final c = DemoController(env)..scanning = true;
    await shoot(t, c, 'find tv before looking around', compare: false);
    await t.tap(find.text('Look around without a TV'));
    await settle(t);
    expect(c.demo, isTrue);
    await t.tap(find.text('Screensaver').first);
    await settle(t);
    expect(find.text('Show it from the remote'), findsNothing);
    expect(
      find.text('With a TV connected, this says whether its remote has a button that can show the screensaver.'),
      findsOneWidget,
    );
    expect(find.text('Connect a TV to see it there.'), findsOneWidget);
  });

  testWidgets('p17 the Clock page on a phone', (t) async {
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Clock page', compare: false);
    await settle(t);
    await t.tap(pageName('Clock'));
    await settle(t);
    await tapCard(t, 'Big');
    await t.drag(find.text('Position'), const Offset(0, -200));
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p17-editor-clock.png'));
  });

  testWidgets('p18 the Screensaver page on a phone, the mini TV showing it', (t) async {
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Screensaver page', compare: false);
    await settle(t);
    await t.tap(pageName('Screensaver'));
    await settle(t);
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Screensaver'));
    await settle(t);
    await tapCard(t, 'Big clock');
    await settle(t);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).idle, isTrue);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p18-editor-screensaver.png'));
  });
  // ---- The Weather page ----

  /// Places come from the recorded Open-Meteo answers in test/weather/; screenshots never ask the network.
  void fakePlaces() {
    EditorController.placeSearch = (name) async {
      final f = File('test/weather/${name.toLowerCase()}.json');
      return f.existsSync() ? parsePlaces(f.readAsStringSync()) : const [];
    };
  }

  Future<void> findPlace(WidgetTester t, String name) async {
    await t.ensureVisible(find.byType(EditableText));
    await t.enterText(find.byType(EditableText), name);
    await t.pump(const Duration(milliseconds: 450));
    await settle(t);
  }

  testWidgets('18 the Weather page: a place found by name, the weather on the mini TV, the big clock\'s line', (
    t,
  ) async {
    fakePlaces();
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Weather page', compare: false);
    await settle(t);
    await t.tap(find.text('Weather').first);
    await settle(t);
    expect(
      find.text('In degrees Celsius: the TV has no Fahrenheit setting. It moves with the clock (Clock page).'),
      findsOneWidget,
    );
    // On with no place yet asks for one.
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Weather'));
    await settle(t);
    expect(find.text('Find its place below to turn it on.'), findsOneWidget);
    expect(tvConfig(t).containsKey('weather_city'), isFalse);
    await findPlace(t, 'Springfield');
    expect(find.text('Springfield'), findsNWidgets(11), reason: 'ten places and what was typed');
    expect(find.text('Oregon, United States'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/18-editor-weather.png'));

    await tapCard(t, 'Oregon, United States');
    expect(tvConfig(t)['weather_city'], 'Springfield, Oregon, United States');
    expect(find.text('Find its place below to turn it on.'), findsNothing);
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/18b-editor-weather-on.png'));

    // Under the screensaver's clock too.
    await t.tap(find.text('Screensaver').first);
    await settle(t);
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'Screensaver'));
    await settle(t);
    await tapCard(t, 'Big clock');
    await t.tap(find.text('Weather').first);
    await settle(t);
    await t.ensureVisible(find.text('On the screensaver'));
    await t.tap(find.byWidgetPredicate((w) => w is GlassSwitch && w.label == 'On the screensaver'));
    await settle(t);
    expect(tvConfig(t)['screensaver'], 'clock_weather');
    await t.tap(find.text('Screensaver').first);
    await settle(t);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).idle, isTrue);
    expect(find.text('Big clock'), findsOneWidget, reason: 'clock_weather is still the big clock here');
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/18c-editor-screensaver-weather.png'));
    // With the big clock the weather goes on its line, and the clock starts where the longer line clears the bar.
    await t.tap(find.text('Clock').first);
    await settle(t);
    await tapCard(t, 'Big');
    expect(tvConfig(t)['big_clock_top'], 27);
    await t.tap(find.text('Weather').last);
    await settle(t);
    expect(find.text('On the big clock\'s line, after the date: 24° Partly cloudy.'), findsOneWidget);
    expect(find.text('The clock reaches the top bar'), findsNothing);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/18d-editor-weather-big-clock.png'));
  });

  testWidgets('16c a theme\'s own big clock that reaches the top bar: the limit on the mini TV and the way out', (
    t,
  ) async {
    final c = await dockTv(t);
    c.selectedTheme = ThemePack(c.selectedTheme.manifest, {
      ...c.selectedTheme.files,
      'config.json': Uint8List.fromList(
        // No name above the dock: this is about the top bar alone (16d has the name).
        utf8.encode(
          jsonEncode({...c.selectedTheme.config, 'big_clock': true, 'big_clock_size': 40, 'dock_title': false}),
        ),
      ),
    });
    await shoot(t, c, 'editor with a theme\'s big clock', compare: false);
    await settle(t);
    await t.tap(find.text('Clock').first);
    await settle(t);
    expect(t.widget<MiniTv>(find.byType(MiniTv)).clockLimit, isTrue);
    expect(find.text('The clock reaches the top bar'), findsOneWidget);
    expect(find.text('Move it to 27%'), findsOneWidget);
    expect(
      t.widget<GlassSlider>(find.byWidgetPredicate((w) => w is GlassSlider && w.label == 'Position')).allowedMin,
      27,
    );
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/16c-editor-clock-reaches-bar.png'));
    await t.ensureVisible(find.text('Move it to 27%'));
    await t.tap(find.text('Move it to 27%'));
    await settle(t);
    expect(tvConfig(t)['big_clock_top'], 27);
    expect(find.text('The clock reaches the top bar'), findsNothing);
  });

  testWidgets('16d a theme\'s big clock over the dock\'s app names: both limits on the mini TV and on the sliders', (
    t,
  ) async {
    final c = await dockTv(t);
    c.selectedTheme = ThemePack(c.selectedTheme.manifest, {
      ...c.selectedTheme.files,
      'config.json': Uint8List.fromList(
        utf8.encode(
          jsonEncode({...c.selectedTheme.config, 'big_clock': true, 'big_clock_size': 40, 'big_clock_top': 30}),
        ),
      ),
    });
    await shoot(t, c, 'editor with a theme\'s big clock over the names', compare: false);
    await settle(t);
    await t.tap(find.text('Clock').first);
    await settle(t);
    final e = t.widget<EditorScreen>(find.byType(EditorScreen)).e;
    final mini = t.widget<MiniTv>(find.byType(MiniTv));
    expect(mini.clockLimit, isTrue);
    expect(e.clockRoom.heroOut, isNotNull);
    expect(find.text('The clock reaches the app\'s name'), findsOneWidget);
    final to = e.clockClearPlace;
    final button = to.size == 40 ? 'Move it to ${to.top}%' : 'Size ${to.size}%, position ${to.top}%';
    expect(find.text(button), findsOneWidget);
    final position = t.widget<GlassSlider>(find.byWidgetPredicate((w) => w is GlassSlider && w.label == 'Position'));
    expect(position.allowedMax, e.clockBottomLimit);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/16d-editor-clock-reaches-name.png'));
    await t.ensureVisible(find.text(button));
    await t.tap(find.text(button));
    await settle(t);
    expect(tvConfig(t)['big_clock_top'], to.top);
    expect(find.text('The clock reaches the app\'s name'), findsNothing);
    expect(e.clockNotClear, isFalse);
  });

  testWidgets('10e the Glass theme: a glass dock, a tall clock, no buttons at the top', (t) async {
    final glass = env.themes.firstWhere((x) => x.manifest.id == 'glass');
    await t.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MiniTv(
          config: glass.config,
          wallpaper: wallpaperOf(glass),
          apps: MiniApps.forTv(null),
          now: DateTime(2026, 11, 18, 18, 40),
          use24h: false,
          frame: false,
          glass: (strip: glass.files[GlassLook.stripFile]!, rim: glass.files[GlassLook.rimFile]!),
          clockGlass: glass.files[ClockGlass.file],
        ),
      ),
    );
    await t.runAsync(() => precacheImage(wallpaperOf(glass), t.element(find.byType(MiniTv))));
    // The glass pictures are decoded by the engine: each step needs real time, then a frame to go on.
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump();
    }
    await t.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(MiniTv), matchesGoldenFile('goldens/10e-mini-tv-glass.png'));
  });

  testWidgets('18e a long date with the weather on ends in "…" before the top bar, as on the TV', (t) async {
    // Wednesday 18 November with the weather beside the clock: the launcher's left block stops 16 dp before the top
    // bar, so the date is cut (seen on tv-preview with Ruska).
    final ruska = env.themes.firstWhere((x) => x.manifest.id == 'ruska');
    await t.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MiniTv(
          config: {...ruska.config, 'weather_city': 'Springfield, Oregon, United States'},
          wallpaper: wallpaperOf(ruska),
          apps: MiniApps.forTv(null),
          now: DateTime(2026, 11, 18, 18, 40),
          use24h: false,
          frame: false,
        ),
      ),
    );
    await t.runAsync(() => precacheImage(wallpaperOf(ruska), t.element(find.byType(MiniTv))));
    await t.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(MiniTv), matchesGoldenFile('goldens/18e-mini-tv-weather-long-date.png'));
  });
  testWidgets('p19 the Weather page on a phone, a place chosen', (t) async {
    fakePlaces();
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Weather page', compare: false);
    await settle(t);
    await t.tap(pageName('Weather'));
    await settle(t);
    await findPlace(t, 'Delhi');
    await tapCard(t, 'National Capital Territory of Delhi, India');
    expect(tvConfig(t)['weather_city'], 'Delhi, National Capital Territory of Delhi, India');
    await Scrollable.ensureVisible(t.element(find.text('Place')));
    await settle(t);
    expect(find.text('Dusk Peaks, changed'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p19-editor-weather.png'));
  });
  // ---- The Fonts page ----

  /// "Use my own font" under the [index]th place (clock, date and weather, app names, line above the dock), with
  /// [bytes] as the file chosen, waiting until it's checked and loaded.
  Future<void> useOwnFont(WidgetTester t, int index, List<int> bytes) async {
    fontPicker = () async => Uint8List.fromList(bytes);
    addTearDown(() => fontPicker = () async => null);
    final button = find.text('Use my own font').at(index);
    await t.ensureVisible(button);
    await settle(t);
    await t.tap(button);
    for (var i = 0; i < 100 && find.text('Checking the font').evaluate().isNotEmpty || i < 3; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 30));
    }
    await settle(t);
  }

  final outfitFile = File('assets/fonts/Outfit.ttf').readAsBytesSync();

  testWidgets('19 the Fonts page: each place\'s font, my own font, a fake one refused, live on the mini TV', (t) async {
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Fonts page', compare: false);
    await settle(t);
    await t.tap(find.text('Fonts').first);
    await settle(t);
    expect(find.text('Only use fonts you\'re allowed to use.'), findsOneWidget);
    expect(find.text('Use my own font'), findsNWidgets(4));
    expect(find.text('Clock digits'), findsOneWidget, reason: 'only the clock can have them');
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/19-editor-fonts.png'));

    // Roboto Flex for the app names, and a font of my own (Outfit's file, as a stand-in) above the dock.
    // The clock's place has Roboto Flex twice: its own card and Tall's note.
    await t.ensureVisible(find.text('Roboto Flex').at(3));
    await t.tap(find.text('Roboto Flex').at(3));
    await settle(t);
    await useOwnFont(t, 3, outfitFile);
    final fonts = tvConfig(t)['fonts'] as Map;
    expect(fonts['labels'], {'bundled': 'roboto_flex'});
    expect((fonts['taglines'] as Map)['file'], matches(RegExp(r'^fonts/own-[0-9a-f]{12}\.ttf$')));
    expect(find.text('Yours'), findsNWidgets(4), reason: 'offered in every place now');
    expect(find.text('Weight'), findsOneWidget, reason: 'a variable font');
    await t.ensureVisible(find.text('Your fonts'));
    await settle(t);
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/19b-editor-fonts-own.png'));

    // A text file named .ttf is refused under the clock, and nothing changes.
    await useOwnFont(t, 0, utf8.encode('This is not a font.'));
    expect(find.textContaining('This file isn\'t a font'), findsOneWidget);
    expect((tvConfig(t)['fonts'] as Map).containsKey('clock'), isFalse);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/19c-editor-fonts-refused.png'));
  });

  testWidgets('p20 the Fonts page on a phone, my own font above the dock', (t) async {
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Fonts page', compare: false);
    await settle(t);
    await t.tap(pageName('Fonts'));
    await settle(t);
    expect(find.text('Only use fonts you\'re allowed to use.'), findsOneWidget);
    await useOwnFont(t, 3, outfitFile);
    expect(((tvConfig(t)['fonts'] as Map)['taglines'] as Map)['file'], startsWith('fonts/own-'));
    await t.ensureVisible(find.text('Line above the dock'));
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p20-editor-fonts.png'));
  });

  testWidgets('p16 Back on the editor\'s top level asks first', (t) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    await shootPhone(t, c, 'phone editor before Back', compare: false);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('Leave the editor?'), findsOneWidget);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p16-leave-editor.png'));
  });

  for (final (bar, name) in const [(48.0, 'three-button'), (24.0, 'gesture')]) {
    testWidgets('p10c editor with the $name navigation bar keeps Adjust and Put on TV above it', (t) async {
      t.view.padding = FakeViewPadding(bottom: bar);
      t.view.viewPadding = FakeViewPadding(bottom: bar);
      addTearDown(t.view.reset);
      final c = controllerAt(SetupStep.done)..editing = true;
      await shootPhone(t, c, 'p10c-editor-nav-bar', compare: name == 'three-button');
      final bottom = phone.height - bar;
      expect(t.getRect(find.text('Adjust')).bottom, lessThanOrEqualTo(bottom - Space.s));
      // In reach without scrolling, the sheet down or open.
      expect(find.text('Up to date').hitTestable(), findsOneWidget);
      await t.tap(find.text('Ruska'));
      await settle(t);
      expect(t.getRect(putOnTv).bottom, lessThanOrEqualTo(bottom - 2 * Sizes.minTap));
      expect(putOnTv.hitTestable(), findsOneWidget);
      await t.tap(pageName('Adjust'));
      await settle(t);
      expect(putOnTv.hitTestable(), findsOneWidget);
    });
  }
  for (final size in const [phone, Size(360, 640)]) {
    for (final e in setupScreens.entries) {
      testWidgets('phone: ${e.key} at $size keeps its buttons on screen', (t) async {
        await shootPhone(t, e.value(), 'phone ${e.key}', size: size, compare: false);
        expect(t.takeException(), isNull);
        final view = Offset.zero & size;
        for (final el in find.byWidgetPredicate((w) => w is AppButton).evaluate()) {
          if (Scrollable.maybeOf(el) != null) continue;
          final r = t.getRect(find.byElementPredicate((x) => x == el));
          expect(
            view.contains(r.topLeft) && view.contains(r.bottomRight - const Offset(1, 1)),
            isTrue,
            reason: '${(el.widget as AppButton).label} at $r is off the ${size.width}x${size.height} screen',
          );
        }
      });
    }
  }

  // ---- The Watchlist and Moods pages: a made-up key and TMDB, placeholder posters only ----

  /// TMDB faked, pictures drawn in code; the list, its pictures and the key are gone again after the test.
  Future<void> fakeWatchlist(WidgetTester t) async {
    final made = (await t.runAsync(() async => [for (var i = 0; i < 8; i++) placeholderPictures(i)]))!;
    WatchlistState.client = goodTmdb().client();
    var n = 0;
    WatchlistState.makePictures = (client, title) async => made[n++ % made.length];
    WatchlistState.region = 'IN';
    void clean() {
      for (final f in [
        File('${env.supportFolder.path}/watchlist.json'),
        Directory('${env.supportFolder.path}/watchlist-pictures'),
      ]) {
        if (f.existsSync()) f.deleteSync(recursive: true);
      }
    }

    clean();
    addTearDown(() async {
      await env.secrets!.delete(WatchlistState.secretName);
      clean();
    });
  }

  Finder field(String label) => find.byWidgetPredicate((w) => w is GlassField && w.semanticLabel == label);
  Finder toggle(String label) => find.byWidgetPredicate((w) => w is GlassSwitch && w.label == label);

  Future<void> saveKey(WidgetTester t) async {
    await t.enterText(field('TMDB key'), fakeV3);
    await Scrollable.ensureVisible(t.element(find.text('Save key')), alignment: 0.5);
    await settle(t);
    await t.tap(find.text('Save key'));
    await settle(t);
  }

  Future<void> addTitles(WidgetTester t, List<String> words) async {
    for (final w in words) {
      await t.ensureVisible(field('Search TMDB for a title'));
      await t.enterText(field('Search TMDB for a title'), w);
      await settle(t);
      while (find.text('Add').evaluate().isNotEmpty) {
        await t.ensureVisible(find.text('Add').first);
        await t.tap(find.text('Add').first);
        await settle(t);
      }
    }
    await t.enterText(field('Search TMDB for a title'), '');
    await settle(t);
  }

  testWidgets('20 the Watchlist page: no key, then a key, titles added, live on the mini TV', (t) async {
    await fakeWatchlist(t);
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Watchlist page', compare: false);
    await settle(t);
    await t.tap(find.text('Watchlist').first);
    await settle(t);
    expect(find.textContaining('make a free account at themoviedb.org'), findsOneWidget);
    expect(
      find.textContaining('This product uses the TMDB API but is not endorsed or certified by TMDB.'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/20-editor-watchlist-no-key.png'));

    await saveKey(t);
    expect(find.text('The key works.'), findsOneWidget);
    expect(find.textContaining(fakeV3), findsNothing, reason: 'shown masked only');
    expect(find.text('•••••••• cdef'), findsOneWidget);
    await Scrollable.ensureVisible(t.element(toggle('Watchlist')), alignment: 0.5);
    await settle(t);
    await t.tap(toggle('Watchlist'));
    await settle(t);
    expect(find.text('Cut-outs can be made in TV Setup on a Mac (macOS 14 or newer).'), findsOneWidget);
    await addTitles(t, ['the', 'orbit', 'laugh', 'harbour']);
    final tv = t.widget<MiniTvShelf>(find.byType(MiniTvShelf));
    expect(tv.shows, ShelfShows.watchlist);
    expect((tv.config[WatchlistKeys.items] as List).map((i) => (i as Map)['title']), [
      'The Night Garden',
      'The Long Case',
      'Orbit Nine',
      'Laugh Lines',
      'Harbour Lights',
    ]);
    await t.ensureVisible(find.text('Orbit Nine'));
    await t.tap(find.text('Orbit Nine'));
    await settle(t);
    expect(t.widget<MiniTvShelf>(find.byType(MiniTvShelf)).picked, 'movie-900002');
    expect(find.text('These changes aren\'t on the TV yet.'), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(find.text('Cut out the character'), findsNothing);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/20b-editor-watchlist.png'));

    // The mood cards, from the same titles.
    await t.tap(find.text('Moods').first);
    await settle(t);
    await t.tap(toggle('Mood cards'));
    await settle(t);
    final deck = t.widget<MiniTvShelf>(find.byType(MiniTvShelf));
    expect(deck.shows, ShelfShows.deck);
    expect(deck.config[WatchlistKeys.deckHeading], Moods.heading);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/21-editor-moods.png'));

    // Credits: the app's name first, TMDB's notice and logo last and small.
    await t.tap(find.text('Credits and privacy'));
    await settle(t);
    expect(find.text('This product uses the TMDB API but is not endorsed or certified by TMDB.'), findsWidgets);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/22-credits.png'));
  });

  /// Opens a page of the phone editor's sheet by name.
  Future<void> openPhonePage(WidgetTester t, String name) async {
    await t.tap(find.text(name).first);
    await settle(t);
  }

  testWidgets('p21 the Watchlist and Moods pages on a phone', (t) async {
    await fakeWatchlist(t);
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Watchlist page', compare: false);
    await settle(t);
    await t.tap(pageName('Watchlist'));
    await settle(t);
    await saveKey(t);
    await Scrollable.ensureVisible(t.element(toggle('Watchlist')), alignment: 0.5);
    await settle(t);
    await t.tap(toggle('Watchlist'));
    await settle(t);
    await addTitles(t, ['the', 'orbit', 'static']);
    await t.ensureVisible(find.text('Your watchlist'));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.text('Cut-outs can be made in TV Setup on a Mac (macOS 14 or newer).'), findsOneWidget);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p21-editor-watchlist.png'));
    await t.tap(pageName('Moods'));
    await settle(t);
    await t.tap(toggle('Mood cards'));
    await settle(t);
    expect(t.widget<MiniTvShelf>(find.byType(MiniTvShelf)).shows, ShelfShows.deck);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p22-editor-moods.png'));
  });

  testWidgets('a character cut out on a Mac: found, picked, moved; not offered elsewhere', (t) async {
    await fakeWatchlist(t);
    final figures = (await t.runAsync(() async => [for (var i = 0; i < 4; i++) placeholderFigure(i, w: 200, h: 400)]))!;
    WatchlistState.client = picturesTmdb().client();
    final scene = (await t.runAsync(() async => WatchPictures.scene(placeholderPicture(2, w: 320, h: 180))))!;
    WatchlistState.cutter = _StillCutter(figures, scene);
    addTearDown(() => WatchlistState.cutter = CutOutMaker());
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the cut-outs', compare: false);
    await settle(t);
    await t.tap(find.text('Watchlist').first);
    await settle(t);
    await saveKey(t);
    await Scrollable.ensureVisible(t.element(toggle('Watchlist')), alignment: 0.5);
    await settle(t);
    await t.tap(toggle('Watchlist'));
    await settle(t);
    await addTitles(t, ['the', 'orbit', 'laugh', 'harbour']);
    expect(find.textContaining('Cut-outs can be made in TV Setup on a Mac'), findsNothing);
    await t.ensureVisible(find.text('Orbit Nine'));
    await t.tap(find.text('Orbit Nine'));
    await settle(t);
    await t.ensureVisible(find.text('Cut out the character'));
    await settle(t);
    await t.tap(find.text('Cut out the character'));
    await settle(t);
    expect(find.textContaining('Pick one.'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Cut-out 2 of 4'));
    await settle(t);
    MiniTvShelf shelf() => t.widget<MiniTvShelf>(find.byType(MiniTvShelf));
    Map<Object?, Object?> item() =>
        (shelf().config[WatchlistKeys.items] as List).cast<Map>().firstWhere((i) => i['key'] == 'movie-900002');
    expect(item()['image'], 'watchlist/movie-900002.png');
    expect(shelf().figures.keys, ['movie-900002']);

    // Dragged on the mini TV: it moves by as much as the pointer did.
    final x = item()['x'] as double, bottom = item()['bottom'] as double;
    final tv = t.getSize(find.byType(MiniTvShelf));
    await t.drag(find.byType(MiniTvShelf), Offset(-tv.width * 0.1, -tv.height * 0.05), touchSlopX: 0, touchSlopY: 0);
    await settle(t);
    expect(item()['x'] as double, closeTo(x - 0.1, 0.02));
    expect(item()['bottom'] as double, lessThan(bottom));
    // A slider under the title moves the figure, never the title's place in the list.
    final order = [for (final i in (shelf().config[WatchlistKeys.items] as List).cast<Map>()) i['key']];
    final size = find.byWidgetPredicate((w) => w is GlassSlider && w.label == 'Size of the cut-out');
    await t.ensureVisible(size);
    await settle(t);
    await t.dragFrom(t.getTopLeft(size) + const Offset(70, 20), const Offset(60, 0));
    await settle(t);
    expect(t.widget<GlassSlider>(size).value, greaterThan(100));
    expect([for (final i in (shelf().config[WatchlistKeys.items] as List).cast<Map>()) i['key']], order);
    await t.tap(find.text('Reset size and place'));
    await settle(t);
    expect(item()['x'], x);
    await Scrollable.ensureVisible(t.element(find.text('Character')), alignment: 0.1);
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/20e-editor-watchlist-cut-out.png'));

    await t.ensureVisible(find.text('Back to the poster'));
    await t.tap(find.text('Back to the poster'));
    await settle(t);
    expect(item()['image'], 'watchlist/movie-900002.jpg');

    // No one in its pictures.
    WatchlistState.cutter = _StillCutter(const [], scene);
    await t.ensureVisible(find.text('Laugh Lines'));
    await t.tap(find.text('Laugh Lines'));
    await settle(t);
    await t.ensureVisible(find.text('Cut out the character'));
    await settle(t);
    await t.tap(find.text('Cut out the character'));
    await settle(t);
    expect(find.text('No character found in its pictures, so the poster stays.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  /// A TMDB account with a watchlist (the fake's), for Import my TMDB watchlist. Never polled: the test presses
  /// I've approved it.
  Future<FakeAccount> fakeAccount(WidgetTester t) async {
    await fakeWatchlist(t);
    final account = FakeAccount(appToken: fakeToken)
      ..movies = [sampleTitles[0], sampleTitles[1], sampleTitles[5]]
      ..shows = [sampleTitles[2], sampleTitles[7]];
    final good = goodTmdb();
    WatchlistState.client = TmdbClient(get: (u, h) => account.get(u, h, good.answer), send: account.send);
    WatchlistState.openPage = (u) async => true;
    WatchlistState.approvalPoll = const Duration(hours: 1);
    addTearDown(() async => env.secrets!.delete(TmdbClient.userSecret));
    return account;
  }

  Future<void> saveToken(WidgetTester t) async {
    await t.enterText(field('TMDB key'), fakeToken);
    await Scrollable.ensureVisible(t.element(find.text('Save key')), alignment: 0.5);
    await settle(t);
    await t.tap(find.text('Save key'));
    await settle(t);
  }

  testWidgets('20c Import my TMDB watchlist: approve in the browser, a blocked site, then imported', (t) async {
    final account = await fakeAccount(t);
    account.blockedHosts.add(TmdbClient.siteHost);
    final c = await dockTv(t);
    await shoot(t, c, 'editor before the Watchlist page', compare: false);
    await settle(t);
    await t.tap(find.text('Watchlist').first);
    await settle(t);
    await saveToken(t);
    await addTitles(t, ['harbour', 'orbit']);
    await t.scrollUntilVisible(find.text('Import my TMDB watchlist'), 200, scrollable: find.byType(Scrollable).last);
    await settle(t);
    await t.tap(find.text('Import my TMDB watchlist'));
    await settle(t);
    expect(find.text('Approve this app on themoviedb.org'), findsOneWidget);
    expect(find.text('themoviedb.org doesn\'t load on this network'), findsOneWidget);
    expect(find.textContaining('JioFiber'), findsOneWidget);
    await t.ensureVisible(find.text('Your TMDB watchlist'));
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/20c-editor-watchlist-tmdb-approve.png'));

    account.approved.add(account.issued.single);
    await t.tap(find.text('I\'ve approved it'));
    await settle(t);
    expect(find.text('Signed in to TMDB'), findsOneWidget);
    expect(find.text('Added 4 titles from your TMDB watchlist; 1 title was already here.'), findsOneWidget);
    expect(t.widget<MiniTvShelf>(find.byType(MiniTvShelf)).config[WatchlistKeys.items], hasLength(6));
    expect(find.textContaining(fakeUserToken), findsNothing);
    expect(find.textContaining(fakeAccountId), findsNothing);
    await t.ensureVisible(find.text('Your TMDB watchlist'));
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/20d-editor-watchlist-tmdb-imported.png'));

    await t.tap(find.text('Sign out of TMDB'));
    await settle(t);
    expect(find.text('Import my TMDB watchlist'), findsOneWidget);
    expect(await env.secrets!.read(TmdbClient.userSecret), isNull);
  });

  testWidgets('p21b Import my TMDB watchlist on a phone', (t) async {
    final account = await fakeAccount(t);
    final c = await dockTv(t);
    await shootPhone(t, c, 'phone editor before the Watchlist page', compare: false);
    await settle(t);
    await openPhonePage(t, 'Watchlist');
    await saveToken(t);
    await t.scrollUntilVisible(find.text('Import my TMDB watchlist'), 200, scrollable: find.byType(Scrollable).last);
    await settle(t);
    await t.tap(find.text('Import my TMDB watchlist'));
    await settle(t);
    expect(find.textContaining('Private DNS'), findsOneWidget);
    await t.ensureVisible(find.text('Cancel').last);
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p21b-editor-watchlist-tmdb-approve.png'));
    account.approved.add(account.issued.single);
    await Scrollable.ensureVisible(t.element(find.text('I\'ve approved it')), alignment: 0.5);
    await settle(t);
    await t.tap(find.text('I\'ve approved it'));
    await settle(t);
    expect(find.text('Added 5 titles from your TMDB watchlist.'), findsOneWidget);
    await Scrollable.ensureVisible(t.element(find.text('Your TMDB watchlist')), alignment: 0.05);
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p21c-editor-watchlist-tmdb-imported.png'));
  });

  // ---- TV Monitor ----

  /// A TV for TV Monitor: Netflix in front with nothing playing, the theme's picture as its screen.
  Future<(DemoController, MonitorTv)> monitorTv(WidgetTester t, {MonitorTv? tv}) async {
    final c = controllerAt(SetupStep.done)..editing = true;
    final m = tv ?? MonitorTv();
    m.screen ??= (await t.runAsync(() async {
      final jpg = img.decodeJpg(env.defaultTheme.files['wallpaper.jpg']!)!;
      return Uint8List.fromList(img.encodePng(img.copyResize(jpg, width: 960)));
    }))!;
    c
      ..monitorTv = m
      ..appLabels = const {
        'com.netflix.ninja': 'Netflix',
        'in.startv.hotstar': 'JioHotstar',
        'com.spotify.tv.android': 'Spotify',
      };
    return (c, m);
  }

  /// Two readings, so the rates show.
  Future<void> readings(WidgetTester t, [int n = 2]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(seconds: 3));
    }
    await settle(t);
  }

  testWidgets('23 TV Monitor on a computer: what is on the TV, Stop only after a confirm', (t) async {
    final (c, tv) = await monitorTv(t);
    await shoot(t, c, 'editor before TV Monitor', compare: false);
    await settle(t);
    expect(tv.commands, isEmpty, reason: 'nothing is read before the page opens');
    await t.tap(find.text('TV Monitor'));
    await readings(t);
    expect(find.text('Netflix'), findsWidgets);
    expect(find.text('Nothing playing'), findsOneWidget);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/23-tv-monitor.png'));

    // Stop asks first; Cancel changes nothing.
    await t.tap(find.widgetWithText(AppButton, 'Stop').first);
    await settle(t);
    expect(find.text('Stop Netflix?'), findsOneWidget);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/23b-tv-monitor-confirm-stop.png'));
    await t.tap(find.text('Cancel'));
    await settle(t);
    expect(tv.stopped, isEmpty);

    await t.tap(find.widgetWithText(AppButton, 'Stop').first);
    await settle(t);
    await t.tap(find.widgetWithText(AppButton, 'Stop').last);
    await readings(t);
    expect(tv.stopped, ['com.netflix.ninja']);
    expect(find.text('Stopped Netflix. About 120 MB more is free.'), findsOneWidget);
    expect(tv.screencaps, 0);

    // Leaving the page stops the readings.
    await t.tap(find.text('Theme'));
    await settle(t);
    final sent = tv.commands.length;
    await readings(t, 5);
    expect(tv.commands.length, sent);
  });

  testWidgets('23c TV Monitor holds every button while something plays', (t) async {
    final (c, tv) = await monitorTv(t);
    tv.media = MediaKind.playing;
    await shoot(t, c, 'editor before TV Monitor', compare: false);
    await settle(t);
    await t.tap(find.text('TV Monitor'));
    await readings(t);
    expect(find.text('Playing in Netflix'), findsOneWidget);
    expect(find.textContaining('wait until nothing plays'), findsOneWidget);
    for (final b in t.widgetList<AppButton>(find.widgetWithText(AppButton, 'Stop'))) {
      expect(b.onPressed, isNull);
    }
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/23c-tv-monitor-playing.png'));
  });

  testWidgets('23d the TV\'s screen, only when asked and shown only here', (t) async {
    final (c, tv) = await monitorTv(t, tv: MonitorTv(front: 'com.gathin.tvhome'));
    await shoot(t, c, 'editor before TV Monitor', compare: false);
    await settle(t);
    await t.tap(find.text('TV Monitor'));
    await readings(t);
    expect(find.widgetWithText(AppButton, 'Restart Home'), findsOneWidget);
    expect(tv.screencaps, 0);
    await t.tap(find.text('Show the TV\'s screen'));
    await settle(t);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await settle(t);
    expect(tv.screencaps, 1);
    expect(find.text('The TV\'s screen'), findsWidgets);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/23d-tv-monitor-screen.png'));
  });

  testWidgets('23e the Memory and Storage bars nearly full: amber above 80 %, red above 90 %', (t) async {
    final (c, _) = await monitorTv(
      t,
      tv: MonitorTv()
        ..cachedKB = 200000
        ..diskFreeKB = 600000,
    );
    await shoot(t, c, 'editor before TV Monitor', compare: false);
    await settle(t);
    await t.tap(find.text('TV Monitor'));
    await readings(t);
    final meters = t.widgetList<Meter>(find.byType(Meter)).toList();
    expect(meters.map((m) => Meter.colorFor(m.used)), [Palette.meterAmber, Palette.meterRed]);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/23e-tv-monitor-nearly-full.png'));
  });

  testWidgets('p23 TV Monitor on a phone, opened from More, closed by Back', (t) async {
    final (c, tv) = await monitorTv(t);
    await shootPhone(t, c, 'phone editor before TV Monitor', compare: false);
    await settle(t);
    await t.tap(find.bySemanticsLabel('More'));
    await settle(t);
    await t.tap(find.text('TV Monitor'));
    await readings(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p23-tv-monitor.png'));

    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('Home screen'), findsOneWidget);
    final sent = tv.commands.length;
    await readings(t, 5);
    expect(tv.commands.length, sent);
  });

  testWidgets('p23b a model that gives less: those rows hidden, one line each', (t) async {
    final (c, tv) = await monitorTv(
      t,
      tv: MonitorTv()
        ..wifi = false
        ..temperature = false
        ..sharedCache = false
        ..screen = Uint8List(0),
    );
    tv.screen = null;
    await shootPhone(t, c, 'phone editor before TV Monitor', compare: false);
    await settle(t);
    await t.tap(find.bySemanticsLabel('More'));
    await settle(t);
    await t.tap(find.text('TV Monitor'));
    await readings(t, 12);
    await t.tap(find.text('Show the TV\'s screen'));
    await settle(t);
    expect(find.text('This TV doesn\'t share its Wi-Fi signal.'), findsOneWidget);
    expect(find.text('This TV doesn\'t share a picture of its screen.'), findsOneWidget);
    expect(find.text('Clear cache'), findsNothing);
    expect(tv.commands.last, isNot(contains('@@wifi')));
    await t.drag(find.byType(Scrollable).last, const Offset(0, -500));
    await settle(t);
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/p23b-tv-monitor-rows-hidden.png'));
  });
}

/// A page's name in the phone sheet's picker (not the same words on a page).
Finder pageName(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.button == true && w.properties.label == label && w.properties.hint != null,
);

/// Screenshots never talk to a TV.
class _NoTv implements TvShell {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
