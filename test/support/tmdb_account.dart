// A fake TMDB for "Import my TMDB watchlist": its v4 sign-in (request token, approval, access token, sign-out) and a
// person's watchlist, paged as TMDB pages it. Every token and id here is made up and belongs to no one.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tvsetup/core/tmdb.dart';

typedef Answer = ({int status, Uint8List body});
Answer _json(int status, Object body) => (status: status, body: Uint8List.fromList(utf8.encode(jsonEncode(body))));

/// Made up, in the shapes TMDB uses.
const fakeUserToken = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0LXVzZXIifQ.dXNlci10b2tlbi1ub3QtcmVhbC1hdC1hbGw';
const fakeAccountId = '0123abcd0123abcd0123abcd';

class FakeAccount {
  FakeAccount({required this.appToken, this.movies = const [], this.shows = const []});

  /// The app's Read Access Token that sign-in requests must carry.
  final String appToken;
  List<TmdbTitle> movies, shows;

  /// Request tokens handed out, and those the person approved.
  final issued = <String>[], approved = <String>{}, expired = <String>{};

  /// False once signed out (DELETE /4/auth/access_token) or revoked on TMDB.
  bool tokenValid = true;

  /// Every request: method, path, Authorization header, body. For checking what went where.
  final sent = <({String method, Uri url, String? auth, Map<String, Object?>? body})>[];

  /// No answer at all from these hosts (an ISP's DNS block).
  final blockedHosts = <String>{};

  static const perPage = 20;

  Future<Answer> get(Uri url, Map<String, String> headers, [Answer? Function(Uri, Map<String, String>)? other]) async {
    sent.add((method: 'GET', url: url, auth: headers['Authorization'], body: null));
    if (blockedHosts.contains(url.host)) throw const SocketException('blocked');
    if (url.host == TmdbClient.siteHost) return (status: 200, body: Uint8List.fromList(utf8.encode('User-agent: *')));
    final m = RegExp(r'^/4/account/([^/]+)/(movie|tv)/watchlist$').firstMatch(url.path);
    if (m != null) {
      if (headers['Authorization'] != 'Bearer $fakeUserToken' || !tokenValid || m[1] != fakeAccountId) {
        return _json(401, {'success': false, 'status_code': 3, 'status_message': 'Authentication failed'});
      }
      final all = m[2] == 'movie' ? movies : shows;
      final page = int.parse(url.queryParameters['page'] ?? '1');
      final pages = all.isEmpty ? 1 : (all.length + perPage - 1) ~/ perPage;
      final slice = all.skip((page - 1) * perPage).take(perPage);
      return _json(200, {
        'page': page,
        'total_pages': pages,
        'total_results': all.length,
        'results': [
          for (final t in slice)
            {
              'id': t.id,
              if (t.kind == 'movie') 'title': t.title else 'name': t.title,
              if (t.kind == 'movie') 'release_date': '${t.year}-01-01' else 'first_air_date': '${t.year}-01-01',
              'poster_path': '/placeholder${t.id}.jpg',
              'backdrop_path': '/placeholder${t.id}b.jpg',
              'genre_ids': t.genres,
              'media_type': t.kind,
            },
        ],
      });
    }
    final a = other?.call(url, headers);
    if (a == null) throw const SocketException('no route');
    return a;
  }

  Future<Answer> send(String method, Uri url, Map<String, String> headers, Map<String, Object?> body) async {
    sent.add((method: method, url: url, auth: headers['Authorization'], body: body));
    if (blockedHosts.contains(url.host)) throw const SocketException('blocked');
    final auth = headers['Authorization'];
    if (method == 'POST' && url.path == '/4/auth/request_token') {
      if (auth != 'Bearer $appToken') return _json(401, {'success': false, 'status_code': 7});
      final t = 'request-token-${issued.length + 1}';
      issued.add(t);
      return _json(200, {'success': true, 'status_code': 1, 'request_token': t});
    }
    if (method == 'POST' && url.path == '/4/auth/access_token') {
      if (auth != 'Bearer $appToken') return _json(401, {'success': false, 'status_code': 7});
      final t = body['request_token'];
      if (expired.contains(t) || !issued.contains(t)) return _json(401, {'success': false, 'status_code': 33});
      if (!approved.contains(t)) return _json(401, {'success': false, 'status_code': 36});
      tokenValid = true;
      return _json(200, {
        'success': true,
        'status_code': 1,
        'access_token': fakeUserToken,
        'account_id': fakeAccountId,
      });
    }
    if (method == 'DELETE' && url.path == '/4/auth/access_token') {
      if (body['access_token'] == fakeUserToken) tokenValid = false;
      return _json(200, {'success': true, 'status_code': 13});
    }
    return _json(404, {'status_code': 34});
  }
}

/// [n] made-up titles of [kind], ids from [from].
List<TmdbTitle> madeUpTitles(String kind, int n, {int from = 800000}) => [
  for (var i = 0; i < n; i++)
    TmdbTitle(
      kind: kind,
      id: from + i,
      title: '${kind == 'tv' ? 'Show' : 'Film'} ${i + 1}',
      year: '2020',
      genres: [18],
    ),
];
