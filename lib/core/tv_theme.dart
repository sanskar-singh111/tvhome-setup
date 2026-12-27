// The theme a TV has now, read from a launcher's folder: its config.json, every file's MD5, and the titles taken off
// the watchlist on the TV. The editor starts from it ("Start from this TV"), and Put on TV checks it again, so what
// another phone, TV Studio or the TV itself changed meanwhile is never overwritten without saying so.
//
// Reading only ever reads: nothing here changes a file on the TV. The files come many to a transfer, each checked
// against the TV's own MD5, and are kept on this device by their MD5 (TvFileCache), so the next time only what changed
// is read.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'glass.dart';
import 'installer.dart';
import 'theme_pack.dart';
import 'tv_shell.dart';
import 'watchlist.dart';

/// [v] as JSON with every object's keys in order, so two configs that say the same compare the same.
String canonicalJson(Object? v) => jsonEncode(_sorted(v));

Object? _sorted(Object? v) => switch (v) {
  final Map m => {for (final k in m.keys.map((k) => '$k').toList()..sort()) k: _sorted(m[k])},
  final List l => [for (final x in l) _sorted(x)],
  _ => v,
};

/// The TV's theme isn't what it was when it was loaded: nothing was written.
class ThemeChangedOnTv implements Exception {
  const ThemeChangedOnTv();
  @override
  String toString() => 'ThemeChangedOnTv';
}

class TvTheme {
  TvTheme({required this.package, required this.sums, this.configBytes, this.removed = const {}});

  /// The launcher it belongs to.
  final String package;

  /// Every file in the launcher's folder, name to MD5.
  final Map<String, String> sums;

  /// config.json as it is on the TV; null when there is none.
  final Uint8List? configBytes;

  /// The titles taken off the watchlist on the TV since the last theme (watchlist_removed.json).
  final Set<String> removed;

  /// The theme's files, once read ([TvThemeReader.files]).
  Map<String, Uint8List> files = {};

  static const removedFile = 'watchlist_removed.json';

  /// config.json read; empty when there is none or the launcher couldn't read it either.
  late final Map<String, Object?> config = () {
    try {
      final v = jsonDecode(utf8.decode(configBytes!));
      if (v is Map<String, Object?>) return v;
    } catch (_) {}
    return const <String, Object?>{};
  }();

  /// The look's keys, and the watchlist's and mood cards' (the same on every theme in this app).
  Map<String, Object?> get lookConfig => {
    for (final e in config.entries)
      if (!WatchlistKeys.configKeys.contains(e.key)) e.key: e.value,
  };
  Map<String, Object?> get watchConfig => {
    for (final e in config.entries)
      if (WatchlistKeys.configKeys.contains(e.key)) e.key: e.value,
  };

  /// The files that are the theme's (never the launcher's own state), config.json among them.
  Map<String, String> get themeSums => {
    for (final e in sums.entries)
      if (Installer.managed(e.key)) e.key: e.value,
  };

  /// The files only the watchlist and the mood cards name.
  late final Set<String> watchFiles = () {
    final look = jsonEncode(lookConfig);
    return {
      for (final p in WatchlistKeys.pathsIn(watchConfig))
        if (!look.contains(jsonEncode(p))) p,
    };
  }();

  bool get isEmpty => themeSums.isEmpty;

  /// The theme of [shipped] whose look this is, file for file and key for key; null when it's a look of its own.
  ThemePack? shippedLook(List<ThemePack> shipped) {
    if (configBytes == null) return null;
    final files = {
      for (final e in themeSums.entries)
        if (e.key != 'config.json' && !watchFiles.contains(e.key)) e.key: e.value,
    };
    final look = canonicalJson(lookConfig);
    for (final t in shipped) {
      final own = {...t.sums}..remove('config.json');
      if (canonicalJson(t.config) != look) continue;
      if (own.length == files.length && own.entries.every((e) => files[e.key] == e.value)) return t;
    }
    return null;
  }

  /// Whether there is anything of the person's to start from: more than one of [shipped] as it comes.
  bool worthKeeping(List<ThemePack> shipped) => !isEmpty && (shippedLook(shipped) == null || watchConfig.isNotEmpty);

