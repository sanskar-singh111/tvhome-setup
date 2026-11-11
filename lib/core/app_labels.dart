// Each app's label as the TV's Home shows it, for the mini TV's tile names and their order. Launcher 2.9 and later
// list them through their theme provider (`content query` on app_labels: one row per app Home shows, the app's own
// label in the TV's language, already cleaned as a tile name). An older launcher can't, so the TV's package info
// stands in: it has a label only for an app that gives it as plain text, not as a string resource (most big apps use
// a resource), and the mini TV keeps its own name for the rest.
//
// Labels are only ever shown as text. Anything that doesn't look like one (control characters, empty, too long) is
// left out, and the app keeps the mini TV's own name.
import 'dart:convert';

import 'app_art.dart';
import 'launcher_info.dart';

abstract final class AppLabels {
  /// The first launcher version that lists labels.
  static const since = [2, 9];

  /// Whether launcher [version] lists labels.
  static bool serves(String? version) => AppArt.atLeast(version, since);

  /// The launcher's own limit for a tile name (Cards.cleanLabel), in characters.
  static const maxLength = 40;

  static String query(LauncherInfo launcher) => 'content query --uri ${launcher.themeUri}/app_labels 2>/dev/null';

  /// The TV's launcher entries, with their labels where they're plain text.
  static const packageInfoCommand =
      'cmd package query-activities -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER';

  static final _row = RegExp(r'^Row: \d+ package=([^,\s]+), label=(.*)$');

  /// `content query` output: `Row: 0 package=com.netflix.ninja, label=Netflix`, one line each. The label comes last,
  /// so a comma in it is kept.
  static Map<String, String> parseQuery(String out) {
    final labels = <String, String>{};
    for (final line in const LineSplitter().convert(out)) {
      final m = _row.firstMatch(line.trimRight());
      if (m == null || !AppArt.validPackage(m[1]!)) continue;
      final l = clean(m[2]!);
      if (l != null) labels[m[1]!] = l;
    }
    return labels;
  }

  static final _packageName = RegExp(r'^\s*packageName=(\S+)\s*$');
  static final _label = RegExp(r'^\s*labelRes=(0x[0-9a-fA-F]+) nonLocalizedLabel=(.*?) icon=');

  /// `cmd package query-activities` output. Each entry has the activity's label, then its application's; Android
  /// takes the activity's when it has one. A plain-text label is used; a resource one (labelRes not 0x0) can't be
  /// read here, so that app is left out.
  static Map<String, String> parsePackageInfo(String out) {
    final labels = <String, String>{};
    final decided = <String>{};
    String? pkg;
    for (final line in const LineSplitter().convert(out)) {
      final p = _packageName.firstMatch(line);
      if (p != null) {
        pkg = p[1];
        continue;
      }
      final m = _label.firstMatch(line);
      if (m == null || pkg == null || decided.contains(pkg)) continue;
      final res = int.parse(m[1]!.substring(2), radix: 16), text = m[2]!;
      if (res != 0) {
        decided.add(pkg); // a resource: not readable here
      } else if (text != 'null') {
        decided.add(pkg);
        final l = clean(text);
        if (l != null && AppArt.validPackage(pkg)) labels[pkg] = l;
      }
      // labelRes 0x0 with no text: the application's line comes next.
    }
    return labels;
  }

  /// A label fit to show: no control or bidi characters, spaces folded, at most [maxLength] characters. Null if
  /// nothing is left.
  static String? clean(String s) {
    final out = StringBuffer();
    var space = true, n = 0;
    for (final r in s.runes) {
      final blank =
          r < 0x20 ||
          (r >= 0x7F && r < 0xA0) ||
          r == 0x20 ||
          r == 0xA0 ||
          (r >= 0x2000 && r <= 0x200F) ||
          (r >= 0x2028 && r <= 0x202F) ||
          (r >= 0x2066 && r <= 0x2069) ||
          r == 0xFEFF;
      if (blank) {
        if (!space) out.write(' ');
        space = true;
        continue;
      }
      if (n == maxLength) break;
      out.writeCharCode(r);
      n++;
      space = false;
    }
    final l = out.toString().trim();
    return l.isEmpty ? null : l;
  }
}
