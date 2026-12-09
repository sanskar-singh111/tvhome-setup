// Opens a web page in the person's own browser: only TMDB's sign-in page, where they approve this app. The browser,
// not this app, shows the page, so their TMDB password never passes through the app.
import 'dart:io';

import 'package:flutter/services.dart';

const _files = MethodChannel('tvsetup/files');
const _android = MethodChannel('tvsetup/android');

/// True when the browser was asked to open [url]. Only https pages on themoviedb.org are opened.
Future<bool> openLink(Uri url) async {
  if (url.scheme != 'https' || url.host != 'www.themoviedb.org') return false;
  final s = url.toString();
  try {
    if (Platform.isAndroid) return await _android.invokeMethod<bool>('openLink', {'url': s}) ?? false;
    if (Platform.isMacOS) return await _files.invokeMethod<bool>('openLink', s) ?? false;
    if (Platform.isWindows) {
      // The URL is one argument to rundll32, never through a shell.
      final r = await Process.run('rundll32', ['url.dll,FileProtocolHandler', s]);
      return r.exitCode == 0;
    }
    if (Platform.isLinux) return (await Process.run('xdg-open', [s])).exitCode == 0;
  } catch (_) {}
  return false;
}
