// Whether the TV already has a theme of its own, and what the person chose to do about it.
//
// A theme apply replaces the launcher's pictures (logos, watchlist, wallpapers...). When the TV holds pictures that
// aren't from one of our shipped themes, the app asks once, before the first apply: keep the current theme, or replace
// it (after a copy is saved). The answer is remembered per TV.
import 'dart:convert';
import 'dart:io';

import 'installer.dart';
import 'theme_pack.dart';

class ExistingPictures {
  const ExistingPictures({required this.count, required this.kinds, this.readable = true, this.fromLauncher});
  const ExistingPictures.unreadable({this.fromLauncher}) : count = 0, kinds = const [], readable = false;

  /// Set when the pictures belong to another launcher of the family (the one that was Home), not to the launcher this
  /// app installs. "Keep" then copies that theme into the new launcher; the other launcher keeps its own either way.
  final String? fromLauncher;

  final int count;

  /// What they are, in words, most numerous first: "logos", "watchlist", "wallpapers".
  final List<String> kinds;

  /// False when the TV doesn't let the shell read the launcher's folder: there may be pictures, and no copy can be made.
  final bool readable;

  /// Another launcher's theme that can't be read can't be copied either, so there is nothing to ask.
  bool get worthAsking => fromLauncher != null ? readable && count > 0 : !readable || count > 0;

  static const _words = {
    'logos': 'logos',
    'watchlist': 'watchlist',
    'wallpaper': 'wallpapers',
    'wallpapers': 'wallpapers',
    'moods': 'mood cards',
    'scene': 'scene pictures',
    'icons': 'icons',
    'fonts': 'fonts',
    'screensaver': 'screensaver',
    'weather': 'weather pictures',
  };

  /// The pictures in the launcher's folder ([remote], name to MD5) that a theme apply would replace and that aren't
  /// the same file from one of [shipped].
  static ExistingPictures from(Map<String, String>? remote, List<ThemePack> shipped, {String? fromLauncher}) {
    if (remote == null) return ExistingPictures.unreadable(fromLauncher: fromLauncher);
    final ours = {for (final t in shipped) ...t.sums.entries.map((e) => '${e.key}:${e.value}')};
    final byKind = <String, int>{};
    for (final e in remote.entries) {
      final name = e.key;
      if (name == 'config.json' || !Installer.managed(name) || ours.contains('$name:${e.value}')) continue;
      final folder = name.contains('/') ? name.substring(0, name.indexOf('/')) : 'wallpaper';
      final word = _words[folder] ?? '$folder pictures';
      byKind[word] = (byKind[word] ?? 0) + 1;
    }
    final kinds = byKind.keys.toList()..sort((a, b) => byKind[b]!.compareTo(byKind[a]!));
    return ExistingPictures(count: byKind.values.fold(0, (a, b) => a + b), kinds: kinds, fromLauncher: fromLauncher);
  }

  /// "logos, watchlist and wallpapers"
  String get kindsText => switch (kinds.length) {
    0 => 'pictures',
    1 => kinds.first,
    _ => '${kinds.take(kinds.length - 1).join(', ')} and ${kinds.last}',
  };
}

enum ThemeChoice { keep, replace }

/// The answers, one per TV, in theme-choices.json in the app's support folder.
class ThemeChoices {
  ThemeChoices(this.folder);
  final Directory folder;

  File get _file => File('${folder.path}/theme-choices.json');

  Map<String, String> _read() {
    try {
      return Map<String, String>.from(jsonDecode(_file.readAsStringSync()) as Map);
    } catch (_) {
      return {};
    }
  }

  ThemeChoice? of(String tvId) => switch (_read()[tvId]) {
    'keep' => ThemeChoice.keep,
    'replace' => ThemeChoice.replace,
    _ => null,
  };

  void remember(String tvId, ThemeChoice choice) {
    final all = _read()..[tvId] = choice.name;
    folder.createSync(recursive: true);
    _file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(all));
  }
}
