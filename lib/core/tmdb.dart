// TMDB (The Movie Database), for the watchlist and the mood cards: title search, where a title streams, and the
// pictures. Only this app talks to TMDB. The launcher never does: it has no TMDB code and no key setting, and draws
// only the pictures put in its theme folder. So the person's key stays in this device's secret store and is never
// written to the TV, the log, a file of this app or an error message.
//
// Each person brings their own key from a free TMDB account: either the API key (v3, 32 hex digits, sent as the
// api_key parameter) or the API Read Access Token (a long token starting "eyJ", sent as a Bearer header). Both work
// for everything here.
//
// Some Indian ISPs (Jio, BSNL among them) block TMDB by DNS. The API is asked at api.themoviedb.org first and at
// api.tmdb.org, TMDB's second name for it, when the first can't be reached, as TV Studio does. A blocked network shows
// as no answer, a broken TLS handshake or an ISP's own page instead of TMDB's JSON; all of those are "can't be
// reached", told apart from TMDB's own answer that the key is wrong.
//
// Import my TMDB watchlist uses TMDB's own v4 sign-in: a request token (signed with the person's Read Access Token; a
// v3 key can't), approved by the person on themoviedb.org in their own browser, then swapped for their access token
// and account id ([TmdbUser]). With those the app reads their watchlist, films and shows, and nothing else; it never
// writes to TMDB. The access token and account id are kept in the secret store and never logged or shown.
//
// Plain Dart, no Flutter: the HTTP call is a function, so tests answer it without a network.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One HTTP GET: the status and the body. Throws (SocketException, HandshakeException, TimeoutException, ...) when
/// there is no answer.
typedef TmdbGet = Future<({int status, Uint8List body})> Function(Uri url, Map<String, String> headers);

/// One HTTP POST or DELETE with a JSON body, for TMDB's sign-in. Throws like [TmdbGet] when there is no answer.
typedef TmdbSend = Future<({int status, Uint8List body})> Function(
  String method,
  Uri url,
  Map<String, String> headers,
  Map<String, Object?> body,
);

/// A TMDB key as the person pasted it.
class TmdbKey {
  TmdbKey._(this.value, this.readToken);

  /// The key itself. Never logged, shown only masked ([masked]).
  final String value;

  /// True for an API Read Access Token (Bearer), false for a v3 API key.
  final bool readToken;

  static final _v3 = RegExp(r'^[0-9a-f]{32}$');
  static final _token = RegExp(r'^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$');

  /// [text] as a key, or null when it is neither kind. Spaces, line breaks and "Bearer " pasted with it are dropped.
  static TmdbKey? parse(String text) {
    var t = text.replaceAll(RegExp(r'\s+'), '');
    if (t.toLowerCase().startsWith('bearer')) t = t.substring(6);
    if (_v3.hasMatch(t.toLowerCase())) return TmdbKey._(t.toLowerCase(), false);
    if (t.length >= 40 && t.length <= 2048 && _token.hasMatch(t)) return TmdbKey._(t, true);
    return null;
  }

  /// What the page shows: the kind, and the key as dots with its last four characters.
  String get masked => '${'•' * 8} ${value.substring(value.length - 4)}';

  String get kind => readToken ? 'API Read Access Token' : 'API key';

  @override
  String toString() => 'TmdbKey($kind)';
}

/// Why a TMDB call didn't work, in words for the page. [kind] is all the log ever gets.
class TmdbProblem implements Exception {
  const TmdbProblem(this.kind, this.message);
  final TmdbFailure kind;
  final String message;