  // ---- in words ----

  /// "Found on this TV: 12 watchlist titles, 34 mood titles, your own clock font".
  String summary(List<ThemePack> shipped) {
    String n(int n, String one, String many) => '$n ${n == 1 ? one : many}';
    final watch = WatchlistData.fromTv(watchConfig, removed: removed);
    final look = shippedLook(shipped);
    final dock = config['dock_apps'];
    final theirs = [for (final t in shipped) canonicalJson(t.config['dock_apps'])];
    final parts = [
      if (watch.titles.isNotEmpty) n(watch.titles.length, 'watchlist title', 'watchlist titles'),
      if (watch.tv?.deck.isNotEmpty ?? false) n(watch.tv!.deck.length, 'mood title', 'mood titles'),
      if (look != null)
        'the ${look.manifest.name} theme'
      else ...[
        if (dock is List && dock.isNotEmpty && !theirs.contains(canonicalJson(dock)))
          n(dock.length, 'dock app', 'dock apps'),
        ?_fontsLine(),
        if (_ownWallpaper(shipped)) 'your own wallpaper',
      ],
    ];
    if (parts.isEmpty) {
      final ours = {for (final t in shipped) ...t.sums.values};
      final own = themeSums.entries.where((e) => e.key != 'config.json' && !ours.contains(e.value)).length;
      parts.add(own > 0 ? n(own, 'picture of its own', 'pictures of its own') : 'a theme with settings of its own');
    }
    return 'Found on this TV: ${parts.join(', ')}';
  }

  /// Fonts that are neither the launcher's nor the free ones this app carries.
  String? _fontsLine() {
    final f = config['fonts'];
    if (f is! Map) return null;
    const names = {'clock': 'clock', 'line': 'date', 'labels': 'app name', 'taglines': 'dock line'};
    final own = [
      for (final e in names.entries)
        if (f[e.key] case {'file': final String file}
            when !RegExp(r'^fonts/(outfit|clock_digits|roboto_flex)\.ttf$').hasMatch(file.trim()))
          e.value,
    ];
    if (own.isEmpty) return null;
    if (own.length == 1) return 'your own ${own.single} font';
    return 'your own ${own.take(own.length - 1).join(', ')} and ${own.last} fonts';
  }

  bool _ownWallpaper(List<ThemePack> shipped) {
    final ours = {for (final t in shipped) ...t.sums.values};
    return ThemePicture.layers(config).isNotEmpty ||
        config['wallpaper'] != false &&
            sums.entries.any(
              (e) =>
                  (e.key == 'wallpaper.jpg' ||
                      e.key == 'wallpaper.png' ||
                      e.key.startsWith('wallpapers/') ||
                      e.key == config['wallpaper']) &&
                  !ours.contains(e.value),
            );
  }

  // ---- changed since ----

  /// What says whether the theme changed: every theme file and the list of titles taken off on the TV. Not
  /// theme_revision, which is new with every write, whatever it wrote.
  static Map<String, String> mark(Map<String, String> sums) => {
    for (final e in sums.entries)
      if (Installer.managed(e.key) || e.key == removedFile) e.key: e.value,
  };

