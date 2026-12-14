import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/home_layout.dart';
import 'package:tvsetup/editor/home_look.dart';
import 'package:tvsetup/editor/mini_apps.dart';
import 'package:tvsetup/editor/mini_tv.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'package:tvsetup/editor/app_art_images.dart';

import 'support/app_pictures.dart';
import 'support/fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SetupEnvironment env;
  setUpAll(() async {
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-editor'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  Adjustment adj(String key) => adjustments.firstWhere((a) => a.key == key);
  Map<String, dynamic> config(EditorController e) =>
      jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;

  test('shows the theme\'s value, else the launcher\'s default', () {
    final e = EditorController(SetupController(env)); // Dusk Peaks: no dock_opacity, focus_overshoot false
    expect(e.valueOf(adj('dock_opacity')), 100);
    expect(e.valueOf(adj('columns')), 5);
    expect(e.valueOf(adj('focus_overshoot')), isTrue, reason: '"Calm focus" is on when overshoot is off');
    expect(e.unsent, isFalse, reason: 'what setup put on the TV is already there');
  });

  test('changes go into config.json, and setting a value back removes the override', () {
    final e = EditorController(SetupController(env));
    e.set(adj('columns'), 6);
    e.set(adj('focus_overshoot'), false); // Calm focus off
    expect(config(e)['columns'], 6);
    expect(config(e)['focus_overshoot'], isTrue);
    expect(config(e)['wallpaper'], isTrue, reason: 'the theme\'s own keys stay');
    expect(e.unsent, isTrue);
    e.set(adj('columns'), 5);
    e.set(adj('focus_overshoot'), true);
    expect(e.hasOverrides, isFalse);
    expect(e.unsent, isFalse);
  });

  test('each theme keeps its own changes; Reset drops them', () {
    final c = SetupController(env);
    final e = EditorController(c);
    e.set(adj('dock_opacity'), 50);
    e.chooseTheme(env.themes[1]);
    expect(e.valueOf(adj('dock_opacity')), 70, reason: 'Ruska sets 70 itself');
    e.chooseTheme(env.themes[0]);
    expect(e.valueOf(adj('dock_opacity')), 50);
    e.reset();
    expect(e.valueOf(adj('dock_opacity')), 100);
  });

  test('the draft still passes the theme checks', () {
    final e = EditorController(SetupController(env));
    for (final a in adjustments) {
      e.set(a, a.kind == AdjustKind.toggle ? !(e.valueOf(a) as bool) : a.min);
    }
    expect(e.draft().check(), isEmpty);
  });

  test('without a TV, Put on TV says so in plain words', () async {
    final e = EditorController(SetupController(env));
    e.set(adj('columns'), 7);
    await e.putOnTv();
    expect(e.send, SendState.failed);
    expect(e.sendMessage, contains('isn\'t connected'));
    expect(e.unsent, isTrue);
  });

  test('without a TV: the editor works, but there is nothing to send to', () async {
    final c = SetupController(env)..openDemo();
    expect([c.demo, c.editing, c.connected, c.scanning], [true, true, false, false]);
    final e = EditorController(c);
    expect(
      e.apps.map((a) => a.package).take(MiniApps.dockApps.length),
      MiniApps.dockApps,
      reason: 'the launcher\'s own dock apps',
    );
    expect(
      e.apps.map((a) => a.package).skip(MiniApps.dockApps.length),
      containsAll(['com.spotify.tv.android', 'org.xbmc.kodi']),
    );
    e.set(adj('columns'), 6);
    e.chooseTheme(env.themes[1]);
    expect(e.config['dock_opacity'], 70);
    await e.putOnTv();
    expect(e.send, SendState.failed, reason: 'even if asked, nothing reaches a TV');
    c.closeEditor();
    expect([c.demo, c.editing], [false, false]);
  });

  test('the launcher\'s rules for config values: defaults, ranges, colours', () {
    final d = HomeLook.fromConfig(const {});
    expect(
      [d.columns, d.dockOpacity, d.ambientGlow, d.appGlow, d.focusOvershoot, d.alwaysShowNames],
      [5, 100, true, false, true, false],
    );
    // Out of range or the wrong type: ignored, not clamped (Config.integer, Config.bool).
    final odd = HomeLook.fromConfig(const {'columns': 9, 'dock_opacity': 20, 'app_glow': 'yes'});
    expect([odd.columns, odd.dockOpacity, odd.appGlow], [5, 100, false]);
    expect(HomeLook.fromConfig(const {'background_color': '#8007080D'}).background, const Color(0xFF07080D));
    expect(
      HomeLook.fromConfig(const {
        'dock_taglines': ['a.b=First', 'a.b=Second', 'bad'],
      }).dockTaglines,
      {
        'a.b': ['First', 'Second'],
      },
    );
  });

  test('the mini TV shows the TV\'s apps in the launcher\'s order', () {
    // tv-preview's answer to the LEANBACK_LAUNCHER query, cut short.
    final info = DeviceInfo.parse('''
@@apps
3 activities found:
  Activity #0:
    priority=3 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=false
    com.android.tv.settings/.MainSettings
  Activity #1:
    priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=false
    com.netflix.ninja/pub.Show
    com.gathin.tvhome/.MainActivity
    com.mediatek.wwtv.tvcenter/stand.Player
    org.videolan.vlc/.StartActivity
    com.google.android.youtube.tv/com.google.android.apps.youtube.tv.activity.ShellActivity
''');
    expect(info.tvApps, [
      'com.android.tv.settings',
      'com.netflix.ninja',
      'com.gathin.tvhome',
      'com.mediatek.wwtv.tvcenter',
      'org.videolan.vlc',
      'com.google.android.youtube.tv',
    ]);
    // dock_apps first in their order, then the rest by name; never the launcher or the Live TV app.
    expect(MiniApps.forTv(info.tvApps).map((a) => a.name), ['YouTube', 'Netflix', 'Settings', 'Videolan']);
    expect(MiniApps.forTv(null).map((a) => a.name), ['YouTube', 'Netflix', 'JioHotstar', 'Prime Video']);
    // The TV's own labels name the tiles and set the second row's order, ignoring case; the dock keeps its order.
    final labels = {
      'com.android.tv.settings': 'zettings',
      'org.videolan.vlc': 'VLC',
      'com.netflix.ninja': 'Netflix TV',
    };
    expect(MiniApps.forTv(info.tvApps, labels: labels).map((a) => a.name), [
      'YouTube',
      'Netflix TV',
      'VLC',
      'zettings',
    ]);
    expect(MiniApps.forTv(info.tvApps, labels: labels).first.color, MiniApps.of('com.google.android.youtube.tv').color);
    // Launcher 2.9's own list is what Home shows, the other launcher of the family too; never this app's launcher.
    final home = ['com.gathin.tvhome', 'com.netflix.ninja', 'io.github.sanskar_singh111.tvhome', 'org.videolan.vlc'];
    expect(
      MiniApps.forTv(
        home,
        labels: {'com.gathin.tvhome': 'Home', 'org.videolan.vlc': 'VLC'},
        fromHome: true,
      ).map((a) => a.name),
      ['Netflix', 'Home', 'VLC'],
    );
  });

  test('the dock sits where the launcher puts it on a 1080p TV', () {
    // Measured on tv-preview with five apps per row: cards 139.5 x 78.5 dp from 79 dp, the dock's top at 382.5 dp,
    // the band from 57 to 902.5 dp and 368.5 to 475 dp.
    final l = HomeLayout.of(const HomeLook(), appCount: 10);
    expect(l.cards.first, const Rect.fromLTWH(79, 382.5, 139.5, 78.5));
    expect(l.cards[1].left, 244.5);
    expect(l.band, const Rect.fromLTRB(57, 368.5, 902.5, 475));
    expect(HomeLayout.spanBorders(5, 1656), [0, 331, 662, 993, 1324, 1656]); // the spare pixel goes last
    // More apps per row: smaller tiles, the same band rules.
    final eight = HomeLayout.of(const HomeLook(columns: 8), appCount: 8);
    expect(eight.cards.length, 8);
    expect(eight.cards.first.width, lessThan(100));
  });

  testWidgets('switching theme draws pictures baked ahead, and bakes nothing in that frame', (t) async {
    await loadFonts();
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final dusk = env.themes.firstWhere((x) => x.manifest.id == 'dusk-peaks');
    final ruska = env.themes.firstWhere((x) => x.manifest.id == 'ruska');
    ImageProvider wall(ThemePack x) => MemoryImage(x.files['wallpaper.jpg']!);
    final duskWall = wall(dusk), ruskaWall = wall(ruska);
    Widget at(ThemePack x, ImageProvider w, ImageProvider other, ThemePack otherTheme) =>
        miniTvAt(x.config, wallpaper: w, preload: [(config: otherTheme.config, wallpaper: other)]);
    await t.pumpWidget(at(dusk, duskWall, ruskaWall, ruska));
    // The editor opens; decoding and baking run in the background.
    for (var i = 0; i < 40; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump(const Duration(milliseconds: 16));
    }
    final before = Map.of(miniTvPaints);
    expect(before['bake glass'] ?? 0, greaterThanOrEqualTo(2), reason: 'Ruska\'s glass in each app\'s colour too');

    await t.pumpWidget(at(ruska, ruskaWall, duskWall, dusk));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    await t.pump();
    final since = {
      for (final k in miniTvPaints.keys)
        if ((miniTvPaints[k] ?? 0) != (before[k] ?? 0)) k: miniTvPaints[k]! - (before[k] ?? 0),
    };
    expect(since.keys.where((k) => k.startsWith('bake') || k.endsWith('unbaked')), isEmpty, reason: '$since');
    expect(since['wallpaper'], greaterThanOrEqualTo(1), reason: 'the new wallpaper was drawn');
    // Closing the mini TV stops what's left of the preloading.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('an Adjust change repaints only its own layer and bakes nothing new', (t) async {
    await loadFonts();
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final ruska = env.themes.firstWhere((x) => x.manifest.id == 'ruska').config;
    await t.pumpWidget(miniTvAt(ruska));
    await t.runAsync(() => precacheImage(ruskaWallpaper, t.element(find.byType(MiniTv))));
    await t.pumpAndSettle();
    final before = Map.of(miniTvPaints);

    for (final o in [30, 45, 60, 75, 90, 100]) {
      await t.pumpWidget(miniTvAt({...ruska, 'dock_opacity': o}));
    }
    Map<String, int> since() => {
      for (final k in {...before.keys, ...miniTvPaints.keys})
        if ((miniTvPaints[k] ?? 0) != (before[k] ?? 0)) k: (miniTvPaints[k] ?? 0) - (before[k] ?? 0),
    };
    expect(since(), {'dock': 6}, reason: 'six dock opacities: six dock repaints, nothing else');

    // Calm focus off: focus glides to the next app and back with the launcher's swing. Only the glass moves and the
    // two tiles zoom; the wallpaper, header and glow stay as they were, and nothing is baked again.
    before
      ..clear()
      ..addAll(miniTvPaints);
    await t.pumpWidget(miniTvAt({...ruska, 'dock_opacity': 100, 'focus_overshoot': true}));
    for (var i = 0; i < 150; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    final first = since();
    expect(first.keys.toSet().difference({'glass', 'dock', 'hero', 'bake glass'}), isEmpty, reason: '$first');
    expect(first['bake glass'] ?? 0, lessThanOrEqualTo(1), reason: 'one slab in the next app\'s colour, once');
    expect(first['glass'], greaterThan(60), reason: 'the glass moves every frame of the glide');

    // Calm focus back on: the same glide, critically damped, with every picture already baked.
    before
      ..clear()
      ..addAll(miniTvPaints);
    await t.pumpWidget(miniTvAt({...ruska, 'dock_opacity': 100, 'focus_overshoot': false}));
    for (var i = 0; i < 150; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    final second = since();
    expect(second.keys.toSet(), {'glass', 'dock', 'hero'}, reason: '$second');
  });

  testWidgets('the TV\'s app pictures arrive in one repaint, and focus and Adjust bake nothing for them', (t) async {
    await loadFonts();
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final ruska = env.themes.firstWhere((x) => x.manifest.id == 'ruska').config;
    await t.pumpWidget(miniTvAt(ruska));
    await t.runAsync(() => precacheImage(ruskaWallpaper, t.element(find.byType(MiniTv))));
    await t.pumpAndSettle();
    final images = AppArtImages();
    addTearDown(images.dispose);
    await t.runAsync(() async => images.update(await appPictures(MiniApps.forTv(null))));
    expect(images.images.length, MiniApps.dockApps.length);

    var before = Map.of(miniTvPaints);
    Map<String, int> since() => {
      for (final k in {...before.keys, ...miniTvPaints.keys})
        if ((miniTvPaints[k] ?? 0) != (before[k] ?? 0)) k: (miniTvPaints[k] ?? 0) - (before[k] ?? 0),
    };
    await t.pumpWidget(miniTvAt(ruska, art: images.images));
    await t.pump();
    expect(since(), {'dock': 1}, reason: 'the pictures arrive: the dock repaints once, nothing else');

    before = Map.of(miniTvPaints);
    for (final o in [30, 60, 100]) {
      await t.pumpWidget(miniTvAt({...ruska, 'dock_opacity': o}, art: images.images));
    }
    expect(since(), {'dock': 3});

    before = Map.of(miniTvPaints);
    await t.pumpWidget(miniTvAt({...ruska, 'dock_opacity': 100, 'focus_overshoot': true}, art: images.images));
    for (var i = 0; i < 150; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    final glide = since();
    expect(glide.keys.toSet().difference({'glass', 'dock', 'hero', 'bake glass'}), isEmpty, reason: '$glide');
    expect(glide['bake glass'] ?? 0, lessThanOrEqualTo(1));
  });
}

/// The mini TV on its own, at the editor's size, with a theme's config as edited.
/// One picture for every pump, as the editor's AssetImage is: a new one each time would count as another wallpaper.
final ruskaWallpaper = MemoryImage(File('assets/themes/ruska/wallpaper.jpg').readAsBytesSync());

Widget miniTvAt(
  Map<String, Object?> config, {
  ImageProvider? wallpaper,
  List<({Map<String, Object?> config, ImageProvider? wallpaper})> preload = const [],
  Map<String, ui.Image> art = const {},
}) => MediaQuery(
  data: const MediaQueryData(size: Size(1440, 900)),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: SizedBox(
        width: 880,
        child: MiniTv(
          config: config,
          wallpaper: wallpaper ?? ruskaWallpaper,
          apps: MiniApps.forTv(null),
          preload: preload,
          art: art,
          now: DateTime(2026, 11, 9, 20, 15),
        ),
      ),
    ),
  ),
);