  static const wrongKey = TmdbProblem(
    TmdbFailure.wrongKey,
    'TMDB says this key is wrong. Copy it again from your TMDB account (Settings, API).',
  );
  static const unreachable = TmdbProblem(
    TmdbFailure.unreachable,
    'TMDB can\'t be reached on this network (some ISPs block it; try another network or Private DNS on this device).',
  );
  static const busy = TmdbProblem(TmdbFailure.busy, 'TMDB is busy right now. Try again in a minute.');
  static const odd = TmdbProblem(TmdbFailure.odd, 'TMDB gave an answer this app doesn\'t understand. Try again later.');
  static const needsReadToken = TmdbProblem(
    TmdbFailure.needsReadToken,
    'Signing in to TMDB needs your API Read Access Token (the long one under Settings, API on themoviedb.org), not '
    'the API key. Use Change above and paste the Read Access Token; it works for everything else too.',
  );
  static const notApproved = TmdbProblem(
    TmdbFailure.notApproved,
    'TMDB hasn\'t seen your approval yet. Press Approve on the TMDB page first, then come back.',
  );
  static const linkExpired = TmdbProblem(
    TmdbFailure.linkExpired,
    'That sign-in link ran out (TMDB keeps one for 15 minutes). Start again for a new one.',
  );
  static const signedOut = TmdbProblem(
    TmdbFailure.signedOut,
    'TMDB no longer accepts this sign-in (it was signed out or ran out). Sign in again to import your watchlist.',
  );

  @override
  String toString() => 'TmdbProblem(${kind.name})';
}

enum TmdbFailure { wrongKey, unreachable, busy, odd, needsReadToken, notApproved, linkExpired, signedOut }

/// The person's own TMDB sign-in (TMDB's v4 user access token and the account it belongs to), made when they approve
/// this app on themoviedb.org. It can read their account's lists; this app only reads the watchlist with it. Kept in
/// the secret store with the key, and never logged, shown, written to a file or sent anywhere but TMDB: [toString]
/// says nothing about it.
class TmdbUser {
  const TmdbUser._(this.accessToken, this.accountId);

  final String accessToken;

  /// TMDB's v4 account id (a 24-digit hex string), part of the watchlist's address.
  final String accountId;

  static final _token = RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$');
  static final _account = RegExp(r'^[A-Za-z0-9]{1,64}$');

  static TmdbUser? of(Object? token, Object? account) {
    if (token is! String || account is! String) return null;
    if (token.length < 20 || token.length > 4096 || !_token.hasMatch(token) || !_account.hasMatch(account)) {
      return null;
    }
    return TmdbUser._(token, account);
  }

  /// What the secret store keeps under [TmdbClient.userSecret].
  String toSecret() => jsonEncode({'access_token': accessToken, 'account_id': accountId});

