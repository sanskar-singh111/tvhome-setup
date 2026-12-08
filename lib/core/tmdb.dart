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
// Plain Dart, no Flutter: the HTTP call is a function, so tests answer it without a network.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One HTTP GET: the status and the body. Throws (SocketException, HandshakeException, TimeoutException, ...) when
/// there is no answer.
typedef TmdbGet = Future<({int status, Uint8List body})> Function(Uri url, Map<String, String> headers);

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

  @override
  String toString() => 'TmdbProblem(${kind.name})';
}

enum TmdbFailure { wrongKey, unreachable, busy, odd }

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
  TmdbClient({TmdbGet? get}) : _get = get ?? httpGet;

  final TmdbGet _get;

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

  /// A picture from image.tmdb.org at [size] ("w342", "w1280"). Needs no key.
  Future<Uint8List> picture(String path, String size) async {
    if (!RegExp(r'^/[A-Za-z0-9_.-]+$').hasMatch(path) || !RegExp(r'^(w\d{2,4}|original)$').hasMatch(size)) {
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

/// The country for "where it streams": the second part of a locale like en_IN or hi-IN, else India (where this app's
/// streaming apps are known).
String regionOf(String localeName) {
  final m = RegExp(r'^[a-zA-Z]{2,3}[_-]([A-Z]{2})\b').firstMatch(localeName);
  return m?[1] ?? 'IN';
}
