// "Check for updates": asks GitHub which release of TV Setup is the latest, only when the button is pressed, and never
// on its own. Nothing about the person, the TV or this copy of the app goes along: one plain GET, with a client name
// that says only which app it is. The new version isn't downloaded or installed here; its page opens in the browser.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'launcher_info.dart' show compareVersions;

/// One GET: the status and the body as text. Throws when there is no answer.
typedef UpdateGet = Future<({int status, String body})> Function(Uri url);

/// What was found: [version] with its [page] when it's newer than this app; null [version] when this is the latest.
typedef UpdateFound = ({String? version, Uri? page});

/// Why it couldn't be found out, in words.
class UpdateProblem implements Exception {
  const UpdateProblem(this.message);
  final String message;
  @override
  String toString() => 'UpdateProblem: $message';
}

abstract final class UpdateCheck {
  static const repo = 'sanskar-singh111/tvhome-setup';

  /// GitHub's answer leaves out drafts and pre-releases (the launcher's releases are pre-releases).
  static final latest = Uri.https('api.github.com', '/repos/$repo/releases/latest');
  static Uri pageOf(String tag) => Uri.https('github.com', '/$repo/releases/tag/$tag');

  static final _tag = RegExp(r'^v(\d{1,6}(?:\.\d{1,6}){1,3})$');

  /// Whether [url] is a release page of this app, the only GitHub pages it opens (platform/open_link.dart).
  static bool isReleasePage(Uri url) =>
      url.scheme == 'https' &&
      url.host == 'github.com' &&
      url.port == 443 &&
      !url.hasQuery &&
      !url.hasFragment &&
      url.userInfo.isEmpty &&
      RegExp('^/$repo/releases/tag/v[0-9.]{1,32}\$').hasMatch(url.path);

  static Future<UpdateFound> run(String appVersion, {UpdateGet get = httpGet}) async {
    final ({int status, String body}) r;
    try {
      r = await get(latest).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const UpdateProblem('GitHub couldn\'t be reached. Check the internet connection and try again.');
    }
    if (r.status == 403 || r.status == 429) {
      throw const UpdateProblem('GitHub is answering too many requests from this network. Try again in an hour.');
    }
    String? version;
    if (r.status == 200) {
      try {
        version = _tag.firstMatch((jsonDecode(r.body) as Map)['tag_name'] as String)?[1];
      } catch (_) {}
    }
    final newer = compareVersions(version, appVersion);
    if (version == null || newer == null) {
      throw const UpdateProblem('GitHub\'s answer couldn\'t be read. Try again later.');
    }
    // The page's address is made here, never taken from the answer.
    return newer > 0 ? (version: version, page: pageOf('v$version')) : (version: null, page: null);
  }

  static Future<({int status, String body})> httpGet(Uri url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..userAgent = 'TV-Setup';
    try {
      final q = await client.getUrl(url);
      q
        ..followRedirects = false
        ..headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final a = await q.close();
      final bytes = <int>[];
      await for (final part in a) {
        bytes.addAll(part);
        if (bytes.length > 1024 * 1024) throw const HttpException('answer too long');
      }
      return (status: a.statusCode, body: utf8.decode(bytes, allowMalformed: true));
    } finally {
      client.close(force: true);
    }
  }
}
