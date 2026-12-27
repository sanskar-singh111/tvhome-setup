// Start from this TV: what a TV has is read into the editor whole and goes back unchanged but for what the person
// changed; another phone, TV Studio or the TV itself changing it meanwhile is noticed before anything is written; and
// moving from TV Studio's launcher brings everything along, with TV Studio's own files never touched. On a fake TV
// that runs the app's real commands (support/sh_tv.dart), with made-up titles and pictures.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart' show loadShippedTheme, shippedThemes;
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_choice.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/tv_theme.dart';
import 'package:tvsetup/core/watchlist.dart';
import 'package:tvsetup/core/watchlist_tv.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/font_look.dart';
import 'package:tvsetup/editor/watchlist_state.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/photos.dart';
import 'support/posters.dart';
import 'support/sh_tv.dart';
import 'support/studio_theme.dart';
import 'watchlist_test.dart' show fakeV3, goodTmdb;

const studio = 'com.gathin.tvhome';
final ours = LauncherInfo.current.package;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<ThemePack> themes;
  setUpAll(() async {
    themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    WatchlistState.client = goodTmdb().client();
    var n = 0;
    WatchlistState.makePictures = (client, t) async => placeholderPictures(n++);
  });

  Map<String, String> sums(Map<String, Uint8List> files) => {
    for (final e in files.entries) e.key: md5.convert(e.value).toString(),
  };
  Map<String, String> onTv(ShTv tv, [String? package]) => sums(tv.files(package ?? ours))..remove('theme_revision');

  ShTv studioTv({int titles = 4}) => ShTv(home: '$studio/.MainActivity')..put(studio, studioTheme(titles: titles));

  /// One phone: its own folder, so its own list and cache.
  Future<SetupController> phone(ShTv tv, {Directory? folder}) async {
    final c = SetupController(
      SetupEnvironment(
        supportFolder: folder ?? Directory.systemTemp.createTempSync('tvsetup-phone'),
        secrets: MemorySecretStore(),
        launcher: LauncherInfo.current,
        launcherApk: Uint8List(1),
        themes: themes,
        openLink: linksTo(tv),
      ),
    );
    addTearDown(c.dispose);
    await c.connect(const FoundTv(host: '192.168.1.50', port: 5555, name: 'TV', by: FoundBy.typed));
    await c.goReview();
    expect(c.step, SetupStep.review, reason: '${c.checkError}\n${c.log.lines.join('\n')}');
    return c;
  }

  Future<EditorController> editorOn(SetupController c) async {
    await c.makeChanges();
    expect(c.failure, isNull);
    expect(c.step, SetupStep.done);
    c.openEditor();
    final e = EditorController(c);
    addTearDown(e.dispose);
    expect(await e.loadFromTv(), isTrue, reason: c.log.lines.join('\n'));
    return e;
  }

  Future<void> put(EditorController e, {bool anyway = false}) async {
    await e.putOnTv(anyway: anyway);
    expect(e.changedOnTv, isNull);
    expect(e.send, SendState.sent, reason: e.sendMessage);
  }

  Map<String, Object?> without(Map<String, Object?> c, String key) => {...c}..remove(key);

  test('TV Studio\'s launcher is Home: found, kept by default, and all of it comes across', () async {
    final tv = studioTv();
    final before = onTv(tv, studio);
    final c = await phone(tv);
    expect(
      c.foundTheme!.summary(themes),
      'Found on this TV: 4 watchlist titles, 6 mood titles, 6 dock apps, your own clock font, your own wallpaper',
    );
    expect(c.themeChoice, ThemeChoice.keep);
    expect(c.plan.map((p) => p.id), contains('copytheme'));
    expect(c.plan.map((p) => p.id), isNot(contains('theme')));

    final e = await editorOn(c);
    expect(tv.home, startsWith('$ours/'));
    expect(onTv(tv), before, reason: 'file for file');
    expect(onTv(tv, studio), before, reason: 'TV Studio\'s own files are only read');

    // The editor shows it.
    expect(e.theme.fromTv, isTrue);
    expect(c.themes.first, same(e.theme));
    expect(e.unsent, isFalse);
    expect(e.dock, hasLength(6));
    expect(e.config['columns'], 6);
    expect(e.weatherLook.city, 'Springfield');
    expect(e.config['wallpaper'], isTrue, reason: 'the scene stands as its wallpaper here');
    expect(ThemePack.pictureSize(e.theme.wallpaper!), (1920, 1080));
    final clock = e.fontLook[FontPlace.clock]!;
    expect(clock.font, TvFont.theme);
    expect(clock.drawnTheme, isTrue, reason: 'the mini TV draws the TV\'s own font');
    expect(e.watch.titles.map((t) => t.tmdb.title), ['Figure 0', 'Figure 1', 'Figure 2', 'Figure 3']);
    expect(e.watch.cards.map((m) => '${m.name} ${m.titles.length}'), [
      'Comedy 3',
      'Rainy day 5',
      'Anything at all 6',
      'Horror 0',
      'Sci-fi 0',
      'Action 0',
      'Crime 0',
      'Drama 0',
    ]);
    expect(e.watch.files['watchlist/movie-910001.png'], studioTheme()['watchlist/movie-910001.png']);
    expect(e.watch.appNameOf(e.watch.titles[1]), 'Example Stream');

    // Nothing changed: nothing to send, nothing to delete, config.json byte for byte.
    final plan = Installer.themePlan(e.draft(), tv.installed ? sums(tv.files(ours)) : null);
    expect(plan.send, isEmpty);
    expect(plan.delete, isEmpty);
  });

  test('changing one thing sends that alone', () async {
    final tv = studioTv();
    final e = await editorOn(await phone(tv));
    final before = tv.config(ours), files = onTv(tv);
    final glow = adjustments.firstWhere((a) => a.key == 'app_glow');
    e.set(glow, true);
    expect(e.unsent, isTrue);
    final plan = Installer.themePlan(e.draft(), sums(tv.files(ours)));
    expect(plan.send, ['config.json']);
    expect(plan.delete, isEmpty);
    await put(e);
    expect(e.unsent, isFalse);
    final after = tv.config(ours);
    expect(after['app_glow'], true);
    expect(canonicalJson(without(after, 'app_glow')), canonicalJson(without(before, 'app_glow')));
    expect(onTv(tv)..remove('config.json'), files..remove('config.json'));

    // Apps per row moves the icons, so the glass behind them is made again; nothing else is.
    e.set(adjustments.first, 7);
    await put(e);
    final now = onTv(tv);
    expect([
      for (final f in {...now.keys, ...files.keys})
        if (f != 'config.json' && now[f] != files[f]) f,
    ], unorderedEquals(['scene/glass.jpg', 'scene/glass-rim.png']));
  });

  test('a new title is a poster on a page of its own; TV Studio\'s cut-outs stay word for word', () async {
    final tv = studioTv();
    final e = await editorOn(await phone(tv));
    final before = tv.config(ours);
    await e.watch.saveKey(fakeV3);
    await e.watch.add(sampleTitles[1]); // Orbit Nine: Sci-fi and Action
    await put(e);
    final after = tv.config(ours);
    final items = after['watchlist_items'] as List, was = before['watchlist_items'] as List;
    expect(jsonEncode(items.take(4).toList()), jsonEncode(was));
    final added = items.last as Map;
    expect(added['image'], 'watchlist/movie-900002.jpg');
    expect(added['page'], 2);
    expect(after['mood_deck_titles'] as List, hasLength(7));
    final moods = {for (final m in after['mood_deck_moods'] as List) (m as Map)['name']: m['titles'] as List};
    expect(moods['Anything at all'], hasLength(7));
    expect(moods['Sci-fi'], ['movie-900002']);
    expect(moods['Rainy day'], hasLength(5));
    for (final p in WatchlistKeys.pathsIn(after)) {
      expect(tv.files(ours).keys, contains(p));
    }
  });

  test('another phone, or a reinstalled app, starts from what the first one put on', () async {
    final tv = studioTv();
    final a = await editorOn(await phone(tv));
    a.set(adjustments.first, 7);
    await put(a);
    final before = onTv(tv);

    final c = await phone(tv);
    expect(c.themeChoice, ThemeChoice.keep);
    expect(c.plan.map((p) => p.id), contains('keeptheme'));
    final b = await editorOn(c);
    expect(onTv(tv), before);
    expect(b.unsent, isFalse);
    expect(b.config['columns'], 7);
    expect(b.watch.titles, hasLength(4));
    b.setWallpaperDim(20);
    await put(b);
    expect(tv.config(ours)['columns'], 7);
    expect(tv.config(ours)['wallpaper_dim'], 20);
    expect(tv.config(ours)['watchlist_items'] as List, hasLength(4));
  });

  test('a list made in TV Setup reads back as it was on another phone, and grows on its own page', () async {
    final tv = ShTv();
    final a = await editorOn(await phone(tv));
    expect(a.theme.manifest.id, 'dusk-peaks', reason: 'one of ours as it comes: no theme of the TV\'s own');
    expect(a.setup.tvTheme, isNull);
    await a.watch.saveKey(fakeV3);
    for (final t in sampleTitles.take(3)) {
      await a.watch.add(t);
    }
    a.watch
      ..set(WatchlistKeys.watchlist, true)
      ..set(WatchlistKeys.deck, true);
    await put(a);
    final before = tv.config(ours);

    final c = await phone(tv);
    expect(c.foundTheme!.summary(themes), 'Found on this TV: 3 watchlist titles, 3 mood titles, the Dusk Peaks theme');
    final b = await editorOn(c);
    expect(b.theme.manifest.id, 'dusk-peaks');
    expect(b.unsent, isFalse);
    expect(canonicalJson(b.watch.config), canonicalJson({for (final k in WatchlistKeys.configKeys) k: ?before[k]}));
    await b.watch.saveKey(fakeV3);
    await b.watch.add(sampleTitles[3]);
    final items = b.watch.config['watchlist_items'] as List;
    expect(items.map((i) => (i as Map)['page']), [0, 0, 0, 0]);
    expect(items.map((i) => (i as Map)['x']), [0.215, 0.405, 0.595, 0.785]);
  });

  test('changed on the TV meanwhile: nothing is written, it says what, and Reload keeps both', () async {
    final tv = studioTv();
    final a = await editorOn(await phone(tv)), b = await editorOn(await phone(tv));
    b.setWallpaperDim(30);
    b.watch.set(WatchlistKeys.heading, 'From phone B');
    b.watch.remove('tv-910002');
    await put(b);
    final theirs = onTv(tv);

    a.set(adjustments.first, 7);
    a.watch.move(0, 2);
    await a.putOnTv();
    expect(a.changedOnTv, ['the watchlist', 'the mood cards', 'the wallpaper']);
    expect(a.send, SendState.idle);
    expect(onTv(tv), theirs, reason: 'nothing was written');

    expect(await a.loadFromTv(), isTrue);
    expect(a.unsent, isTrue);
    expect(a.wallpaperDim, 30);
    expect(a.config['columns'], 7);
    expect(a.watch.titles.map((t) => t.key), ['movie-910003', 'movie-910001', 'tv-910004']);
    await put(a);
    final after = tv.config(ours);
    expect(after['columns'], 7);
    expect(after['wallpaper_dim'], 30);
    expect(after['watchlist_heading'], 'From phone B');
    expect((after['mood_deck_titles'] as List).map((t) => (t as Map)['key']), isNot(contains('tv-910002')));
  });

  test('a change already sent isn\'t put back over what another phone made of it', () async {
    final tv = studioTv();
    final a = await editorOn(await phone(tv));
    a.set(adjustments.first, 7);
    await put(a);
    final b = await editorOn(await phone(tv));
    b.set(adjustments.first, 4);
    await put(b);
    a.setWallpaperDim(10);
    await a.putOnTv();
    expect(a.changedOnTv, ['the dock']);
    await a.loadFromTv();
    expect(a.config['columns'], 4);
    expect(a.wallpaperDim, 10);
  });

  test('Put mine on anyway replaces what changed', () async {
    final tv = studioTv();
    final a = await editorOn(await phone(tv)), b = await editorOn(await phone(tv));
    b.setWallpaperDim(30);
    await put(b);
    a.set(adjustments.first, 7);
    await a.putOnTv();
    expect(a.changedOnTv, ['the wallpaper']);
    await put(a, anyway: true);
    expect(tv.config(ours)['wallpaper_dim'], isNull);
    expect(tv.config(ours)['columns'], 7);
  });

  test('titles taken off on the TV: said before Put on TV, off after Reload, and the TV\'s note is emptied', () async {
    final tv = studioTv();
    final e = await editorOn(await phone(tv));
    tv.put(ours, {'watchlist_removed.json': utf8.encode('{"removed":[{"key":"movie-910001","title":"x"}]}')});
    e.set(adjustments.first, 7);
    await e.putOnTv();
    expect(e.changedOnTv, ['1 title taken off on the TV']);
    expect(tv.config(ours)['columns'], 6);
    await e.loadFromTv();
    expect(e.watch.titles.map((t) => t.key), isNot(contains('movie-910001')));
    await put(e);
    final after = tv.config(ours);
    expect(jsonEncode(after), isNot(contains('movie-910001')));
    expect(after['columns'], 7);
    expect(tv.files(ours).keys, isNot(contains('watchlist_removed.json')));
    expect(tv.files(ours).keys.where((f) => f.contains('movie-910001')), isEmpty);
  });

  test('titles taken off on TV Studio\'s launcher stay off after the move', () async {
    final tv = studioTv()..put(studio, {'watchlist_removed.json': utf8.encode('{"removed":[{"key":"tv-910002"}]}')});
    final before = onTv(tv, studio);
    final c = await phone(tv);
    expect(c.foundTheme!.summary(themes), contains('3 watchlist titles, 5 mood titles'));
    final e = await editorOn(c);
    expect(jsonEncode(tv.config(ours)), isNot(contains('"tv-910002"')));
    expect(e.watch.titles, hasLength(3));
    expect(e.unsent, isFalse);
    expect(onTv(tv, studio), before);
  });

  test('Start fresh replaces it with the pick, once, and Undo everything gives TV Studio\'s launcher back', () async {
    final tv = studioTv();
    final before = onTv(tv, studio);
    final folder = Directory.systemTemp.createTempSync('tvsetup-phone');
    final c = await phone(tv, folder: folder);
    c.answerTheme(ThemeChoice.replace);
    expect(c.plan.map((p) => p.id), contains('theme'));
    final e = await editorOn(c);
    expect(e.theme.manifest.id, 'dusk-peaks');
    expect(e.unsent, isFalse);
    expect(tv.files(ours).keys, isNot(contains('watchlist/movie-910001.png')));
    expect(await c.undoEverything(removeLauncher: true), isNull);
    expect(tv.home, '$studio/.MainActivity');
    expect(onTv(tv, studio), before);

    // The same phone again: keeping is the default, whatever was answered before.
    final again = await phone(tv, folder: folder);
    expect(again.themeChoice, ThemeChoice.keep);
  });

  test('a theme that was on our launcher is put back whole by Undo everything', () async {
    final tv = ShTv(home: '$ours/com.gathin.tvhome.MainActivity')
      ..installed = true
      ..put(ours, studioTheme());
    final before = onTv(tv);
    final c = await phone(tv);
    final e = await editorOn(c);
    e.chooseTheme(themes[1]);
    expect(e.replacesTvTheme, isTrue, reason: 'it asks first');
    await put(e);
    expect(tv.config(ours)['scene'], isNull);
    expect(
      tv.config(ours)['watchlist_items'] as List,
      hasLength(4),
      reason: 'the watchlist is the same on every theme',
    );
    // The TV's theme is still a pick here, to go back to.
    e.chooseTheme(c.themes.first);
    await put(e);
    expect(onTv(tv), before);
    e.chooseTheme(themes[1]);
    await put(e);
    expect(await c.undoEverything(removeLauncher: false), isNull);
    expect(onTv(tv), before);
  });

  test('a photo of the person\'s own takes the scene\'s place, and Reset brings it back', () async {
    final tv = studioTv();
    final e = await editorOn(await phone(tv));
    await e.usePhoto(testPhoto(sideways: false));
    await put(e);
    final after = tv.config(ours);
    expect(after['scene'], isNull);
    expect(after['wallpaper'], isTrue);
    expect(tv.files(ours).keys, contains('wallpaper.jpg'));
    expect(tv.files(ours).keys, isNot(contains('scene/sky.jpg')));
    e.reset();
    await put(e);
    expect(tv.config(ours)['scene'], isNotNull);
    expect(onTv(tv), onTv(tv, studio));
  });

  test('a connection that drops while the files are read starts over; a second read is from this device', () async {
    final photo = testPhoto(sideways: false);
    final tv = studioTv()..put(studio, {'wallpaper.jpg': photo});
    final folder = Directory.systemTemp.createTempSync('tvsetup-phone');
    final c = await phone(tv, folder: folder);
    tv.cutReads = 1;
    final e = await editorOn(c);
    expect(e.watch.files, isNotEmpty);
    bool transfers(String cmd) => cmd.contains('@@end') && cmd.contains('wc -c < "\$f"');
    expect(tv.commands.where(transfers), isNotEmpty);
    tv.commands.clear();
    final again = await editorOn(await phone(tv, folder: folder));
    final read = tv.commands.where(transfers).single;
    expect(
      RegExp("'([^']+)'").allMatches(read.split(' in ')[1].split('; do')[0]).map((m) => m[1]),
      unorderedEquals(['fonts/robotoflex.ttf', 'wallpaper.jpg']),
    );
    expect(again.unsent, isFalse);
    // A photo or a font may be the person's own: this device never saves one.
    final kept = [for (final f in Directory('${folder.path}/tv-files').listSync()) f.uri.pathSegments.last];
    expect(kept, isNotEmpty);
    expect(kept, isNot(contains(md5.convert(photo).toString())));
    expect(kept, isNot(contains(onTv(tv)['fonts/robotoflex.ttf'])));
  });

  test('when it can\'t be read, the editor says so and Put on TV sends nothing', () async {
    final tv = studioTv();
    final c = await phone(tv);
    await c.makeChanges();
    c.openEditor();
    final e = EditorController(c);
    addTearDown(e.dispose);
    tv.cutReads = 100;
    final before = onTv(tv);
    expect(await e.loadFromTv(), isFalse);
    expect(e.tvLoad, TvLoad.failed);
    expect(e.canKeepEditing, isFalse);
    await e.putOnTv();
    expect(e.send, SendState.failed);
    expect(onTv(tv), before);
  });

  test('nothing about the titles goes to the log', () async {
    final tv = studioTv();
    final e = await editorOn(await phone(tv));
    e.watch.remove('movie-910001');
    await put(e);
    expect(e.setup.log.lines.join('\n'), isNot(contains('Figure')));
    expect(e.setup.log.lines.join('\n'), isNot(contains('Springfield')));
  });

  group('the lists', () {
    final config = jsonDecode(utf8.decode(studioTheme()['config.json']!)) as Map<String, Object?>;
    Map<String, Object?> watch(Map<String, Object?> c) => {
      for (final e in c.entries)
        if (WatchlistKeys.configKeys.contains(e.key)) e.key: e.value,
    };
    WatchlistData read() => WatchlistData.fromTv(watch(config));
    List<Map<String, Object?>> items(WatchlistData d) =>
        TvLists.maps(WatchlistKeys.config(d, const {})['watchlist_items']);

    test('as read, and as kept on this device, they are word for word what the TV has', () {
      final d = read();
      expect(canonicalJson(WatchlistKeys.config(d, const {})), canonicalJson(watch(config)));
      final kept = WatchlistData.fromJson(jsonDecode(jsonEncode(d.toJson())));
      expect(canonicalJson(WatchlistKeys.config(kept, const {})), canonicalJson(watch(config)));
    });

    test('switched off, they still go back whole', () {
      final off = {...watch(config), 'watchlist': false, 'mood_deck': false};
      expect(canonicalJson(WatchlistKeys.config(WatchlistData.fromTv(off), const {})), canonicalJson(off));
    });

    test('taking one off closes the gap on its page; every figure keeps its size, row and feet', () {
      final d = read()..removeTitle('tv-910002');
      final now = items(d), was = {for (final i in TvLists.maps(config['watchlist_items'])) i['key']: i};
      expect(now.map((i) => i['key']), ['movie-910001', 'movie-910003', 'tv-910004']);
      expect(now.map((i) => i['page']), [0, 0, 1]);
      expect(now.map((i) => i['x']), [0.31, 0.69, 0.61]);
      for (final i in now) {
        for (final k in ['row', 'bottom', 'height', 'image', 'effect', 'uri']) {
          expect(i[k], was[i['key']]![k], reason: k);
        }
      }
    });

    test('moving one keeps the places on the page', () {
      final d = read();
      d.titles.insert(0, d.titles.removeAt(2));
      expect(items(d).map((i) => (i['key'], i['x'])), [
        ('movie-910003', 0.177),
        ('movie-910001', 0.55),
        ('tv-910002', 0.823),
        ('tv-910004', 0.61),
      ]);
    });

    test('a page left empty goes', () {
      final d = read();
      for (final k in studioKeys.take(3)) {
        d.removeTitle(k);
      }
      expect(items(d).map((i) => (i['key'], i['page'])), [('tv-910004', 0)]);
    });

    test('another app opens the title at its search; the rest of it stays', () {
      final d = read();
      d.titles[0] = d.titles[0].copyWith(app: 'com.sonyliv');
      final c = WatchlistKeys.config(d, const {});
      final i = TvLists.maps(c['watchlist_items']).first, m = TvLists.maps(c['mood_deck_titles']).first;
      for (final t in [i, m]) {
        expect(t['package'], 'com.sonyliv');
        expect(t['uri'], contains('sonyliv.com/search'));
        expect(t.containsKey('extras'), isFalse);
      }
      expect(i['effect'], 'spider_sense');
      d.titles[0] = d.titles[0].copyWith(app: 'com.netflix.ninja');
      expect(canonicalJson(WatchlistKeys.config(d, const {})), canonicalJson(watch(config)));
    });

    test('a list this device had before is put aside, not mixed in or lost', () {
      final mine = WatchlistData(titles: [WatchTitle(sampleTitles[0], app: 'com.netflix.ninja')]);
      final d = WatchlistMerge.merge(mine, watch(config), tvId: 'tv-a');
      expect(d.titles, hasLength(4));
      expect(d.aside.map((t) => t.key), ['movie-900001']);
      expect(canonicalJson(WatchlistKeys.config(d, const {})), canonicalJson(watch(config)));
      // Kept across a restart, and after the TV is read again.
      final again = WatchlistMerge.merge(
        WatchlistData.fromJson(jsonDecode(jsonEncode(d.toJson()))),
        watch(config),
        tvId: 'tv-a',
      );
      expect(again.aside, hasLength(1));
    });

    test('a TV without lists leaves this device\'s as it is', () {
      final mine = WatchlistData(titles: [WatchTitle(sampleTitles[0])], settings: {'watchlist': true});
      final d = WatchlistMerge.merge(mine, const {'keep_watching': true}, tvId: 'tv-a');
      expect(d.titles.map((t) => t.key), ['movie-900001']);
      expect(d.settings, {'watchlist': true, 'keep_watching': true});
    });

    test('both sides changed: each side\'s changes stay', () {
      final base = watch(config);
      final here = WatchlistMerge.merge(WatchlistData(), base, tvId: 'tv-a')
        ..titles.add(WatchTitle(sampleTitles[0], app: 'com.netflix.ninja'))
        ..removeTitle('movie-910003');
      here.tv!.moods[0].titles.remove('tv-910002');
      here.settings['watchlist_heading'] = 'Mine';
      final there = WatchlistKeys.config(read()..removeTitle('tv-910004'), const {})..['mood_deck_heading'] = 'Theirs';
      final d = WatchlistMerge.merge(here, there, tvId: 'tv-a');
      expect(d.titles.map((t) => t.key), ['movie-910001', 'tv-910002', 'movie-900001']);
      expect(d.settings['watchlist_heading'], 'Mine');
      expect(d.settings['mood_deck_heading'], 'Theirs');
      expect(d.tv!.moods[0].titles, ['movie-910001', 'movie-920002']);
    });
  });

  test('a transfer that isn\'t whole gives only its whole files', () {
    final out = BytesBuilder()
      ..add(utf8.encode('@@       3\n'))
      ..add([10, 64, 64])
      ..add(utf8.encode('@@-1\n@@5\nab'));
    final files = TvThemeReader.parse(out.takeBytes(), ['a', 'b', 'c']);
    expect(files.keys, ['a']);
    expect(files['a'], [10, 64, 64]);
  });
}
