// Characters cut out on a Mac: they stand and are sent exactly as TV Studio's are, picking and moving one changes only
// that title, and a phone, Windows or an older TV Setup keeps them as they are. Vision itself is the Mac runner's
// (CutOut.swift); here a stand-in draws plain figures (support/cutter.dart). No real pictures anywhere.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart' show loadShippedTheme, shippedThemes;
import 'package:tvsetup/core/cut_out.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/tmdb.dart';
import 'package:tvsetup/core/tv_theme.dart';
import 'package:tvsetup/core/watchlist.dart';
import 'package:tvsetup/core/watchlist_tv.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/watchlist_state.dart';
import 'package:tvsetup/platform/cut_out.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/cutter.dart';
import 'support/posters.dart';
import 'support/sh_tv.dart';
import 'support/studio_theme.dart';
import 'watchlist_test.dart' show FakeTmdb, fakeV3;

const studio = 'com.gathin.tvhome';
final ours = LauncherInfo.current.package;

/// Face top, height and centre; titles on the page and which one; moved by; then what TV Studio's own code
/// (WLLayout.place and WatchlistWork.export) makes of it: row, x, bottom, height, pixels, rows sent, head.
const studioSays =
    <(double, double, double, int, int, double, double, int, double, double, double, int, int, List<double>)>[
      (0.041, 0.092, 0.5, 1, 0, 0.0, 0.0, 1, 0.5, 1.0, 0.5352, 916, 578, [0.5, 0.138, 0.146]),
      (0.041, 0.092, 0.5, 6, 1, 0.0, 0.0, 0, 0.31, 1.0, 0.6602, 798, 713, [0.5, 0.097, 0.103]),
      (0.041, 0.092, 0.5, 6, 0, -0.12, 0.05, 1, 0.063, 1.0, 0.4852, 916, 524, [0.5, 0.152, 0.161]),
      (0.041, 0.092, 0.5, 7, 6, 0.3, -0.2, 1, 0.97, 1.0, 0.7352, 916, 794, [0.5, 0.1, 0.106]),
      (0.041, 0.092, 0.5, 4, 3, 0.0, 0.4, 0, 0.785, 1.0, 0.2602, 798, 281, [0.5, 0.247, 0.261]),
      (0.207, 0.202, 0.433, 1, 0, 0.0, 0.0, 1, 0.513, 0.806, 0.3861, 417, 417, [0.433, 0.308, 0.202]),
      (0.207, 0.202, 0.433, 6, 1, 0.0, 0.0, 0, 0.321, 0.637, 0.3366, 364, 364, [0.433, 0.308, 0.202]),
      (0.207, 0.202, 0.433, 6, 0, -0.12, 0.05, 1, 0.076, 0.856, 0.3861, 417, 417, [0.433, 0.308, 0.202]),
      (0.207, 0.202, 0.433, 7, 6, 0.3, -0.2, 1, 0.97, 0.606, 0.3861, 417, 417, [0.433, 0.308, 0.202]),
      (0.207, 0.202, 0.433, 4, 3, 0.0, 0.4, 0, 0.796, 1.0, 0.3, 364, 324, [0.433, 0.346, 0.227]),
      (0.056, 0.759, 0.349, 1, 0, 0.0, 0.0, 1, 0.515, 0.689, 0.2, 216, 216, [0.349, 0.436, 0.759]),
      (0.056, 0.759, 0.349, 6, 1, 0.0, 0.0, 0, 0.325, 0.559, 0.2, 216, 216, [0.349, 0.436, 0.759]),
      (0.056, 0.759, 0.349, 6, 0, -0.12, 0.05, 1, 0.078, 0.739, 0.2, 216, 216, [0.349, 0.436, 0.759]),
      (0.056, 0.759, 0.349, 7, 6, 0.3, -0.2, 1, 0.97, 0.489, 0.2, 216, 216, [0.349, 0.436, 0.759]),
      (0.056, 0.759, 0.349, 4, 3, 0.0, 0.4, 0, 0.8, 0.959, 0.2, 216, 216, [0.349, 0.436, 0.759]),
      (0.04, 0.15384615384615385, 0.5, 1, 0, 0.0, 0.0, 1, 0.5, 0.987, 0.507, 548, 548, [0.5, 0.117, 0.154]),
      (0.04, 0.15384615384615385, 0.5, 6, 1, 0.0, 0.0, 0, 0.31, 0.794, 0.442, 477, 477, [0.5, 0.117, 0.154]),
      (0.04, 0.15384615384615385, 0.5, 6, 0, -0.12, 0.05, 1, 0.063, 1.0, 0.4704, 548, 508, [0.5, 0.126, 0.166]),
      (0.04, 0.15384615384615385, 0.5, 7, 6, 0.3, -0.2, 1, 0.97, 0.787, 0.507, 548, 548, [0.5, 0.117, 0.154]),
      (0.04, 0.15384615384615385, 0.5, 4, 3, 0.0, 0.4, 0, 0.785, 1.0, 0.2472, 477, 267, [0.5, 0.209, 0.275]),
      (0.618, 0.098, 0.395, 1, 0, 0.0, 0.0, 1, 0.542, 0.804, 0.7959, 860, 860, [0.395, 0.667, 0.098]),
      (0.618, 0.098, 0.395, 6, 1, 0.0, 0.0, 0, 0.346, 0.635, 0.6939, 749, 749, [0.395, 0.667, 0.098]),
      (0.618, 0.098, 0.395, 6, 0, -0.12, 0.05, 1, 0.105, 0.854, 0.7959, 860, 860, [0.395, 0.667, 0.098]),
      (0.618, 0.098, 0.395, 7, 6, 0.3, -0.2, 1, 0.97, 0.604, 0.7959, 860, 860, [0.395, 0.667, 0.098]),
      (0.618, 0.098, 0.395, 4, 3, 0.0, 0.4, 0, 0.821, 1.0, 0.6593, 749, 712, [0.395, 0.702, 0.103]),
      (0.0, 0.05, 0.9, 1, 0, 0.0, 0.0, 1, 0.31, 1.0, 0.5, 1026, 540, [0.9, 0.048, 0.095]),
      (0.0, 0.05, 0.9, 6, 1, 0.0, 0.0, 0, 0.12, 1.0, 0.6296, 1026, 680, [0.9, 0.038, 0.075]),
      (0.0, 0.05, 0.9, 6, 0, -0.12, 0.05, 1, 0.03, 1.0, 0.45, 1026, 486, [0.9, 0.053, 0.106]),
      (0.0, 0.05, 0.9, 7, 6, 0.3, -0.2, 1, 0.936, 1.0, 0.7, 1026, 756, [0.9, 0.034, 0.068]),
      (0.0, 0.05, 0.9, 4, 3, 0.0, 0.4, 0, 0.595, 1.0, 0.35, 1026, 378, [0.9, 0.068, 0.136]),
      (0.1, 0.03, 0.2, 1, 0, 0.0, 0.0, 1, 0.643, 1.0, 0.5954, 1026, 643, [0.2, 0.183, 0.048]),
      (0.1, 0.03, 0.2, 6, 1, 0.0, 0.0, 0, 0.453, 1.0, 0.725, 1026, 783, [0.2, 0.151, 0.039]),
      (0.1, 0.03, 0.2, 6, 0, -0.12, 0.05, 1, 0.206, 1.0, 0.5454, 1026, 589, [0.2, 0.2, 0.052]),
      (0.1, 0.03, 0.2, 7, 6, 0.3, -0.2, 1, 0.97, 1.0, 0.7954, 1026, 859, [0.2, 0.137, 0.036]),
      (0.1, 0.03, 0.2, 4, 3, 0.0, 0.4, 0, 0.928, 1.0, 0.35, 1026, 378, [0.2, 0.312, 0.081]),
    ];

