// Each app's Home tile picture, for the mini TV: its banner, or its icon when it has none, as the launcher draws it.
// Launcher 2.8 and later hand these out read-only through their theme provider (app_art/<package>.png, only for apps
// Home shows, drawn once per app version and cached on the TV). Each is read from a TV once and kept on this computer
// per TV: the next time, it's shown from here and the TV isn't asked again (only apps without one are).
//
// Anything that isn't a sound PNG of a sensible size is left out, and the mini TV draws that app's letter tile. An
// older launcher is never asked: its provider would make an empty app_art folder among the theme files.
import 'dart:io';
import 'dart:typed_data';

import 'launcher_info.dart';
import 'tv_shell.dart';

class AppArt {
  AppArt(this.folder);

  /// This TV's pictures, one `<package>.png` each.
  final Directory folder;

  /// Where a TV's pictures live on this computer: `<support folder>/app-art/<tv id>`.
  static Directory folderFor(Directory support, String tvId) => Directory('${support.path}/app-art/$tvId');

  /// The first launcher version with app pictures.
  static const since = [2, 8];

  /// A picture larger than this, or with a side over [maxSide], isn't one the launcher made.
  static const maxBytes = 1 << 20, maxSide = 1024;

  static final _package = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$');

  /// A Java package name, as the launcher's own check has it; nothing else is ever put in a command or a file name.
  static bool validPackage(String p) => p.length <= 150 && _package.hasMatch(p);

  /// Whether launcher [version] ("2.8", "2.10", "3.0") hands out pictures.
  static bool serves(String? version) {
    final parts = version?.split('.').map(int.tryParse).toList();
    if (parts == null || parts.isEmpty || parts.contains(null)) return false;
    for (var i = 0; i < since.length; i++) {
      final v = i < parts.length ? parts[i]! : 0;
      if (v != since[i]) return v > since[i];
    }
    return true;
  }

  /// The width and height of a PNG within the limits, or null when [b] isn't one.
  static ({int width, int height})? pngSize(Uint8List b) {
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (b.length < 33 || b.length > maxBytes) return null;
    for (var i = 0; i < 8; i++) {
      if (b[i] != signature[i]) return null;
    }
    if (String.fromCharCodes(b.sublist(12, 16)) != 'IHDR') return null;
    final d = ByteData.sublistView(b);
    final w = d.getUint32(16), h = d.getUint32(20);
    if (w == 0 || h == 0 || w > maxSide || h > maxSide) return null;
    return (width: w, height: h);
  }

  /// The launcher's rule for a banner (AppAdapter.isBannerShaped): at least 1.4 times as wide as it is high.
  static bool isBanner(int width, int height) => width >= height * 1.4;

  File _file(String package) => File('${folder.path}/$package.png');

  /// What this computer already has for [packages].
  Future<Map<String, Uint8List>> cached(Iterable<String> packages) async {
    final out = <String, Uint8List>{};
    for (final p in packages) {
      if (!validPackage(p)) continue;
      try {
        final b = await _file(p).readAsBytes();
        if (pngSize(b) != null) out[p] = b;
      } on FileSystemException {
        // not here yet
      }
    }
    return out;
  }

  /// The command that reads [package]'s picture through [launcher]'s provider.
  static String command(LauncherInfo launcher, String package) =>
      'content read --uri ${launcher.themeUri}/app_art/$package.png 2>/dev/null';

  /// How many reads run at once. Each `content read` starts a small Java process on the TV (about 0.9 s on tv-preview,
  /// most of it start-up), so a few at a time cut the wait; the launcher still draws one picture at a time.
  static const parallel = 3;

  /// Reads [packages]' pictures from the TV and keeps each sound one on this computer. Returns those (in the order
  /// asked), and the packages the TV gave nothing usable for.
  Future<({Map<String, Uint8List> got, List<String> missing})> fetch(
    TvShell tv,
    LauncherInfo launcher,
    Iterable<String> packages,
  ) async {
    final asked = packages.toList();
    final results = List<Uint8List?>.filled(asked.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < asked.length) {
        final i = next++;
        final p = asked[i];
        if (!validPackage(p)) continue;
        try {
          final b = await tv.runBytes(command(launcher, p), timeout: const Duration(seconds: 20));
          if (pngSize(b) == null) continue;
          results[i] = b;
          await _keep(p, b);
        } catch (_) {
          // left out: the letter tile
        }
      }
    }

    await Future.wait([for (var w = 0; w < parallel; w++) worker()]);
    return (
      got: {
        for (var i = 0; i < asked.length; i++)
          if (results[i] != null) asked[i]: results[i]!,
      },
      missing: [
        for (var i = 0; i < asked.length; i++)
          if (results[i] == null) asked[i],
      ],
    );
  }

  /// Written whole to a temporary name and flushed, then renamed: a picture here is never half written.
  Future<void> _keep(String package, Uint8List b) async {
    try {
      await folder.create(recursive: true);
      final f = _file(package);
      final t = File('${f.path}.new');
      await t.writeAsBytes(b, flush: true);
      await t.rename(f.path);
    } on FileSystemException {
      // Only the next time misses it; this time it's shown from memory.
    }
  }
}