  static bool sameMark(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  bool sameAs(TvTheme other) => sameMark(mark(sums), mark(other.sums));

  /// What differs from [before], in words, for "changed since you opened it".
  List<String> changesSince(TvTheme before) {
    final words = <String>{};
    for (final k in {...before.config.keys, ...config.keys}) {
      if (canonicalJson(before.config[k]) != canonicalJson(config[k])) words.add(_wordForKey(k));
    }
    final a = before.themeSums, b = themeSums;
    for (final f in {...a.keys, ...b.keys}) {
      if (f != 'config.json' && !_glass.containsKey(f) && a[f] != b[f]) words.add(_wordForFile(f));
    }
    // The glass is made from the rest of the look: it changes with it, and says something only on its own.
    if (words.isEmpty) {
      for (final MapEntry(key: f, value: w) in _glass.entries) {
        if (a[f] != b[f]) words.add(w);
      }
    }
    final off = removed.difference(before.removed).length;
    return [
      if (off > 0) '$off ${off == 1 ? 'title' : 'titles'} taken off on the TV',
      for (final w in _order)
        if (words.contains(w)) w,
    ];
  }

  static const _order = [
    'the watchlist',
    'the mood cards',
    'the dock',
    'the wallpaper',
    'the clock',
    'the fonts',
    'the screensaver',
    'the weather',
    'other settings',
  ];

  static const _glass = {GlassLook.stripFile: 'the dock', GlassLook.rimFile: 'the dock', ClockGlass.file: 'the clock'};

  static String _wordForKey(String k) {
    if (k.startsWith('mood_')) return 'the mood cards';
    if (k.startsWith('watchlist') || k.startsWith('keep_watching')) return 'the watchlist';
    if (k == 'weather_city' || k.startsWith('weather_')) return 'the weather';
    if (k == 'fonts') return 'the fonts';
    if (k.startsWith('big_clock') || k == 'clock_only') return 'the clock';
    if (k.startsWith('screensaver') || k.startsWith('idle_') || k.startsWith('wake_')) return 'the screensaver';
    if (k.startsWith('wallpaper') || k == 'scene' || k == 'background_color') return 'the wallpaper';
    if (RegExp(r'^(dock_|icon_dock|glass_|app_colors|app_labels|columns|tagline)').hasMatch(k)) return 'the dock';
    return 'other settings';
  }

  static String _wordForFile(String f) => switch (f.contains('/') ? f.substring(0, f.indexOf('/')) : 'wallpaper') {
    'watchlist' => 'the watchlist',
    'moods' => 'the mood cards',
    'wallpaper' || 'wallpapers' || 'scene' => 'the wallpaper',
    'logos' || 'icons' => 'the dock',
    'fonts' => 'the fonts',
    'screensaver' => 'the screensaver',
    'weather' => 'the weather',
    _ => 'other settings',
  };
}

/// Files read from TVs, kept on this device by their MD5 (tv-files/ in the app's support folder). Never a photo or a
/// font of the person's own ([TvThemeReader.personal]).
class TvFileCache {
  TvFileCache(this.folder);
  TvFileCache.inFolder(Directory support) : folder = Directory('${support.path}/tv-files');
  final Directory folder;

  static final _md5 = RegExp(r'^[0-9a-f]{32}$');

  /// The files [sums] (names to MD5) this device has whole, by name.
  Future<Map<String, Uint8List>> read(Map<String, String> sums) {
    final path = folder.path;
    if (!folder.existsSync()) return Future.value({});
    return Isolate.run(() {
      final out = <String, Uint8List>{};
      for (final e in sums.entries) {
        if (!_md5.hasMatch(e.value)) continue;
        try {
          final b = File('$path/${e.value}').readAsBytesSync();
          if (md5.convert(b).toString() == e.value) out[e.key] = b;
        } catch (_) {} // not kept: it's read from the TV
      }
      return out;
    });
  }

  void write(String sum, Uint8List bytes) {
    if (!_md5.hasMatch(sum)) return;
    try {
      folder.createSync(recursive: true);
      final tmp = File('${folder.path}/$sum.new')..writeAsBytesSync(bytes, flush: false);
      tmp.renameSync('${folder.path}/$sum');
    } catch (_) {} // only a cache: the next time it's read from the TV again
  }

  /// Lets go of every file not in [sums].
  void keepOnly(Set<String> sums) {
    try {
      for (final f in folder.listSync().whereType<File>()) {
        if (!sums.contains(f.uri.pathSegments.last)) f.deleteSync();
      }
    } catch (_) {}
  }
}

/// Reads a launcher's theme from the TV.
abstract final class TvThemeReader {
  static final _safe = RegExp(r'^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)?$');

