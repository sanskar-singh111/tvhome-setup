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

  String get component => '$package/$activity';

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

  /// The fork's current build, until the launcher moves to its own app ID.
  static const current = LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26);
}
