// The Dock page's changes: dock_apps, app_colors and dock_taglines read and written the way the launcher reads them,
// the glow colour taken from a picture as the launcher takes it, and only config.json sent for them.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/editor/app_art_images.dart';
import 'package:tvsetup/editor/app_colour.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/mini_apps.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/app_pictures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SetupEnvironment env;
  setUpAll(() async {
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-dock'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  EditorController demo() => EditorController(SetupController(env)..openDemo());
  Map<String, dynamic> sent(EditorController e) =>
      jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;
  List<String> dockOnTv(EditorController e) => [for (final a in e.apps.take(e.dockPlaces)) a.package];

  group('the launcher\'s reading of the keys', () {
    test('dock_apps: a list of names; anything else leaves the launcher\'s own', () {
      expect(DockKeys.appsOf([' a.b ', '', 3, 'c.d']), ['a.b', 'c.d']);
      expect(DockKeys.appsOf(const []), isEmpty, reason: 'an empty list is an empty dock');
      expect(DockKeys.appsOf('a.b'), MiniApps.dockApps);
      expect(DockKeys.appsOf(null), MiniApps.dockApps);
    });

    test('app_colors: an object or a list of package=colour, bad entries skipped one by one', () {
      expect(DockKeys.colorsOf({'a.b': '#E50914', 'c.d': 'red', 'e.f': '#80112233'}), {
        'a.b': const Color(0xFFE50914),
        'e.f': const Color(0xFF112233),
      });
      expect(DockKeys.colorsOf(['a.b=#000001', 'nonsense', 'a.b=#000002']), {'a.b': const Color(0xFF000002)});
      expect(DockKeys.colorsOf(42), isEmpty);
    });
  });

  group('glow colour from a picture (AppAdapter.vividColor)', () {
    Uint8List pixels(List<List<int>> rgba) => Uint8List.fromList([for (final p in rgba) ...p]);

    test('the most saturated pixel that isn\'t dark, lifted', () {
      final c = AppColour.vivid(
        pixels([
          [20, 20, 20, 255],
          [200, 30, 30, 255], // red, the pick
          [90, 90, 120, 255],
          [40, 0, 0, 255], // saturated but too dark to win
        ]),
      );
      expect(c, const Color(0xFFC80D0D), reason: 'saturation 0.85 lifted by 1.1, brightness kept');
    });

    test('a white or grey picture gives its average, at least 55 % bright', () {
      expect(
        AppColour.vivid(
          pixels([
            [255, 255, 255, 255],
          ]),
        ),
        const Color(0xFFFFFFFF),
      );
      expect(
        AppColour.vivid(
          pixels([
            [10, 10, 10, 255],
            [30, 30, 30, 255],
          ]),
        ),
        const Color(0xFF8C8C8C),
      );
      expect(
        AppColour.vivid(
          pixels([
            [200, 0, 0, 0],
          ]),
        ),
        const Color(0xFF8C8C8C),
        reason: 'see-through counts as black',
      );
    });

    test('decoded from the TV\'s PNG, alongside the picture', () async {
      final pictures = await appPictures(MiniApps.forTv(null).take(2).toList());
      final images = AppArtImages();
      addTearDown(images.dispose);
      await images.update(pictures);
      expect(images.colors.keys, pictures.keys);
      // The second is a 128 px icon in Netflix's red with a white ring: the red wins.
      final red = images.colors['com.netflix.ninja']!;
      expect((red.r * 255).round(), greaterThan(200));
      expect((red.g * 255).round(), lessThan(40));
    });
  });

  group('editing the dock', () {
    test('reorder, add and take out: dock_apps in the new order, and the mini TV follows', () {
      final e = demo();
      expect(e.dock, MiniApps.dockApps);
      expect(e.hasOverrides, isFalse);
      e.moveInDock(1, 0); // Netflix first
      expect(e.dock.take(2), ['com.netflix.ninja', 'com.google.android.youtube.tv']);
      expect(sent(e)['dock_apps'], e.dock);
      expect(dockOnTv(e).first, 'com.netflix.ninja');
      e.removeFromDock('com.amazon.amazonvideo.livingroom');
      expect(e.dock, isNot(contains('com.amazon.amazonvideo.livingroom')));
      // The free places take the TV's first other apps by name (fill_dock): Disney+, then Google Play Store.
      expect(dockOnTv(e).last, 'com.android.vending');
      e.addToDock('org.xbmc.kodi');
      expect(e.dock.last, 'org.xbmc.kodi');
      expect(e.picked, 'org.xbmc.kodi', reason: 'an added app is picked');
      expect(e.unsent, isTrue);
      // Back to the launcher's own list: no change left.
      e.removeFromDock('org.xbmc.kodi');
      e.addToDock('com.amazon.amazonvideo.livingroom');
      e.moveInDock(0, 1);
      expect(e.dock, MiniApps.dockApps);
      expect(e.hasOverrides, isFalse);
      expect(sent(e).containsKey('dock_apps'), isFalse);
    });

    test('an app the TV doesn\'t have stays in the list, takes no place, and can be taken out', () {
      final c = SetupController(env)
        ..homeApps = ['com.netflix.ninja', 'com.google.android.youtube.tv', 'org.videolan.vlc'];
      final e = EditorController(c);
      final entries = e.dockEntries;
      expect([for (final d in entries) (d.app.package, d.onTv, d.inDock)].take(3), [
        ('com.google.android.youtube.tv', true, true),
        ('com.netflix.ninja', true, true),
        ('in.startv.hotstar', false, false),
      ]);
      expect([for (final a in e.notInDock) a.package], ['org.videolan.vlc']);
    });

    test('glow colour: chosen by hand into app_colors, back to the picture\'s by taking it out', () {
      final e = demo();
      const yt = 'com.google.android.youtube.tv';
      expect(e.glowOf(yt), MiniApps.of(yt).color, reason: 'a letter tile glows in its own colour');
      e.setGlow(yt, const Color(0xFF1DB954));
      expect(sent(e)['app_colors'], {yt: '#1DB954'});
      expect(e.apps.first.glowColor, const Color(0xFF1DB954), reason: 'the mini TV glows in it at once');
      expect(e.apps.first.color, MiniApps.of(yt).color, reason: 'the letter tile keeps its colour');
      e.setGlow(yt, null);
      expect(sent(e).containsKey('app_colors'), isFalse);
      expect(e.hasOverrides, isFalse);
    });

    test('a picture\'s own colour is the glow unless one is chosen', () async {
      final c = SetupController(env)..homeApps = MiniApps.dockApps;
      final e = EditorController(c);
      final pictures = await appPictures(MiniApps.forTv(MiniApps.dockApps));
      await e.art.update(pictures);
      final netflix = e.apps[1];
      expect(netflix.glowColor, e.art.colors['com.netflix.ninja']);
      e.setGlow('com.netflix.ninja', const Color(0xFF3D5AFE));
      expect(e.apps[1].glowColor, const Color(0xFF3D5AFE));
    });

    test('lines above the dock: typed with blanks, sent without them', () {
      final e = demo();
      const nf = 'com.netflix.ninja';
      e.setLines(nf, ['']);
      expect(e.linesOf(nf), [''], reason: 'a new line stays while it is blank');
      expect(e.hasOverrides, isFalse, reason: 'a blank line changes nothing on the TV');
      e.setLines(nf, ['  Say my name. ', '', 'Bella ciao.']);
      expect(sent(e)['dock_taglines'], {
        nf: ['Say my name.', 'Bella ciao.'],
      });
      expect(e.config['dock_taglines'], isNotNull, reason: 'the mini TV shows it');
      e.setLines(nf, []);
      expect(sent(e).containsKey('dock_taglines'), isFalse);
      expect(e.draft().check(), isEmpty);
    });

    test('Reset drops dock changes too, lines being typed included', () {
      final e = demo();
      e.moveInDock(0, 3);
      e.setLines('com.netflix.ninja', ['One', '']);
      e.reset();
      expect(e.dock, MiniApps.dockApps);
      expect(e.linesOf('com.netflix.ninja'), isEmpty);
    });

    test('each theme keeps its own dock', () {
      final c = SetupController(env)..openDemo();
      final e = EditorController(c);
      e.moveInDock(0, 3);
      e.chooseTheme(env.themes[1]);
      expect(e.dock, MiniApps.dockApps);
      e.chooseTheme(env.themes[0]);
      expect(e.dock.last, 'com.google.android.youtube.tv');
    });

    test('the mini TV focuses the picked dock app on the Dock page only', () {
      final e = demo();
      e.pick('in.startv.hotstar');
      expect(e.tvFocus, 0, reason: 'the Theme page keeps focus on the first app');
      e.showPage(EditorPage.dock);
      expect(e.tvFocus, 2);
      e.removeFromDock('in.startv.hotstar');
      expect(e.picked, MiniApps.dockApps.first, reason: 'a taken-out app is no longer picked');
      expect(e.tvFocus, 0);
    });
  });

  group('Put on TV', () {
    test('a theme with all three dock keys passes the theme check', () {
      final e = demo();
      e.moveInDock(0, 1);
      e.setGlow('com.netflix.ninja', const Color(0xFF1DB954));
      e.setLines('com.netflix.ninja', ['Still watching?']);
      expect(sent(e).keys, containsAll(['dock_apps', 'app_colors', 'dock_taglines']));
      expect(e.draft().check(), isEmpty);
    });

    test('a dock change sends config.json alone, and the log says which keys changed', () async {
      final c = SetupController(env)..openDemo();
      final e = EditorController(c);
      e.moveInDock(0, 1);
      e.setGlow('com.netflix.ninja', const Color(0xFFFFFFFF));
      final before = c.selectedTheme;
      final plan = Installer.themePlan(e.draft(), before.sums);
      expect(plan.send, ['config.json'], reason: 'the wallpaper is already there');
      await e.putOnTv(); // no TV in demo mode: it stops, but says first what it would change
      expect(c.log.lines.any((l) => l.contains('config.json changes: dock_apps, app_colors')), isTrue);
    });
  });
}
