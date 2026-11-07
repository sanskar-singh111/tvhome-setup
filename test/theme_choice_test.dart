import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_choice.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/setup/theme_question.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/backdrop.dart';

import 'core_test.dart' show deviceDump;
import 'support/fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const launcher = LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26);
  late SetupEnvironment env;
  setUpAll(loadFonts);
  setUp(() async {
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-choice'),
      secrets: MemorySecretStore(),
      launcher: launcher,
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  group('pictures already on the TV', () {
    test('counts only pictures a theme apply would replace, and not our own', () {
      final ours = env.themes.first;
      final p = ExistingPictures.from({
        'config.json': 'a',
        'theme_revision': 'b',
        'memory_care.json': 'c',
        'wallpaper.jpg': ours.sums['wallpaper.jpg']!, // our own wallpaper: not theirs
        'logos/netflix.png': '1',
        'logos/youtube.png': '2',
        'logos/prime.png': '3',
        'watchlist/a.jpg': '4',
        'watchlist/b.png': '5',
        'wallpaper/scene.jpg': '6',
      }, env.themes);
      expect(p.count, 6);
      expect(p.kinds, ['logos', 'watchlist', 'wallpapers']);
      expect(p.kindsText, 'logos, watchlist and wallpapers');
      expect(p.worthAsking, isTrue);
    });

    test('a TV with only our theme, or nothing, isn\'t asked', () {
      final ours = env.themes.first;
      expect(ExistingPictures.from({'wallpaper.jpg': ours.sums['wallpaper.jpg']!}, env.themes).worthAsking, isFalse);
      expect(ExistingPictures.from({}, env.themes).worthAsking, isFalse);
    });

    test('a folder the shell can\'t read is still asked about', () {
      final p = ExistingPictures.from(null, env.themes);
      expect(p.readable, isFalse);
      expect(p.worthAsking, isTrue);
    });
  });

  test('the answer is remembered per TV, across runs', () {
    final a = ThemeChoices(env.supportFolder)..remember('tv-a', ThemeChoice.keep);
    a.remember('tv-b', ThemeChoice.replace);
    final again = ThemeChoices(env.supportFolder);
    expect(again.of('tv-a'), ThemeChoice.keep);
    expect(again.of('tv-b'), ThemeChoice.replace);
    expect(again.of('tv-c'), isNull);
  });

  test('the TV id is the same on every run', () {
    final info = DeviceInfo.parse(deviceDump());
    expect(Installer.tvIdOf(info), Installer.tvIdOf(DeviceInfo.parse(deviceDump())));
    expect(Installer.tvIdOf(info), matches(RegExp(r'^[0-9a-f]{12}$')));
  });

  SetupController controllerWithPictures() {
    final c = SetupController(env)
      ..profile = DeviceProfile(DeviceInfo.parse(deviceDump(launcherLine: '    versionName=2.5')), launcher)
      ..existingPictures = const ExistingPictures(count: 281, kinds: ['mood cards', 'watchlist', 'logos'])
      ..step = SetupStep.done; // a page that doesn't start a network scan
    return c;
  }

  test('keeping the theme takes it out of the plan; replacing puts it back', () {
    final c = controllerWithPictures();
    expect(c.needsThemeQuestion, isTrue);
    c.answerTheme(ThemeChoice.keep);
    expect(c.needsThemeQuestion, isFalse);
    expect(c.keepingTheme, isTrue);
    expect(ThemeChoices(env.supportFolder).of(Installer.tvIdOf(c.profile!.info)), ThemeChoice.keep);
    final i = Installer(
      tv: _NoTv(),
      profile: c.profile!,
      launcher: launcher,
      apk: Uint8List(1),
      theme: null,
      backupFolder: c.backupFolder,
      log: c.log,
    );
    final ids = i.plan(remoteSums: const {}, keeping: c.existingPictures).map((p) => p.id).toList();
    expect(ids, contains('keeptheme'));
    expect(ids, isNot(contains('theme')));
  });

  Future<bool?> ask(WidgetTester t, SetupController c, Future<void> Function() answer) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(TvSetupApp(env: env, controller: c, a11y: const A11yPrefs(reduceMotion: true)));
    bool? result;
    askThemeQuestion(t.element(find.byType(WallpaperBackdrop)), c).then((r) => result = r);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 60)); // the route is built on the frame after the push
    }
    expect(find.text('Replace your TV\'s theme?'), findsOneWidget);
    await answer();
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
    return result;
  }

  testWidgets('Keep my current theme says no and is remembered', (t) async {
    final c = controllerWithPictures();
    final r = await ask(t, c, () => t.tap(find.text('Keep my current theme')));
    expect(r, isFalse);
    expect(c.themeChoice, ThemeChoice.keep);
  });

  testWidgets('Replace it says yes and is remembered', (t) async {
    final c = controllerWithPictures();
    final r = await ask(t, c, () => t.tap(find.text('Replace it')));
    expect(r, isTrue);
    expect(c.themeChoice, ThemeChoice.replace);
    expect(c.needsThemeQuestion, isFalse);
  });

  testWidgets('Keep is the default: Enter keeps', (t) async {
    final c = controllerWithPictures();
    final r = await ask(t, c, () => t.sendKeyEvent(LogicalKeyboardKey.enter));
    expect(r, isFalse);
    expect(c.themeChoice, ThemeChoice.keep);
  });

  testWidgets('closing the dialog decides nothing, so it asks again', (t) async {
    final c = controllerWithPictures();
    final r = await ask(t, c, () => t.sendKeyEvent(LogicalKeyboardKey.escape));
    expect(r, isFalse);
    expect(c.themeChoice, isNull);
    expect(c.needsThemeQuestion, isTrue);
  });
}

class _NoTv implements TvShell {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
