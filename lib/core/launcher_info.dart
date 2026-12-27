// The launcher this app installs. Read from the bundled launcher.json, so moving to the new app ID
// (io.github.sanskar_singh111.tvhome) and signing key is a data change, not a code change.
import 'dart:convert';

class LauncherInfo {
  const LauncherInfo({
    required this.package,
    required this.versionName,
    required this.minSdk,
    this.activity = '.MainActivity',
  });

  final String package;
  final String versionName;
  final int minSdk;
  final String activity;

  /// The Java package the launcher's classes live in. It stays com.gathin.tvhome when the app ID changes, so components
  /// are always written with the full class name: "pkg/.MainActivity" would be expanded with the app ID and not exist.
  String get classPackage => activity.startsWith('.') ? package : activity.substring(0, activity.lastIndexOf('.'));

  String get component => componentOf('MainActivity');
  String componentOf(String className) => '$package/$classPackage.$className';

  /// Where the launcher reads its theme files on the TV, and the provider that writes them as the launcher.
  String get themeDir => '/sdcard/Android/data/$package/files';
  String get themeUri => 'content://$package.theme';

  factory LauncherInfo.fromJson(String text) {
    final m = jsonDecode(text) as Map<String, dynamic>;
    return LauncherInfo(
      package: m['package'] as String,
      versionName: m['versionName'] as String,
      minSdk: m['minSdk'] as int,
      activity: (m['activity'] as String?) ?? '.MainActivity',
    );
  }

  /// The launcher this app installs: the fork built with its own app ID and signed with the release key.
  static const current = LauncherInfo(
    package: 'io.github.sanskar_singh111.tvhome',
    versionName: '2.6',
    minSdk: 26,
    activity: 'com.gathin.tvhome.MainActivity',
  );

  /// Launchers from the same family under other IDs (CleanYourTV and earlier builds of the fork). Found on a TV, they
  /// are kept as they are: never switched off or removed.
  static const others = {'com.gathin.tvhome'};
}

/// [a] against [b] as version numbers ("2.10" is newer than "2.9"): negative, zero or positive. Null when either isn't
/// a plain version number, which is never taken as newer or older.
int? compareVersions(String? a, String? b) {
  List<int>? parts(String? v) =>
      v != null && RegExp(r'^\d{1,6}(\.\d{1,6}){0,4}$').hasMatch(v) ? v.split('.').map(int.parse).toList() : null;
  final x = parts(a), y = parts(b);
  if (x == null || y == null) return null;
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}