  /// [package]'s theme without its pictures: its config, its files' MD5s and the titles taken off on the TV. Null
  /// when the shell can't read the folder. Throws [IncompleteListing] when it changed while it was read, or the
  /// connection dropped part way: never a partial answer.
  static Future<TvTheme?> look(TvShell tv, String package) async {
    final dir = Installer.themeDirOf(package);
    final sums = Installer.parseSums(
      await tv.run(Installer.sumsCommand(dir), timeout: const Duration(minutes: 3)),
      dir,
    );
    return sums == null ? null : _withConfig(tv, package, sums);
  }

  static Future<TvTheme> _withConfig(TvShell tv, String package, Map<String, String> sums) async {
    final dir = Installer.themeDirOf(package);
    Uint8List? config;
    if (sums['config.json'] case final sum?) {
      config = await tv.runBytes("cat '$dir/config.json' 2>/dev/null");
      if (md5.convert(config).toString() != sum) throw IncompleteListing('$dir: config.json changed while it was read');
    }
    final removed = sums.containsKey(TvTheme.removedFile)
        ? WatchlistKeys.removedKeys(await tv.run("cat '$dir/${TvTheme.removedFile}' 2>/dev/null"))
        : const <String>{};
    return TvTheme(package: package, sums: sums, configBytes: config, removed: removed);
  }

  /// Files that may be the person's own photo or font: those are never saved on this device (the Privacy page says
  /// so), only read again.
  static bool personal(String name) =>
      name.startsWith('wallpaper') || name.startsWith('screensaver/') || name.startsWith('fonts/');

  /// Files in one transfer.
  static const batch = 16;

  /// Reads [t]'s theme files into [TvTheme.files], from [cache] where this device has them and from the TV otherwise,
  /// each checked against its MD5. [progress] gets how many are here of how many.
  static Future<void> files(
    TvShell tv,
    TvTheme t, {
    TvFileCache? cache,
    void Function(int have, int of)? progress,
  }) async {
    final want = t.themeSums;
    // What [t] has already was checked when it was read.
    final got = {for (final n in want.keys) n: ?t.files[n]};
    if (cache != null && got.length < want.length) {
      got.addAll(await cache.read({...want}..removeWhere((n, _) => got.containsKey(n))));
    }
    if (t.configBytes case final c?) got['config.json'] = c;
    progress?.call(got.length, want.length);
    final dir = Installer.themeDirOf(t.package);
    final rest = [
      for (final n in want.keys)
        if (!got.containsKey(n) && _safe.hasMatch(n) && !n.contains('..')) n,
    ];
    for (var i = 0; i < rest.length; i += batch) {
      final part = rest.sublist(i, min(i + batch, rest.length));
      final out = await tv.runBytes(command(dir, part), timeout: const Duration(minutes: 3));
      final files = parse(out, part);
      for (final n in part) {
        final b = files[n];
        if (b == null || md5.convert(b).toString() != want[n]) {
          throw IncompleteListing('$dir: $n changed while it was read');
        }
        got[n] = b;
        if (!personal(n)) cache?.write(want[n]!, b);
      }
      progress?.call(got.length, want.length);
    }
    t.files = got;
  }

  /// Sends each of [names] in turn: a line with its length, then its bytes.
  static String command(String dir, List<String> names) =>
      "cd '$dir' 2>/dev/null; for f in ${names.map((n) => "'$n'").join(' ')}; do "
      's=\$(wc -c < "\$f" 2>/dev/null); echo "@@\${s:--1}"; [ -n "\$s" ] && cat "\$f"; done; echo @@end';

  /// The files in [out], as [command] sends them; what doesn't parse is left out.
  static Map<String, Uint8List> parse(Uint8List out, List<String> names) {
    final files = <String, Uint8List>{};
    var at = 0;
    for (final n in names) {
      final end = out.indexOf(10, at);
      if (end < 0) break;
      final m = RegExp(r'^@@\s*(-?\d+)\s*$').firstMatch(latin1.decode(out.sublist(at, end)));
      final length = m == null ? null : int.parse(m[1]!);
      if (length == null) break;
      at = end + 1;
      if (length < 0) continue;
      if (at + length > out.length) break;
      files[n] = Uint8List.fromList(Uint8List.sublistView(out, at, at + length));
      at += length;
    }
    return files;
  }
}
