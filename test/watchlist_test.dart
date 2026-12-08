// The watchlist and the mood cards: the TMDB key (kept, masked, checked), what goes to the TV (the launcher's keys,
// the pictures, the order), the page state, and titles removed on the TV. TMDB is never called: a fake answers, and
// every picture is a placeholder drawn in code (support/posters.dart). The keys here are made up.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/tmdb.dart';
import 'package:tvsetup/core/watchlist.dart';
import 'package:crypto/crypto.dart';
import 'package:tvsetup/editor/credits.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/watchlist_state.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'core_test.dart' show FakeTv, deviceDump, ruska;
import 'support/posters.dart';

/// Made up: the shape of a v3 API key and of a Read Access Token, neither of them anyone's.
const fakeV3 = '0123456789abcdef0123456789abcdef';
const fakeToken = 'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJ0ZXN0LW9ubHkifQ.dGVzdC1zaWduYXR1cmUtbm90LXJlYWwtYXQtYWxs';

typedef Answer = ({int status, Uint8List body});
Answer json(int status, Object body) => (status: status, body: Uint8List.fromList(utf8.encode(jsonEncode(body))));
Answer html(String text) => (status: 200, body: Uint8List.fromList(utf8.encode(text)));

/// A TMDB that answers by host and path; null means no answer (the connection fails).
class FakeTmdb {
  FakeTmdb(this.answer);
  final Answer? Function(Uri url, Map<String, String> headers) answer;
  final asked = <Uri>[];

  Future<Answer> get(Uri url, Map<String, String> headers) async {
    asked.add(url);
    final a = answer(url, headers);
    if (a == null) throw const SocketException('no route');
    return a;
  }

  TmdbClient client() => TmdbClient(get: get);
}