  static TmdbUser? fromSecret(String? text) {
    if (text == null) return null;
    try {
      final j = jsonDecode(text);
      return j is Map ? of(j['access_token'], j['account_id']) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() => 'TmdbUser()';
}

/// One search result, or a title on the watchlist as TMDB has it.
class TmdbTitle {
  const TmdbTitle({
    required this.kind,
    required this.id,
    required this.title,
    this.year = '',
    this.posterPath,
    this.backdropPath,
    this.genres = const [],
  });

  /// 'movie' or 'tv'.
  final String kind;
  final int id;
  final String title, year;

  /// TMDB's picture paths ("/abc.jpg"), each fetched from image.tmdb.org.
  final String? posterPath, backdropPath;

  /// TMDB's genre ids.
  final List<int> genres;

  /// What names it on the TV and in watchlist_removed.json: "movie-603", "tv-1396" (TV Studio's keys).
  String get key => '$kind-$id';

  static TmdbTitle? fromSearch(Object? j) {
    if (j is! Map) return null;
    final kind = j['media_type'], id = j['id'];
    if ((kind != 'movie' && kind != 'tv') || id is! int) return null;
    final title = (kind == 'movie' ? j['title'] : j['name']);
    if (title is! String || title.trim().isEmpty) return null;
    final date = kind == 'movie' ? j['release_date'] : j['first_air_date'];
    String? path(Object? p) => p is String && RegExp(r'^/[A-Za-z0-9_.-]+$').hasMatch(p) ? p : null;
    return TmdbTitle(
      kind: kind as String,
      id: id,
      title: title.trim(),
      year: date is String && date.length >= 4 ? date.substring(0, 4) : '',
      posterPath: path(j['poster_path']),
      backdropPath: path(j['backdrop_path']),
      genres: [
        if (j['genre_ids'] is List)
          for (final g in j['genre_ids'] as List)
            if (g is int) g,
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'kind': kind,
    'id': id,
    'title': title,
    'year': year,
    'poster': ?posterPath,
    'backdrop': ?backdropPath,
    'genres': genres,
  };

  static TmdbTitle? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = j['kind'], id = j['id'], title = j['title'];
    if ((kind != 'movie' && kind != 'tv') || id is! int || title is! String) return null;
    String? path(Object? p) => p is String && RegExp(r'^/[A-Za-z0-9_.-]+$').hasMatch(p) ? p : null;
    return TmdbTitle(
      kind: kind as String,
      id: id,
      title: title,
      year: j['year'] is String ? j['year'] as String : '',
      posterPath: path(j['poster']),
      backdropPath: path(j['backdrop']),
      genres: [
        if (j['genres'] is List)
          for (final g in j['genres'] as List)
            if (g is int) g,
      ],
    );
  }

  @override
  String toString() => 'TmdbTitle($key)';
}

/// Where a title streams in one country, as TMDB lists it (its data comes from JustWatch): provider ids and names
/// by kind of offer.
typedef Providers = List<({String offer, int id, String name})>;

class TmdbClient {
  TmdbClient({TmdbGet? get, TmdbSend? send}) : _get = get ?? httpGet, _send = send ?? httpSend;

  final TmdbGet _get;
  final TmdbSend _send;

  /// The secret store's name for the person's sign-in ([TmdbUser]), next to the key's.
  static const userSecret = 'tmdb-user';

  /// TMDB's website, where the person approves this app. Some ISPs block it (and the API) by DNS.
  static const siteHost = 'www.themoviedb.org';

  /// The page where the person approves [requestToken] (TMDB's v4 sign-in, step 2).
  static Uri approvePage(String requestToken) => Uri.https(siteHost, '/auth/access', {'request_token': requestToken});

  /// api.themoviedb.org, then api.tmdb.org (the same API under TMDB's second name) when the first can't be reached.
  static const hosts = ['api.themoviedb.org', 'api.tmdb.org'];
  static const imageHost = 'image.tmdb.org';

  /// The host that answered last, tried first next time.
  String _host = hosts.first;
  String get host => _host;

  /// GETs [path] with [query], signed with [key], from the first host that answers. A missing answer from one host
  /// goes on to the next; TMDB's own answer (good or bad) ends it.
  Future<Object?> _call(TmdbKey key, String path, [Map<String, String> query = const {}]) async {
    final order = [_host, ...hosts.where((h) => h != _host)];
    for (final h in order) {
      final url = Uri.https(h, path, {...query, if (!key.readToken) 'api_key': key.value});
      final ({int status, Uint8List body}) r;
      try {
        r = await _get(url, {'Accept': 'application/json', if (key.readToken) 'Authorization': 'Bearer ${key.value}'});
      } catch (_) {
        // No answer from this host: nothing about it (the URL carries the key) goes anywhere.
        continue;
      }
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(r.body));
      } catch (_) {
        // An ISP's block page or a captive portal, not TMDB: the same as no answer.
        continue;
      }
      if (json is! Map) continue;
      _host = h;
      if (r.status == 401 || json['status_code'] == 7 || json['status_code'] == 3) throw TmdbProblem.wrongKey;
      if (r.status == 429 || r.status >= 500) throw TmdbProblem.busy;
      if (r.status != 200) throw TmdbProblem.odd;
      return json;
    }
    throw TmdbProblem.unreachable;
  }

  /// POSTs or DELETEs [body] to [path] with [bearer], from the first host that answers. Returns TMDB's status and
  /// JSON; throws [TmdbProblem.unreachable] when neither host answers with JSON.
  Future<({int status, Map<Object?, Object?> json})> _sendJson(
    String method,
    String bearer,
    String path,
    Map<String, Object?> body,
  ) async {
    final order = [_host, ...hosts.where((h) => h != _host)];
    for (final h in order) {
      final ({int status, Uint8List body}) r;
      try {
        r = await _send(method, Uri.https(h, path), {
          'Accept': 'application/json',
          'Content-Type': 'application/json;charset=utf-8',
          'Authorization': 'Bearer $bearer',
        }, body);
      } catch (_) {
        continue; // nothing about it goes anywhere: the request carries tokens
      }
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(r.body));
      } catch (_) {
        continue;
      }
      if (json is! Map) continue;
      _host = h;
      if (r.status == 429 || r.status >= 500) throw TmdbProblem.busy;
      return (status: r.status, json: json);
    }
    throw TmdbProblem.unreachable;
  }

  /// TMDB's v4 sign-in, step 1: a request token (good for 15 minutes) for the person to approve on [approvePage].
  /// TMDB signs this with the app's API Read Access Token; a v3 API key can't ([TmdbProblem.needsReadToken]).
  Future<String> requestToken(TmdbKey key) async {
    if (!key.readToken) throw TmdbProblem.needsReadToken;
    final r = await _sendJson('POST', key.value, '/4/auth/request_token', const {});
    final token = r.json['request_token'];
    if (r.status == 401 || r.json['status_code'] == 7) throw TmdbProblem.wrongKey;
    if (r.status != 200 || r.json['success'] != true || token is! String || token.isEmpty || token.length > 4096) {
      throw TmdbProblem.odd;
    }
    return token;
  }

  /// Step 3, once the person has approved [requestToken]: their access token and account id. Until they have,
  /// TMDB says no ([TmdbProblem.notApproved]); after 15 minutes the token is gone ([TmdbProblem.linkExpired]).
  Future<TmdbUser> accessToken(TmdbKey key, String requestToken) async {
    if (!key.readToken) throw TmdbProblem.needsReadToken;
    final r = await _sendJson('POST', key.value, '/4/auth/access_token', {'request_token': requestToken});
    if (r.status == 200 && r.json['success'] == true) {
      return TmdbUser.of(r.json['access_token'], r.json['account_id']) ?? (throw TmdbProblem.odd);
    }
    final code = r.json['status_code'];
    if (code == 7) throw TmdbProblem.wrongKey;
    // 33: the request token is invalid (it ran out, or was already used).
    if (code == 33) throw TmdbProblem.linkExpired;
    if (r.status >= 400 && r.status < 500) throw TmdbProblem.notApproved;
    throw TmdbProblem.odd;
  }

  /// Ends [user]'s sign-in on TMDB too (DELETE /4/auth/access_token). Best effort: whatever TMDB says, the caller has
  /// already forgotten it on this device.
  Future<bool> signOut(TmdbUser user, {TmdbKey? key}) async {
    try {
      final bearer = key != null && key.readToken ? key.value : user.accessToken;
      final r = await _sendJson('DELETE', bearer, '/4/auth/access_token', {'access_token': user.accessToken});
      return r.status == 200 && r.json['success'] == true;
    } on TmdbProblem {
      return false;
    }
  }

  /// The most pages of one kind read from a watchlist (20 titles a page): more than the TV's 140 in all.
  static const maxWatchlistPages = 10;

  /// [user]'s TMDB watchlist, films then shows, each oldest first (the order they were added). Read only.
  Future<({List<TmdbTitle> movies, List<TmdbTitle> shows})> watchlist(TmdbUser user) async {
    final key = TmdbKey._(user.accessToken, true);
    Future<List<TmdbTitle>> read(String kind) async {
      final out = <TmdbTitle>[];
      for (var page = 1; page <= maxWatchlistPages; page++) {
        final Object? j;
        try {
          j = await _call(key, '/4/account/${user.accountId}/$kind/watchlist', {
            'page': '$page',
            'sort_by': 'created_at.asc',
            'language': 'en-US',
          });
        } on TmdbProblem catch (p) {
          // With a user token, a 401 means the sign-in itself is gone, not the app's key.
          throw p.kind == TmdbFailure.wrongKey ? TmdbProblem.signedOut : p;
        }
        if (j is! Map || j['results'] is! List) throw TmdbProblem.odd;
        for (final r in j['results'] as List) {
          if (TmdbTitle.fromSearch(r is Map ? {...r, 'media_type': kind} : r) case final t?) out.add(t);
        }
        final pages = j['total_pages'];
        if (pages is! int || page >= pages) break;
      }
      return out;
    }

    return (movies: await read('movie'), shows: await read('tv'));
  }

  /// Whether TMDB's website (where the person approves this app) answers on this network. Over HTTPS an ISP's block
  /// page can't pass for it, so any answer from it counts; no answer or a broken handshake means it's blocked here
  /// (some Indian ISPs, JioFiber among them, block TMDB by DNS). The person's browser may still differ (its own
  /// secure DNS), so this only warns.
  Future<bool> siteReachable() async {
    try {
      final r = await _get(Uri.https(siteHost, '/robots.txt'), const {});
      return r.status > 0 && r.status < 500;
    } catch (_) {
      return false;
    }
  }

  /// Whether [key] works: returns normally, or throws [TmdbProblem] saying the key is wrong or TMDB can't be reached.
  Future<void> check(TmdbKey key) async {
    final j = await _call(key, '/3/authentication');
    if (j is! Map || j['success'] != true) throw TmdbProblem.odd;
  }

  /// Movies and shows for [query], in TMDB's order.
  Future<List<TmdbTitle>> search(TmdbKey key, String query) async {
    final j = await _call(key, '/3/search/multi', {
      'query': query,
      'include_adult': 'false',
      'language': 'en-US',
      'page': '1',
    });
    final results = j is Map ? j['results'] : null;
    if (results is! List) return const [];
    return [for (final r in results) ?TmdbTitle.fromSearch(r)];
  }

  /// Where [t] streams in [region] (two letters, like IN), best offers first; empty when TMDB doesn't know.
  Future<Providers> providers(TmdbKey key, TmdbTitle t, String region) async {
    final j = await _call(key, '/3/${t.kind}/${t.id}/watch/providers');
    final results = j is Map ? j['results'] : null;
    final here = results is Map ? results[region] : null;
    if (here is! Map) return const [];
    final out = <({String offer, int id, String name})>[];
    for (final offer in const ['flatrate', 'free', 'ads', 'rent', 'buy']) {
      final list = here[offer];
      if (list is! List) continue;
      final sorted = [
        for (final p in list)
          if (p is Map && p['provider_id'] is int)
            (
              offer: offer,
              id: p['provider_id'] as int,
              name: p['provider_name'] is String ? p['provider_name'] as String : '',
              priority: p['display_priority'] is int ? p['display_priority'] as int : 99,
            ),
      ]..sort((a, b) => a.priority.compareTo(b.priority));
      out.addAll([for (final p in sorted) (offer: p.offer, id: p.id, name: p.name)]);
    }
    return out;
  }

  /// The pictures a character can be cut out of, as TV Studio picks them (helper/tmdb.py title_record): posters without
  /// words, then backdrops without words, then a few English posters, best voted first. [scene] is the best backdrop
  /// without words; [lead] the lead actor's photo, to find them in the pictures.
  Future<({List<({String path, String size})> pictures, String? scene, String? lead})> cutOutPictures(
    TmdbKey key,
    TmdbTitle t,
  ) async {
    final credits = t.kind == 'tv' ? 'aggregate_credits' : 'credits';
    final j = await _call(key, '/3/${t.kind}/${t.id}', {
      'append_to_response': 'images,$credits',
      'include_image_language': 'xx,null,en',
    });
    if (j is! Map) throw TmdbProblem.odd;
    num n(Map i, String k) => i[k] is num ? i[k] as num : 0;
    List<String> best(String kind, bool Function(Object? lang) wanted, int most) {
      final all = j['images'] is Map ? (j['images'] as Map)[kind] : null;
      final list = [
        if (all is List)
          for (final i in all)
            if (i is Map && i['file_path'] is String && wanted(i['iso_639_1'])) i,
      ];
      final order = {for (final (k, i) in list.indexed) i: k};
      list.sort((a, b) {
        for (final k in const ['vote_average', 'vote_count', 'width']) {
          final c = n(b, k).compareTo(n(a, k));
          if (c != 0) return c;
        }
        return order[a]!.compareTo(order[b]!);
      });
      return [for (final i in list.take(most)) i['file_path'] as String];
    }

    bool noWords(Object? lang) => lang == null || lang == '' || lang == 'xx';
    final backdrops = best('backdrops', noWords, 8);
    final cast = j[credits] is Map ? (j[credits] as Map)['cast'] : null;
    final first = cast is List && cast.isNotEmpty ? cast.first : null;
    return (
      pictures: [
        for (final p in best('posters', noWords, 8)) (path: p, size: 'w780'),
        for (final p in backdrops) (path: p, size: 'w1280'),
        for (final p in best('posters', (l) => l == 'en', 4)) (path: p, size: 'w780'),
      ],
      scene: backdrops.firstOrNull,
      lead: first is Map && first['profile_path'] is String ? first['profile_path'] as String : null,
    );
  }

  /// A picture from image.tmdb.org at [size] ("w342", "w1280"). Needs no key.
  Future<Uint8List> picture(String path, String size) async {
    if (!RegExp(r'^/[A-Za-z0-9_.-]+$').hasMatch(path) || !RegExp(r'^([wh]\d{2,4}|original)$').hasMatch(size)) {
      throw TmdbProblem.odd;
    }
    final ({int status, Uint8List body}) r;
    try {
      r = await _get(Uri.https(imageHost, '/t/p/$size$path'), const {});
    } catch (_) {
      throw TmdbProblem.unreachable;
    }
    final b = r.body;
    final jpeg = b.length > 3 && b[0] == 0xFF && b[1] == 0xD8;
    final png = b.length > 8 && b[0] == 0x89 && b[1] == 0x50;
    if (r.status != 200 || !(jpeg || png)) throw TmdbProblem.unreachable;
    return b;
  }

  /// The real GET: 15 s for an answer, 8 MB at most.
  static Future<({int status, Uint8List body})> httpGet(Uri url, Map<String, String> headers) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(url).timeout(const Duration(seconds: 15));
      headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 15));
      final out = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 15))) {
        out.add(chunk);
        if (out.length > 8 * 1024 * 1024) throw const HttpException('too big');
      }
      return (status: res.statusCode, body: out.takeBytes());
    } finally {
      client.close(force: true);
    }
  }
}

/// The real POST or DELETE: a JSON body, 15 s for an answer, 1 MB at most.
Future<({int status, Uint8List body})> httpSend(
  String method,
  Uri url,
  Map<String, String> headers,
  Map<String, Object?> body,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.openUrl(method, url).timeout(const Duration(seconds: 15));
    headers.forEach(req.headers.set);
    final bytes = utf8.encode(jsonEncode(body));
    req.contentLength = bytes.length;
    req.add(bytes);
    final res = await req.close().timeout(const Duration(seconds: 15));
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(const Duration(seconds: 15))) {
      out.add(chunk);
      if (out.length > 1024 * 1024) throw const HttpException('too big');
    }
    return (status: res.statusCode, body: out.takeBytes());
  } finally {
    client.close(force: true);
  }
}

/// The country for "where it streams": the second part of a locale like en_IN or hi-IN, else India (where this app's
/// streaming apps are known).
String regionOf(String localeName) {
  final m = RegExp(r'^[a-zA-Z]{2,3}[_-]([A-Z]{2})\b').firstMatch(localeName);
  return m?[1] ?? 'IN';
}
