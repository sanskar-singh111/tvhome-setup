// Import my TMDB watchlist: TMDB's v4 sign-in (request token, the person approves in their browser, access token),
// the watchlist read page by page, merged without duplicates (the list's own order kept, new titles at the end), kept
// in the secret store, Sign out of TMDB, and a blocked themoviedb.org. TMDB is a fake (support/tmdb_account.dart); no
// token here is anyone's.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/tmdb.dart';
import 'package:tvsetup/core/watchlist.dart';
import 'package:tvsetup/editor/watchlist_state.dart';

import 'support/posters.dart';
import 'support/tmdb_account.dart';
import 'watchlist_test.dart' show fakeToken, fakeV3, goodTmdb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAccount account;
  TmdbClient client() {
    final good = goodTmdb();
    return TmdbClient(get: (u, h) => account.get(u, h, good.answer), send: account.send);
  }

  setUp(() => account = FakeAccount(appToken: fakeToken));

  group('the client', () {
    test('a v3 API key can\'t start a sign-in, and nothing is sent', () async {
      await expectLater(
        client().requestToken(TmdbKey.parse(fakeV3)!),
        throwsA(isA<TmdbProblem>().having((p) => p.kind, 'kind', TmdbFailure.needsReadToken)),
      );
      expect(account.sent, isEmpty);
    });

    test('request token, approve page, then the access token once approved', () async {
      final c = client(), key = TmdbKey.parse(fakeToken)!;
      final token = await c.requestToken(key);
      final first = account.sent.single;
      expect(
        [first.method, first.url.host, first.url.path, first.auth],
        ['POST', 'api.themoviedb.org', '/4/auth/request_token', 'Bearer $fakeToken'],
      );
      expect(TmdbClient.approvePage(token).toString(), 'https://www.themoviedb.org/auth/access?request_token=$token');

      await expectLater(
        c.accessToken(key, token),
        throwsA(isA<TmdbProblem>().having((p) => p.kind, 'kind', TmdbFailure.notApproved)),
      );
      account.approved.add(token);
      final user = await c.accessToken(key, token);
      expect([user.accessToken, user.accountId], [fakeUserToken, fakeAccountId]);
      expect('$user', 'TmdbUser()', reason: 'nothing of the sign-in in its words');
      expect(account.sent.last.body, {'request_token': token});

      account.expired.add(token);
      await expectLater(
        c.accessToken(key, token),
        throwsA(isA<TmdbProblem>().having((p) => p.kind, 'kind', TmdbFailure.linkExpired)),
      );
    });

    test('the watchlist: every page of films and of shows, oldest first, with the person\'s token', () async {
      account
        ..movies = madeUpTitles('movie', 45)
        ..shows = madeUpTitles('tv', 3, from: 700000);
      final user = TmdbUser.of(fakeUserToken, fakeAccountId)!;
      final w = await client().watchlist(user);
      expect(w.movies.length, 45);
      expect(w.shows.map((t) => t.key), ['tv-700000', 'tv-700001', 'tv-700002']);
      final reads = account.sent.where((s) => s.url.path.contains('/watchlist')).toList();
      expect(reads.length, 3 + 1, reason: 'three pages of films, one of shows');
      for (final r in reads) {
        expect(r.method, 'GET');
        expect(r.auth, 'Bearer $fakeUserToken');
        expect(r.url.queryParameters['sort_by'], 'created_at.asc');
        expect(r.url.queryParameters.containsKey('api_key'), isFalse);
      }
      expect(account.sent.where((s) => s.method != 'GET'), isEmpty, reason: 'read only');
      expect(w.movies.first.posterPath, '/placeholder800000.jpg');
    });

    test('a sign-in TMDB no longer accepts is "signed out", not a wrong key', () async {
      account.tokenValid = false;
      await expectLater(
        client().watchlist(TmdbUser.of(fakeUserToken, fakeAccountId)!),
        throwsA(isA<TmdbProblem>().having((p) => p.kind, 'kind', TmdbFailure.signedOut)),
      );
    });

    test('a blocked themoviedb.org is told apart, and the API\'s second name is used', () async {
      account.blockedHosts.addAll([TmdbClient.siteHost, 'api.themoviedb.org']);
      final c = client();
      expect(await c.siteReachable(), isFalse);
      await c.requestToken(TmdbKey.parse(fakeToken)!);
      expect(c.host, 'api.tmdb.org');
      account.blockedHosts.clear();
      expect(await c.siteReachable(), isTrue);
    });
  });

  group('merging', () {
    WatchTitle w(String kind, int id) => WatchTitle(TmdbTitle(kind: kind, id: id, title: '$kind $id'));
    TmdbTitle t(String kind, int id) => TmdbTitle(kind: kind, id: id, title: '$kind $id');

    test('titles already here keep their places; new ones go at the end in TMDB\'s order, once each', () {
      final have = [w('tv', 2), w('movie', 1), w('movie', 9)];
      final incoming = WatchlistData.interleave(
        [t('movie', 1), t('movie', 3), t('movie', 5)],
        [t('tv', 2), t('tv', 4)],
      );
      expect(incoming.map((x) => x.key), ['movie-1', 'tv-2', 'movie-3', 'tv-4', 'movie-5']);
      final plan = WatchlistData.importPlan(have, [...incoming, t('movie', 3)]);
      expect(plan.add.map((x) => x.key), ['movie-3', 'tv-4', 'movie-5']);
      expect([plan.already, plan.noRoom], [2, 0]);
      // A film and a show may share an id: they are different titles.
      expect(WatchlistData.importPlan([w('movie', 7)], [t('tv', 7)]).add.single.key, 'tv-7');
    });

    test('no more than the TV takes', () {
      final have = [for (var i = 0; i < WatchlistData.maxTitles - 2; i++) w('movie', i)];
      final plan = WatchlistData.importPlan(have, [for (var i = 0; i < 5; i++) t('tv', i)]);
      expect([plan.add.length, plan.noRoom], [2, 3]);
    });
  });

  group('the page\'s state', () {
    late Directory folder;
    late MemorySecretStore secrets;
    late SetupLog log;
    late List<Uri> opened;

    setUp(() {
      folder = Directory.systemTemp.createTempSync('tvsetup-import');
      secrets = MemorySecretStore();
      log = SetupLog();
      opened = [];
      WatchlistState.client = client();
      WatchlistState.openPage = (u) async {
        opened.add(u);
        return true;
      };
      WatchlistState.approvalPoll = const Duration(milliseconds: 20);
      var n = 0;
      WatchlistState.makePictures = (c, t) async => placeholderPictures(n++);
      WatchlistState.region = 'IN';
    });
    tearDown(() => folder.deleteSync(recursive: true));

    Future<WatchlistState> state({String key = fakeToken}) async {
      await secrets.write(WatchlistState.secretName, key);
      final s = WatchlistState(secrets: secrets, folder: folder, log: log);
      await pumpEventQueue();
      return s;
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(done(), isTrue);
    }

    test('sign in, import into the list, keep the sign-in secret, sign out', () async {
      account
        ..movies = [sampleTitles[0], sampleTitles[1], sampleTitles[3]]
        ..shows = [sampleTitles[2]];
      final s = await state();
      // The person's own list first, in their order, with one title that is also on TMDB.
      await s.add(sampleTitles[3]);
      await s.add(sampleTitles[7]);
      await s.settled();
      expect(s.signIn, SignIn.out);

      await s.importFromTmdb();
      expect(s.signIn, SignIn.waiting);
      expect(opened.single.toString(), 'https://www.themoviedb.org/auth/access?request_token=request-token-1');
      expect(s.siteReachable, isTrue);
      // Asked again while the person hasn't approved: still waiting, no complaint.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(s.signIn, isIn([SignIn.waiting, SignIn.finishing]), reason: 'a check may be under way');
      expect(s.signInProblem, isNull);

      account.approved.add('request-token-1');
      await until(() => s.signIn == SignIn.signedIn && !s.importing);
      await s.settled();

      expect(s.titles.map((t) => t.tmdb.title), [
        'Harbour Lights',
        'Static',
        'The Night Garden',
        'Laugh Lines',
        'Orbit Nine',
      ]);
      expect(s.imported, 'Added 3 titles from your TMDB watchlist; 1 title was already here.');
      expect(s.setting<bool>(WatchlistKeys.watchlist, false), isTrue);
      expect(s.pictures.length, 5);
      expect(TmdbUser.fromSecret(await secrets.read(TmdbClient.userSecret))?.accessToken, fakeUserToken);
      expect(account.sent.where((x) => x.url.path.startsWith('/3/account')), isEmpty, reason: 'no username fetched');

      // Import again: nothing new, nothing doubled.
      await s.importFromTmdb();
      expect(s.titles.length, 5);
      expect(s.imported, 'Nothing new on your TMDB watchlist; 4 titles were already here.');

      // A new start reads the sign-in back.
      final again = await state();
      await pumpEventQueue();
      expect(again.signIn, SignIn.signedIn);
      again.dispose();

      await s.signOut();
      expect(s.signIn, SignIn.out);
      expect(await secrets.read(TmdbClient.userSecret), isNull);
      await pumpEventQueue();
      final bye = account.sent.last;
      expect(
        [bye.method, bye.url.path, bye.body],
        [
          'DELETE',
          '/4/auth/access_token',
          {'access_token': fakeUserToken},
        ],
      );
      expect(account.tokenValid, isFalse);

      // Nothing of the sign-in in the log or the files.
      final words = [log.lines.join('\n'), File('${folder.path}/watchlist.json').readAsStringSync()].join('\n');
      for (final secret in [fakeUserToken, fakeAccountId, 'request-token-1', fakeToken]) {
        expect(words, isNot(contains(secret)));
      }
      expect(log.lines.join('\n'), contains('watchlist: imported from TMDB: 3 films and 1 shows there, 3 added'));
      s.dispose();
    });

    test('a v3 API key says the Read Access Token is needed, and asks TMDB nothing', () async {
      final s = await state(key: fakeV3);
      expect(s.keyCanSignIn, isFalse);
      await s.importFromTmdb();
      expect(s.signIn, SignIn.out);
      expect(s.signInProblem, contains('API Read Access Token'));
      expect(opened, isEmpty);
      expect(account.sent.where((x) => x.method != 'GET'), isEmpty);
      s.dispose();
    });

    test('a blocked themoviedb.org is said as the sign-in starts', () async {
      account.blockedHosts.add(TmdbClient.siteHost);
      final s = await state();
      await s.importFromTmdb();
      expect(s.signIn, SignIn.waiting);
      expect(s.siteReachable, isFalse);
      expect(log.lines.join('\n'), contains('themoviedb.org didn\'t answer here'));
      s.cancelSignIn();
      expect(s.signIn, SignIn.out);
      s.dispose();
    });

    test('I\'ve approved it before approving says so; a run-out link ends the wait', () async {
      WatchlistState.approvalPoll = const Duration(hours: 1);
      final s = await state();
      await s.importFromTmdb();
      await s.finishSignIn();
      expect([s.signIn, s.signInProblem], [SignIn.waiting, TmdbProblem.notApproved.message]);
      account.expired.add('request-token-1');
      await s.finishSignIn();
      expect([s.signIn, s.signInProblem], [SignIn.out, TmdbProblem.linkExpired.message]);
      s.dispose();
    });

    test('a sign-in revoked on TMDB is forgotten here, and says to sign in again', () async {
      await secrets.write(TmdbClient.userSecret, TmdbUser.of(fakeUserToken, fakeAccountId)!.toSecret());
      account.tokenValid = false;
      final s = await state();
      await pumpEventQueue();
      expect(s.signIn, SignIn.signedIn);
      await s.importFromTmdb();
      expect(s.signIn, SignIn.out);
      expect(s.signInProblem, TmdbProblem.signedOut.message);
      expect(await secrets.read(TmdbClient.userSecret), isNull);
      s.dispose();
    });
  });
}