/// TMDB as it answers a good key: search finds [sampleTitles], providers say Netflix for odd ids, else Prime Video.
FakeTmdb goodTmdb({String? keyMustBe}) => FakeTmdb((url, headers) {
  final sent = url.queryParameters['api_key'] ?? headers['Authorization']?.substring(7);
  if (keyMustBe != null && sent != keyMustBe) return json(401, {'status_code': 7, 'success': false});
  if (url.path == '/3/authentication') return json(200, {'success': true});
  if (url.path == '/3/search/multi') {
    final q = url.queryParameters['query']!.toLowerCase();
    return json(200, {
      'results': [
        for (final t in sampleTitles)
          if (t.title.toLowerCase().contains(q))
            {
              'media_type': t.kind,
              'id': t.id,
              if (t.kind == 'movie') 'title': t.title else 'name': t.title,
              if (t.kind == 'movie') 'release_date': '${t.year}-01-01' else 'first_air_date': '${t.year}-01-01',
              'poster_path': '/placeholder${t.id}.jpg',
              'backdrop_path': '/placeholder${t.id}b.jpg',
              'genre_ids': t.genres,
            },
      ],
    });
  }
  final m = RegExp(r'^/3/(movie|tv)/(\d+)/watch/providers$').firstMatch(url.path);
  if (m != null) {
    final odd = int.parse(m[2]!).isOdd;
    return json(200, {
      'results': {
        'IN': {
          'flatrate': [
            {
              'provider_id': odd ? 8 : 119,
              'provider_name': odd ? 'Netflix' : 'Amazon Prime Video',
              'display_priority': 1,
            },
          ],
        },
      },
    });
  }
  return json(404, {'status_code': 34});
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the TMDB key', () {
    test('a v3 API key or a Read Access Token is taken; anything else is not', () {
      expect(TmdbKey.parse('  $fakeV3  ')?.readToken, isFalse);
      expect(TmdbKey.parse(fakeV3.toUpperCase())?.value, fakeV3);
      expect(TmdbKey.parse(fakeToken)?.readToken, isTrue);
      expect(TmdbKey.parse('Bearer $fakeToken')?.value, fakeToken);
      for (final bad in ['', 'hello', fakeV3.substring(1), '${fakeV3}0', 'eyJnope', 'https://example.com/$fakeV3']) {
        expect(TmdbKey.parse(bad), isNull, reason: bad);
      }
    });

    test('shown masked: only its last four characters, never its length', () {
      final v3 = TmdbKey.parse(fakeV3)!, token = TmdbKey.parse(fakeToken)!;
      expect(v3.masked, '•••••••• cdef');
      expect(token.masked, '•••••••• ${fakeToken.substring(fakeToken.length - 4)}');
      expect(v3.masked.length, token.masked.length);
      expect('$v3 $token', isNot(contains(fakeV3.substring(0, 8))));
      expect('$token', isNot(contains('eyJ')));
    });

    test('a v3 key goes in the query, a token in the Authorization header', () async {
      final tmdb = goodTmdb();
      await tmdb.client().check(TmdbKey.parse(fakeV3)!);
      expect(tmdb.asked.single.queryParameters['api_key'], fakeV3);
      final seen = <Map<String, String>>[];
      final t2 = FakeTmdb((u, h) {
        seen.add(h);
        return json(200, {'success': true});
      });
      await t2.client().check(TmdbKey.parse(fakeToken)!);
      expect(t2.asked.single.queryParameters.containsKey('api_key'), isFalse);
      expect(seen.single['Authorization'], 'Bearer $fakeToken');
    });
  });

  group('Check key tells a wrong key from TMDB out of reach', () {
    final key = TmdbKey.parse(fakeV3)!;
    Future<TmdbFailure?> check(FakeTmdb t) async {
      try {
        await t.client().check(key);
        return null;
      } on TmdbProblem catch (p) {
        expect(p.message, isNot(contains(fakeV3)));
        expect('$p', isNot(contains(fakeV3)));
        return p.kind;
      }
    }

    test('TMDB says 401: the key is wrong', () async {
      expect(await check(FakeTmdb((u, h) => json(401, {'status_code': 7, 'success': false}))), TmdbFailure.wrongKey);
      expect(await check(FakeTmdb((u, h) => json(401, {'status_code': 3}))), TmdbFailure.wrongKey);
    });

    test('no answer from either host: TMDB can\'t be reached on this network', () async {
      final t = FakeTmdb((u, h) => null);
      expect(await check(t), TmdbFailure.unreachable);
      expect(t.asked.map((u) => u.host), ['api.themoviedb.org', 'api.tmdb.org']);
      expect(TmdbProblem.unreachable.message, contains('some ISPs block it'));
    });

    test('an ISP\'s block page is not TMDB: the same as no answer', () async {
      expect(
        await check(FakeTmdb((u, h) => html('<html><body>This site is blocked as per DoT order</body></html>'))),
        TmdbFailure.unreachable,
      );
    });

    test('blocked on one name, TMDB answers on the other; that one is asked first next time', () async {
      final t = FakeTmdb((u, h) => u.host == 'api.themoviedb.org' ? null : json(200, {'success': true}));
      final c = t.client();
      await c.check(key);
      expect(c.host, 'api.tmdb.org');
      t.asked.clear();
      await c.check(key);
      expect(t.asked.map((u) => u.host), ['api.tmdb.org']);
    });

    test('busy is neither', () async {
      expect(await check(FakeTmdb((u, h) => json(503, {'status_code': 43}))), TmdbFailure.busy);
    });
  });

  group('what goes to the TV', () {
    Map<String, TitlePictures> pictures(Iterable<WatchTitle> ts) => {
      for (final (i, t) in ts.indexed) t.key: placeholderPictures(i),
    };
    WatchlistData data(int n, {Map<String, Object> settings = const {}}) => WatchlistData(
      titles: [
        for (var i = 0; i < n; i++)
          WatchTitle(sampleTitles[i % sampleTitles.length], app: i.isEven ? 'com.netflix.ninja' : null),
      ],
      settings: {...settings},
    );

    test('with the watchlist off, nothing but Keep watching', () {
      final d = data(3, settings: {WatchlistKeys.keepWatching: true});
      expect(WatchlistKeys.config(d, pictures(d.titles)), {WatchlistKeys.keepWatching: true});
      expect(WatchlistKeys.config(WatchlistData(), const {}), isEmpty);
    });

    test('the lineup: six to a page, rows alternating, each title its poster, scene and link', () {
      final d = WatchlistData(
        titles: [
          for (var i = 0; i < 8; i++)
            WatchTitle(
              TmdbTitle(kind: 'movie', id: 800 + i, title: 'Title $i', genres: const [35]),
              app: 'com.netflix.ninja',
            ),
        ],
        settings: {WatchlistKeys.watchlist: true, WatchlistKeys.heading: 'My list'},
      );
      final c = WatchlistKeys.config(d, pictures(d.titles));
      expect(c[WatchlistKeys.watchlist], isTrue);
      expect(c[WatchlistKeys.heading], 'My list');
      final items = (c[WatchlistKeys.items] as List).cast<Map<String, Object>>();
      expect(items.map((i) => i['page']), [0, 0, 0, 0, 0, 0, 1, 1]);
      expect(items.take(6).map((i) => i['row']), [1, 0, 1, 0, 1, 0]);
      final xs = [for (final i in items.take(6)) i['x'] as double];
      expect(xs, orderedEquals([...xs]..sort()));
      expect(xs.first, greaterThan(0.12));
      expect(xs.last, lessThan(0.88));
      final first = items.first;
      expect(first['image'], 'watchlist/movie-800.jpg');
      expect(first['scene'], 'watchlist/movie-800-scene.jpg');
      expect(first['package'], 'com.netflix.ninja');
      expect(first['uri'], 'https://www.netflix.com/search?q=Title+0');
      expect(first['component'], 'com.netflix.ninja/.MainActivity');
      expect(first['flags'], '0x10808000');
      expect(first['extras'], {'source': '30'});
      // The launcher's limits: bottom 0.2 to 1.6, height 0.1 to 1.
      for (final i in items) {
        expect(i['bottom'] as double, inInclusiveRange(0.2, 1.6));
        expect(i['height'] as double, inInclusiveRange(0.1, 1));
      }
      expect(WatchlistKeys.files(c, pictures(d.titles)).keys, containsAll(['watchlist/movie-807-scene.jpg']));
    });

    test('a title whose pictures aren\'t ready is left out; with none ready the watchlist isn\'t sent', () {
      final d = data(3, settings: {WatchlistKeys.watchlist: true});
      final some = pictures(d.titles)..remove(d.titles[1].key);
      final items = WatchlistKeys.config(d, some)[WatchlistKeys.items] as List;
      expect(items.map((i) => (i as Map)['key']), [d.titles[0].key, d.titles[2].key]);
      expect(WatchlistKeys.config(d, const {}).containsKey(WatchlistKeys.watchlist), isFalse);
    });

    test('the mood cards: by genre or by hand, Anything at all has all; a title with no app is on none', () {
      final d = data(
        6,
        settings: {
          WatchlistKeys.watchlist: true,
          WatchlistKeys.deck: true,
          WatchlistKeys.deckHeading: Moods.heading,
          WatchlistKeys.posters: true,
          WatchlistKeys.surpriseReel: false,
        },
      );
      // By hand: Laugh Lines (index 2) is a Drama here, not a Comedy.
      d.titles[2] = d.titles[2].copyWith(moods: ['Drama']);
      final c = WatchlistKeys.config(d, pictures(d.titles));
      expect(c[WatchlistKeys.deck], isTrue);
      expect(c[WatchlistKeys.posters], isTrue);
      expect(c[WatchlistKeys.surpriseReel], isFalse);
      final moods = {
        for (final m in (c[WatchlistKeys.deckMoods] as List).cast<Map>()) m['name'] as String: m['titles'] as List,
      };
      // The even ones have Netflix: The Night Garden (horror), Laugh Lines (drama by hand), The Long Case (crime).
      expect(moods.keys, ['Horror', 'Crime', 'Drama', 'Anything at all']);
      expect(moods['Horror'], ['movie-900001']);
      expect(moods['Crime'], ['movie-900001', 'tv-900005'], reason: 'thriller (53) counts as Crime');
      expect(moods['Drama'], ['tv-900003']);
      expect(moods['Anything at all'], ['movie-900001', 'tv-900003', 'tv-900005']);
      final titles = (c[WatchlistKeys.deckTitles] as List).cast<Map>();
      expect(titles.first['poster'], 'watchlist/movie-900001.jpg');
      expect(titles.first['backdrop'], 'watchlist/movie-900001-scene.jpg');
      expect(titles.first['year'], '2021');
      expect(titles.first['uri'], isNotEmpty);
      expect((c[WatchlistKeys.deckMoods] as List).first['color'], '#B3261E');
    });

    test('a mood turned off has no card; a card holds at most 20', () {
      final many = WatchlistData(
        titles: [
          for (var i = 0; i < 30; i++)
            WatchTitle(
              TmdbTitle(kind: 'movie', id: 700 + i, title: 'T$i', genres: const [35]),
              app: StreamingApp.youtube,
            ),
        ],
        settings: {
          WatchlistKeys.watchlist: true,
          WatchlistKeys.deck: true,
          WatchlistKeys.moodsShown: ['Comedy'],
        },
      );
      final c = WatchlistKeys.config(many, pictures(many.titles));
      final moods = (c[WatchlistKeys.deckMoods] as List).cast<Map>();
      expect(moods.map((m) => m['name']), ['Comedy']);
      expect((moods.single['titles'] as List).length, Moods.perCard);
      expect(c.containsKey(WatchlistKeys.moodsShown), isFalse, reason: 'this app\'s own setting, never sent');
    });

    test('every key written is one the theme check knows, and the draft passes it', () {
      expect(ThemePack.knownKeys, containsAll(WatchlistKeys.configKeys));
      expect(WatchlistKeys.configKeys, isNot(contains(WatchlistKeys.moodsShown)));
    });

    test('titles removed on the TV, as watchlist_removed.json lists them', () {
      expect(
        WatchlistKeys.removedKeys(
          '{"removed":[{"key":"movie-603","title":"X","package":"p","removed_at":1},{"key":" tv-1 "},{"title":"no key"}]}',
        ),
        {'movie-603', 'tv-1'},
      );
      for (final bad in ['', 'not json', '[]', '{"removed":{}}']) {
        expect(WatchlistKeys.removedKeys(bad), isEmpty);
      }
    });

    test('the pictures: a 300 x 450 poster, a 1280 x 720 grey scene, darker at the edges', () {
      final p = placeholderPictures(0);
      final poster = img.decodeJpg(p.poster)!, scene = img.decodeJpg(p.scene!)!;
      expect([poster.width, poster.height], [300, 450]);
      expect([scene.width, scene.height], [1280, 720]);
      final mid = scene.getPixel(640, 600), corner = scene.getPixel(4, 716);
      expect((mid.r - mid.g).abs(), lessThan(6), reason: 'black and white');
      expect(corner.r, lessThan(mid.r));
      expect(mid.r, lessThan(0.5 * 255), reason: 'darkened');
    });

    test('the app to open it in: where it streams, if the TV has it; else YouTube\'s search', () {
      const netflix = [(offer: 'flatrate', id: 8, name: 'Netflix')];
      expect(StreamingApp.suggest(netflix, null), 'com.netflix.ninja');
      expect(StreamingApp.suggest(netflix, {'com.netflix.ninja'}), 'com.netflix.ninja');
      expect(StreamingApp.suggest(netflix, {StreamingApp.youtube}), StreamingApp.youtube);
      expect(StreamingApp.suggest(const [], {'com.sonyliv'}), 'com.sonyliv');
      expect(StreamingApp.suggest(netflix, {'org.xbmc.kodi'}), isNull);
    });
  });

  group('the Watchlist page\'s state', () {
    late Directory folder;
    late MemorySecretStore secrets;
    late SetupLog log;
    late FakeTmdb tmdb;

    setUp(() {
      folder = Directory.systemTemp.createTempSync('tvsetup-watchlist');
      secrets = MemorySecretStore();
      log = SetupLog();
      tmdb = goodTmdb(keyMustBe: fakeV3);
      WatchlistState.client = tmdb.client();
      var n = 0;
      WatchlistState.makePictures = (client, t) async => placeholderPictures(n++);
      WatchlistState.region = 'IN';
    });
    tearDown(() => folder.deleteSync(recursive: true));

    Future<WatchlistState> state() async {
      final s = WatchlistState(secrets: secrets, folder: folder, log: log);
      await pumpEventQueue();
      return s;
    }

    test('without a key it is off, and only Keep watching goes to the TV', () async {
      final s = await state();
      expect([s.hasKey, s.on, s.keyState], [false, false, KeyState.none]);
      s.set(WatchlistKeys.keepWatching, true);
      s.set(WatchlistKeys.watchlist, true);
      expect(s.config, {WatchlistKeys.keepWatching: true});
      s.search('night');
      expect(s.results, isEmpty);
      expect(tmdb.asked, isEmpty, reason: 'nothing is asked of TMDB without a key');
    });

    test('a key: checked, kept in the secret store only, shown masked, never logged or saved to a file', () async {
      final s = await state();
      expect(await s.saveKey('not a key'), contains('doesn\'t look like a TMDB key'));
      expect(await s.saveKey(fakeV3), isNull);
      expect(s.keyState, KeyState.works);
      expect(await secrets.read(WatchlistState.secretName), fakeV3);
      expect(s.maskedKey, '•••••••• cdef');
      // A new start reads it back.
      final again = await state();
      expect([again.hasKey, again.keyState], [true, KeyState.saved]);
      await again.removeKey();
      expect(await secrets.read(WatchlistState.secretName), isNull);
      expect(again.on, isFalse);
      // Nowhere but the secret store and TMDB.
      expect(log.lines.join('\n'), isNot(contains(fakeV3)));
      expect(log.lines.join('\n'), isNot(contains(fakeV3.substring(8, 24))));
      for (final f in folder.listSync(recursive: true).whereType<File>()) {
        expect(f.readAsBytesSync().toString(), isNot(contains(utf8.encode(fakeV3).toString())), reason: f.path);
        expect(String.fromCharCodes(f.readAsBytesSync()), isNot(contains(fakeV3)), reason: f.path);
      }
    });

    test('a wrong key says so, and isn\'t taken for TMDB being blocked', () async {
      final s = await state();
      await s.saveKey('fedcba9876543210fedcba9876543210');
      expect(s.keyState, KeyState.saved);
      expect(s.keyProblem, TmdbProblem.wrongKey.message);
      WatchlistState.client = FakeTmdb((u, h) => null).client();
      await s.checkKey();
      expect(s.keyProblem, TmdbProblem.unreachable.message);
    });

    test('search, add, reorder, remove; the list and its pictures survive a restart', () async {
      final s = await state();
      await s.saveKey(fakeV3);
      s.search('o', pause: Duration.zero);
      await pumpEventQueue();
      expect(s.results, isEmpty, reason: 'one letter is not searched');
      s.search('the', pause: Duration.zero);
      await pumpEventQueue();
      expect(s.results.map((t) => t.title), ['The Night Garden', 'The Long Case']);
      for (final t in s.results) {
        await s.add(t);
      }
      s.search('orbit', pause: Duration.zero);
      await pumpEventQueue();
      await s.add(s.results.single);
      expect(s.titles.map((t) => t.key), ['movie-900001', 'tv-900005', 'movie-900002']);
      expect(s.titles.map((t) => t.app), [
        'com.netflix.ninja',
        'com.netflix.ninja',
        'com.amazon.amazonvideo.livingroom',
      ]);
      expect(s.pictures.keys, hasLength(3));
      s.move(2, 0);
      expect(s.titles.map((t) => t.key), ['movie-900002', 'movie-900001', 'tv-900005']);
      s.move(0, 2);
      expect(s.titles.map((t) => t.key), ['movie-900001', 'tv-900005', 'movie-900002']);
      s.remove('tv-900005');
      s.set(WatchlistKeys.watchlist, true);
      final c = s.config;
      expect((c[WatchlistKeys.items] as List).map((i) => (i as Map)['key']), ['movie-900001', 'movie-900002']);
      expect(s.files.keys, {
        'watchlist/movie-900001.jpg',
        'watchlist/movie-900001-scene.jpg',
        'watchlist/movie-900002.jpg',
        'watchlist/movie-900002-scene.jpg',
      });
      // The words searched never reach the log.
      expect(log.lines.join('\n'), isNot(contains('orbit')));
      final again = await state();
      expect(again.titles.map((t) => t.key), ['movie-900001', 'movie-900002']);
      expect(again.pictures.keys, {'movie-900001', 'movie-900002'});
      expect(again.setting<bool>(WatchlistKeys.watchlist, false), isTrue);
    });

    test('moods by hand, then back to its genres', () async {
      final s = await state();
      await s.saveKey(fakeV3);
      await s.add(sampleTitles[1]); // Orbit Nine: Sci-fi and Action
      expect(s.titles.single.moodsShown, ['Sci-fi', 'Action']);
      s.toggleMood('movie-900002', 'Action');
      s.toggleMood('movie-900002', 'Comedy');
      expect(s.titles.single.moodsShown, ['Comedy', 'Sci-fi']);
      s.moodsFromGenres('movie-900002');
      expect(s.titles.single.moodsShown, ['Sci-fi', 'Action']);
      s.showMood('Horror', false);
      expect(s.moodsShown, isNot(contains('Horror')));
      expect(s.moodsShown, contains('Comedy'));
    });

    test('titles removed on the TV come off the list here', () async {
      final s = await state();
      await s.saveKey(fakeV3);
      for (final t in sampleTitles.take(3)) {
        await s.add(t);
      }
      expect(s.dropRemoved({'movie-900002', 'movie-424242'}), 1);
      expect(s.titles.map((t) => t.key), ['movie-900001', 'tv-900003']);
    });

    test(
      'TMDB out of reach while adding: the title waits for its pictures and isn\'t sent until it has them',
      () async {
        final s = await state();
        await s.saveKey(fakeV3);
        WatchlistState.makePictures = (client, t) async => throw TmdbProblem.unreachable;
        await s.add(sampleTitles[0]);
        s.set(WatchlistKeys.watchlist, true);
        expect(s.failed, {'movie-900001'});
        expect(s.config.containsKey(WatchlistKeys.items), isFalse);
        WatchlistState.makePictures = (client, t) async => placeholderPictures(0);
        await s.retryPictures();
        expect(s.failed, isEmpty);
        expect((s.config[WatchlistKeys.items] as List), hasLength(1));
      },
    );
  });

  group('with the editor', () {
    late SetupEnvironment env;
    setUpAll(() async {
      env = SetupEnvironment(
        supportFolder: Directory.systemTemp.createTempSync('tvsetup-watchlist-editor'),
        secrets: MemorySecretStore(),
        launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
        launcherApk: Uint8List(1),
        themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
      );
      WatchlistState.client = goodTmdb().client();
      var n = 0;
      WatchlistState.makePictures = (client, t) async => placeholderPictures(n++);
    });

    test(
      'the draft carries the watchlist, its posters and scenes, on every theme, and passes the theme check',
      () async {
        final e = EditorController(SetupController(env)..openDemo());
        await pumpEventQueue();
        await e.watch.saveKey(fakeV3);
        for (final t in sampleTitles.take(4)) {
          await e.watch.add(t);
        }
        e.watch.set(WatchlistKeys.watchlist, true);
        e.watch.set(WatchlistKeys.deck, true);
        expect(e.unsent, isTrue, reason: 'a watchlist change is a change to send');
        for (final theme in env.themes) {
          e.chooseTheme(theme);
          final d = e.draft();
          final config = jsonDecode(utf8.decode(d.files['config.json']!)) as Map<String, dynamic>;
          expect(config[WatchlistKeys.watchlist], isTrue);
          expect((config[WatchlistKeys.items] as List), hasLength(4));
          expect(config[WatchlistKeys.deck], isTrue);
          expect(d.files.keys.where((k) => k.startsWith('watchlist/')), hasLength(8));
          expect(d.check(), isEmpty);
          expect(utf8.decode(d.files['config.json']!), isNot(contains(fakeV3)), reason: 'the key never goes to the TV');
          // config.json goes last, after the posters it names.
          final order = Installer.writeOrder(d.files.keys);
          expect(order.last, 'config.json');
          expect(order.indexOf('watchlist/tv-900003.jpg'), lessThan(order.indexOf('config.json')));
        }
        await e.watch.removeKey();
        e.dispose();
      },
    );
  });

  group('removals on the TV', () {
    Installer installer(FakeTv tv) => Installer(
      tv: tv,
      profile: DeviceProfile(DeviceInfo.parse(deviceDump()), LauncherInfo.current),
      launcher: LauncherInfo.current,
      apk: Uint8List(1),
      theme: ruska(),
      backupFolder: Directory.systemTemp.createTempSync('tvsetup-removals'),
      log: SetupLog(),
    );

    test('read from watchlist_removed.json, then cleared', () async {
      final tv = FakeTv({"watchlist_removed.json' ]; then cat": '{"removed":[{"key":"movie-900001","title":"x"}]}'});
      final i = installer(tv);
      expect(await i.watchlistRemovals(), {'movie-900001'});
      await i.clearWatchlistRemovals();
      expect(tv.commands.last, contains("rm -f '${LauncherInfo.current.themeDir}/watchlist_removed.json'"));
      expect(tv.commands.last, contains('content delete'));
    });

    test('none, or a TV that can\'t be read: nothing comes off', () async {
      expect(await installer(FakeTv({})).watchlistRemovals(), isEmpty);
    });
  });

  group('TMDB\'s attribution', () {
    test('the logo is TMDB\'s file unchanged, drawn with its own gradient', () {
      final bytes = File('assets/credits/tmdb-blue-short.svg').readAsBytesSync();
      // TMDB names the file by this hash: the Primary short (blue) logo as they serve it.
      expect(sha256.convert(bytes).toString(), '8e7b30f73a4020692ccca9c88bafe5dcb6f8a62a4c6bc55cd9ba82bb2cd95f6c');
      final svg = TmdbLogo.inlineStyle(utf8.decode(bytes));
      expect(svg, contains('fill="url(#linear-gradient)"'));
      expect(svg, isNot(contains('class="cls-1"')));
      expect(svg.replaceAll(' fill="url(#linear-gradient)"', ' class="cls-1"'), utf8.decode(bytes));
    });

    test('the notice, word for word', () {
      expect(TmdbCredit.notice, 'This product uses the TMDB API but is not endorsed or certified by TMDB.');
    });
  });
}