Map<String, Object?> itemOf(Map<String, Object?> config, String key) =>
    TvLists.maps(config[WatchlistKeys.items]).firstWhere((r) => TvLists.keyOf(r) == key);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<ThemePack> themes;
  late FakeTmdb tmdb;
  setUpAll(() async => themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)]);
  setUp(() {
    tmdb = picturesTmdb();
    WatchlistState.client = tmdb.client();
    var n = 0;
    WatchlistState.makePictures = (client, t) async => placeholderPictures(n++);
    WatchlistState.region = 'IN';
  });
  tearDown(() => WatchlistState.cutter = CutOutMaker());

  test('a cut-out stands where TV Studio puts it, at its size, cut at the screen\'s edge', () {
    for (final (top, h, cx, n, i, dx, dy, row, x, bottom, height, pixels, rows, head) in studioSays) {
      final c = CutOut(id: '', faceTop: top, faceHeight: h, faceX: cx, color: '#FFFFFF').adjust(dx: dx, dy: dy);
      final slot = WatchlistKeys.slots(n)[i];
      final a = c.at(row: slot.row, x: slot.x);
      final why = 'face $top $h $cx, $i of $n, moved $dx $dy';
      expect(slot.row, row, reason: why);
      expect([a.x, a.bottom, a.height], [x, bottom, height], reason: why);
      expect([a.pixels, a.rows], [pixels, rows], reason: why);
      for (var k = 0; k < 3; k++) {
        expect(a.head[k], closeTo(head[k], 0.0011), reason: why);
      }
    }
  });

  test('its size grows from the top of the face, within TV Studio\'s limits', () {
    const c = CutOut(id: '', faceTop: 0.05, faceHeight: 0.2, faceX: 0.5, color: '#FFFFFF');
    double top(CutOut c) {
      final a = c.at(row: 0, x: 0.5);
      return a.bottom - a.height + c.faceTop * a.pixels / 1080;
    }

    expect(c.at(row: 0, x: 0.5).height, closeTo(0.34, 0.001));
    expect(c.adjust(size: 150).at(row: 0, x: 0.5).height, closeTo(0.51, 0.001));
    expect(top(c.adjust(size: 150)), closeTo(top(c), 0.002));
    expect(c.adjust(size: 1000).size, CutOut.sizeMax);
    expect(CutOut.fromJson(jsonDecode(jsonEncode(c.adjust(dx: 0.1, size: 90).toJson())))!.mark, ' 0.1 0.0 90');
    for (final bad in [
      null,
      3,
      {},
      {
        'id': 'a',
        'color': '#FFF',
        'face': [1, 2],
      },
    ]) {
      expect(CutOut.fromJson(bad), isNull);
    }
  });

  test(
    'the pictures looked at are TV Studio\'s: without words first, best voted first, then English posters',
    () async {
      final p = await tmdb.client().cutOutPictures(TmdbKey.parse(fakeV3)!, sampleTitles.first);
      expect(p.pictures, [
        (path: '/plain1.jpg', size: 'w780'),
        (path: '/plain2.jpg', size: 'w780'),
        (path: '/scene1.jpg', size: 'w1280'),
        (path: '/scene2.jpg', size: 'w1280'),
        (path: '/english.jpg', size: 'w780'),
      ]);
      expect(p.scene, '/scene1.jpg');
      expect(p.lead, '/lead.jpg');
      expect(tmdb.asked.last.queryParameters['append_to_response'], 'images,credits');
      await tmdb.client().cutOutPictures(TmdbKey.parse(fakeV3)!, sampleTitles[2]);
      expect(tmdb.asked.last.queryParameters['append_to_response'], 'images,aggregate_credits');
    },
  );

  group('on the Watchlist page', () {
    late Directory folder;
    late SetupLog log;
    late MemorySecretStore secrets;
    setUp(() {
      secrets = MemorySecretStore();
      folder = Directory.systemTemp.createTempSync('tvsetup-cutouts');
      log = SetupLog();
    });
    tearDown(() => folder.deleteSync(recursive: true));

    Future<WatchlistState> state({int titles = 3}) async {
      final s = WatchlistState(secrets: secrets, folder: folder, log: log);
      await pumpEventQueue();
      if (s.data.titles.isEmpty) {
        await s.saveKey(fakeV3);
        for (final t in sampleTitles.take(titles)) {
          await s.add(t);
        }
        s.set(WatchlistKeys.watchlist, true);
      }
      return s;
    }

    final key = sampleTitles[1].key;

    test('found, picked, sent: TV Studio\'s keys and files, the other titles as they were', () async {
      final cutter = WatchlistState.cutter = FakeCutter();
      final s = await state();
      expect(s.canCutOut, isTrue);
      final before = s.config;
      await s.findCutOuts(key);
      expect(cutter.looked, [5]);
      expect(cutter.sawLead, isTrue);
      expect(s.cutting!.found, hasLength(3));
      expect(s.config, before, reason: 'looking changes nothing');
      final rev = s.rev;
      s.chooseCutOut(key, 1);
      expect(s.rev, greaterThan(rev));
      expect(s.isChosen(key, s.cutting!.found![1]), isTrue);

      final i = itemOf(s.config, key), was = itemOf(before, key);
      expect(i['image'], 'watchlist/$key.png');
      expect(i['glow'], 'watchlist/$key-glow.png');
      expect(i['scene'], 'watchlist/$key-bg.jpg');
      expect(i['color'], '#4587D9');
      expect(i['row'], 0);
      expect(i['head'], hasLength(3));
      for (final k in ['key', 'title', 'page', 'row', 'package', 'uri', 'component', 'app']) {
        expect(i[k], was[k], reason: k);
      }
      for (final t in [sampleTitles[0], sampleTitles[2]]) {
        expect(itemOf(s.config, t.key), itemOf(before, t.key));
      }

      expect(s.cutOutsMissing, isTrue);
      expect(s.files['watchlist/$key-bg.jpg'], s.cutting!.scene, reason: 'behind it on the mini TV at once');
      await s.settled();
      expect(s.cutOutsMissing, isFalse);
      final png = img.decodePng(s.files['watchlist/$key.png']!)!;
      expect(png.height, ((i['height'] as double) * 1080).round());
      expect(s.files.keys, containsAll(['watchlist/$key-glow.png', 'watchlist/$key-bg.jpg']));
      expect(s.files.keys, isNot(contains('watchlist/$key.jpg')), reason: 'no mood cards, no poster');
      final lines = log.lines.join('\n');
      for (final t in sampleTitles) {
        expect(lines, isNot(contains(t.title)));
      }
    });

    test('moving and sizing it shows at once, and only the last is made for the TV', () async {
      final cutter = FakeCutter();
      WatchlistState.cutter = cutter;
      final s = await state();
      await s.findCutOuts(key);
      s.chooseCutOut(key, 0);
      final at = itemOf(s.config, key), mark = s.cutOutMarks[key];
      for (var i = 1; i <= 10; i++) {
        s.adjustCutOut(key, dx: i / 100, dy: -i / 200);
      }
      s.adjustCutOut(key, size: 120);
      final now = itemOf(s.config, key);
      expect(now['x'], closeTo((at['x'] as double) + 0.1, 0.0011));
      expect(now['height'], greaterThan(at['height'] as double));
      expect(s.cutOutMarks[key], isNot(mark));
      expect(s.liveFigures[key]!.png, same(s.figures[key]!.png));
      expect(cutter.rendered, isEmpty);
      await s.settled();
      expect(cutter.rendered, hasLength(1));
      await s.settled();
      expect(cutter.rendered, hasLength(1), reason: 'made once');
      s.adjustCutOut(key, dx: 0, dy: 0, size: 100);
      expect(itemOf(s.config, key), at);
      s.dispose();
    });

    test('on the mood cards it keeps its poster', () async {
      WatchlistState.cutter = FakeCutter();
      final s = await state();
      s.set(WatchlistKeys.deck, true);
      final deck = jsonEncode(s.config[WatchlistKeys.deckTitles]);
      await s.findCutOuts(key);
      s.chooseCutOut(key, 0);
      await s.settled();
      expect(jsonEncode(s.config[WatchlistKeys.deckTitles]), deck);
      expect(s.files.keys, containsAll(['watchlist/$key.jpg', 'watchlist/$key-scene.jpg', 'watchlist/$key.png']));
    });

    test('kept for the next launch; back to the poster is the list as it was', () async {
      WatchlistState.cutter = FakeCutter();
      final s = await state();
      final before = jsonEncode(s.config);
      await s.findCutOuts(key);
      s.chooseCutOut(key, 2);
      s.adjustCutOut(key, size: 110);
      final with_ = jsonEncode(s.config);
      s.dispose(); // saves a move that hadn't settled yet

      final again = await state();
      expect(jsonEncode(again.config), with_);
      again.dropCutOut(key);
      expect(jsonEncode(again.config), before);
      expect(
        Directory('${folder.path}/watchlist-pictures').listSync().map((f) => f.path),
        everyElement(isNot(matches(r'-cut(-bg)?\.\w+$'))),
      );
      again.dispose();
    });

    test('its picture gone from this Mac: the poster again, not a title that\'s never sent', () async {
      WatchlistState.cutter = FakeCutter();
      final s = await state();
      final before = jsonEncode(s.config);
      await s.findCutOuts(key);
      s.chooseCutOut(key, 0);
      s.dispose();
      File('${folder.path}/watchlist-pictures/$key-cut.png').writeAsBytesSync([1, 2, 3]);
      final again = await state();
      expect(jsonEncode(again.config), before);
      again.dispose();
    });

    test('no one found, TMDB out of reach, or Vision failing: it says so and the poster stays', () async {
      final s = await state();
      final before = jsonEncode(s.config);
      s.canCutOut = true;
      WatchlistState.cutter = FakeCutter(people: 0);
      await s.findCutOuts(key);
      expect(s.cutting!.found, isEmpty);
      expect(s.cutting!.problem, isNull);
      WatchlistState.client = picturesTmdb(none: true).client();
      await s.findCutOuts(key);
      expect(s.cutting!.found, isEmpty);
      WatchlistState.client = tmdb.client();
      WatchlistState.cutter = FakeCutter(fails: true);
      await s.findCutOuts(key);
      expect(s.cutting!.problem, contains('Nothing changed'));
      WatchlistState.client = FakeTmdb((u, h) => null).client();
      await s.findCutOuts(key);
      expect(s.cutting!.problem, TmdbProblem.unreachable.message);
      expect(jsonEncode(s.config), before);
    });

    test('another title opened while it looks: what it finds is dropped', () async {
      WatchlistState.cutter = FakeCutter();
      final s = await state();
      final first = s.findCutOuts(key);
      s.pick(sampleTitles[0].key);
      await first;
      expect(s.cutting, isNull);
    });

    test('where it can\'t be made nothing is looked for', () async {
      final s = await state();
      expect(s.canCutOut, isFalse, reason: 'this isn\'t a Mac with macOS 14');
      tmdb.asked.clear();
      await s.findCutOuts(key);
      expect(s.cutting, isNull);
      expect(tmdb.asked, isEmpty);
    });
  });

  group('on the TV', () {
    Future<SetupController> device(ShTv tv, {Directory? folder}) async {
      final c = SetupController(
        SetupEnvironment(
          supportFolder: folder ?? Directory.systemTemp.createTempSync('tvsetup-device'),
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
      return c;
    }

    /// The editor on a Mac that can cut out, or ([mac] false) on a phone, Windows or an older Mac.
    Future<EditorController> editor(ShTv tv, {required bool mac, Directory? folder}) async {
      WatchlistState.cutter = FakeCutter(can: mac);
      final c = await device(tv, folder: folder);
      await c.makeChanges();
      expect(c.failure, isNull);
      c.openEditor();
      final e = EditorController(c);
      addTearDown(e.dispose);
      expect(await e.loadFromTv(), isTrue, reason: c.log.lines.join('\n'));
      if (e.watch.canCutOut != mac) await pumpEventQueue();
      expect(e.watch.canCutOut, mac);
      await e.watch.saveKey(fakeV3);
      return e;
    }

    Future<void> put(EditorController e) async {
      await e.putOnTv();
      expect(e.changedOnTv, isNull);
      expect(e.send, SendState.sent, reason: e.sendMessage);
      expect(e.unsent, isFalse);
    }

    Future<void> cutOutOn(EditorController e, String key, [int n = 0]) async {
      await e.watch.findCutOuts(key);
      e.watch.chooseCutOut(key, n);
    }

    Map<String, String> sums(ShTv tv, bool Function(String) which) => {
      for (final e in tv.files(ours).entries)
        if (which(e.key)) e.key: md5.convert(e.value).toString(),
    };

    test('a Mac puts one on; phones and older versions edit the same TV and it stays, byte for byte', () async {
      final tv = ShTv();
      final a = await editor(tv, mac: true);
      for (final t in sampleTitles.take(3)) {
        await a.watch.add(t);
      }
      a.watch
        ..set(WatchlistKeys.watchlist, true)
        ..set(WatchlistKeys.deck, true);
      await put(a);
      final key = sampleTitles[1].key;
      await cutOutOn(a, key);
      expect(a.unsent, isTrue);
      await put(a);
      final item = itemOf(tv.config(ours), key);
      bool its(String f) => f.startsWith('watchlist/$key');
      final files = sums(tv, its);
      expect(
        files.keys,
        unorderedEquals([
          for (final f in ['.png', '-glow.png', '-bg.jpg', '.jpg', '-scene.jpg']) 'watchlist/$key$f',
        ]),
      );

      // A phone: another title, the wallpaper, the order, a mood.
      final b = await editor(tv, mac: false);
      expect(b.unsent, isFalse);
      expect(b.watch.isCutOut(b.watch.titles.firstWhere((t) => t.key == key)), isTrue);
      b.setWallpaperDim(20);
      b.watch.toggleMood(key, 'Drama');
      await b.watch.add(sampleTitles[4]);
      await put(b);
      final four = itemOf(tv.config(ours), key);
      expect(four, {...item, 'x': 0.405}, reason: 'four on the page now: only its place across');
      expect(TvLists.maps(tv.config(ours)[WatchlistKeys.items]).map((i) => i['page']), everyElement(0));
      expect(sums(tv, its), files);
      b.watch.move(0, 2);
      await put(b);
      final moved = itemOf(tv.config(ours), key);
      expect(
        {...moved}..removeWhere((k, _) => k == 'x' || k == 'page'),
        {...item}..removeWhere((k, _) => k == 'x' || k == 'page'),
      );
      expect(sums(tv, its), files);

      // The Mac again: the phone's list, with the cut-out the TV's own now, and it can be cut out again.
      expect(await a.loadFromTv(), isTrue);
      expect(a.unsent, isFalse);
      expect(a.watch.titles.firstWhere((t) => t.key == key).cutOut, isNull);
      await cutOutOn(a, key, 1);
      expect(a.unsent, isTrue);
      await put(a);
      expect(itemOf(tv.config(ours), key)['color'], '#4587D9');
      expect(sums(tv, its)['watchlist/$key.png'], isNot(files['watchlist/$key.png']));
    });

    test('a title the TV has as a poster is cut out in its place, its link and other keys kept', () async {
      final tv = ShTv();
      final a = await editor(tv, mac: false);
      for (final t in sampleTitles.take(3)) {
        await a.watch.add(t);
      }
      a.watch.set(WatchlistKeys.watchlist, true);
      await put(a);
      final before = TvLists.maps(tv.config(ours)[WatchlistKeys.items]);

      final m = await editor(tv, mac: true);
      final key = sampleTitles[2].key;
      expect(m.watch.titles[2].tvKey, key);
      await cutOutOn(m, key);
      await put(m);
      final after = TvLists.maps(tv.config(ours)[WatchlistKeys.items]);
      expect(jsonEncode(after.take(2).toList()), jsonEncode(before.take(2).toList()));
      expect(after[2]['image'], 'watchlist/$key.png');
      for (final k in ['page', 'row', 'uri', 'package', 'title']) {
        expect(after[2][k], before[2][k]);
      }
      expect(tv.files(ours).keys, isNot(contains('watchlist/$key.jpg')), reason: 'the poster no list names any more');

      // The same Mac, started again, still has it to move.
      m.watch.adjustCutOut(key, dx: 0.05);
      expect(m.unsent, isTrue);
      await put(m);
      expect(itemOf(tv.config(ours), key)['x'], closeTo((after[2]['x'] as double) + 0.05, 0.0011));
      expect(await m.loadFromTv(), isTrue);
      expect(m.unsent, isFalse);
      expect(m.watch.titles[2].cutOut, isNotNull);
    });

    test('TV Studio\'s own cut-out done again: that one new, the rest word for word', () async {
      final tv = ShTv(home: '$studio/.MainActivity')..put(studio, studioTheme());
      final m = await editor(tv, mac: true);
      final before = TvLists.maps(tv.config(ours)[WatchlistKeys.items]);
      await cutOutOn(m, studioKeys[1]);
      await put(m);
      final after = TvLists.maps(tv.config(ours)[WatchlistKeys.items]);
      for (final i in [0, 2, 3]) {
        expect(jsonEncode(after[i]), jsonEncode(before[i]));
      }
      expect(after[1]['color'], '#D9333D');
      expect(after[1]['effect'], before[1]['effect'], reason: 'a key this app doesn\'t set');
      expect(after[1]['row'], before[1]['row']);
      expect(after[1]['bottom'], isNot(before[1]['bottom']));
      m.watch.dropCutOut(studioKeys[1]);
      expect(jsonEncode(TvLists.maps(m.watch.config[WatchlistKeys.items])[1]), jsonEncode(before[1]));
    });

    test('changed on the TV before this one was sent: Reload keeps the cut-out made here', () async {
      final tv = ShTv(home: '$studio/.MainActivity')..put(studio, studioTheme());
      final m = await editor(tv, mac: true);
      final phone = await editor(tv, mac: false);
      phone.watch.set(WatchlistKeys.heading, 'From the phone');
      await put(phone);
      await cutOutOn(m, studioKeys[0]);
      await m.putOnTv();
      expect(m.changedOnTv, ['the watchlist']);
      expect(await m.loadFromTv(), isTrue);
      expect(m.unsent, isTrue);
      await put(m);
      expect(tv.config(ours)[WatchlistKeys.heading], 'From the phone');
      expect(itemOf(tv.config(ours), studioKeys[0])['bottom'], isNot(0.97));
    });

    test('files that can\'t be made: nothing is sent, and it says so', () async {
      final tv = ShTv();
      final m = await editor(tv, mac: true);
      await m.watch.add(sampleTitles[0]);
      m.watch.set(WatchlistKeys.watchlist, true);
      await put(m);
      final before = canonicalJson(tv.config(ours));
      await cutOutOn(m, sampleTitles[0].key);
      WatchlistState.cutter = FakeCutter(renderFails: true);
      await m.putOnTv();
      expect(m.send, SendState.failed);
      expect(m.sendMessage, contains('cut-out'));
      expect(canonicalJson(tv.config(ours)), before);
      WatchlistState.cutter = FakeCutter();
      await put(m);
    });
  });
}
