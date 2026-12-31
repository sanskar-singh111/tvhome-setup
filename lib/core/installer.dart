// Every change the app makes to a TV, and how each one is undone.
//
// The order and the shell commands come from CleanYourTV's build-and-install.sh, theme_sync.py and recovery.py, which
// were worked out on real TVs; the comments there explain the odd ones. What's different here:
//  - one connection for everything (TvShell), no relay;
//  - the playback guard runs right before every step that changes something;
//  - Home is confirmed as ours before the stock launcher is switched off, and checked again by pressing Home.
import 'host_services.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'device_profile.dart';
import 'font_file.dart';
import 'launcher_info.dart';
import 'night_light.dart';
import 'playback_guard.dart';
import 'safe_write.dart';
import 'setup_log.dart';
import 'theme_choice.dart';
import 'theme_pack.dart';
import 'tv_shell.dart';
import 'tv_theme.dart';
import 'watchlist.dart';

/// A step that stopped. [message] is shown to the person: plain words, never file names, packages or commands.
/// [detail] carries those, and goes only into the log they can export.
class StepFailed implements Exception {
  StepFailed(this.message, {this.detail});
  final String message;
  final String? detail;
  @override
  String toString() => detail == null ? message : '$message [$detail]';
}

/// Anything from the TV that ends up inside a command must look like a package name or a component, nothing more.
final packageRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$');
final componentRe = RegExp(r'^[A-Za-z_][\w.]*/[\w.$]+$');

const homeQuery = 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME';

/// Runs [script] on the TV so that a connection cut off part way (this device asleep, the app killed) can't stop it
/// half done: hang-up and broken-pipe signals are ignored, and the script itself must send its output only at the end.
/// For the changes that would leave the TV half changed if they stopped in the middle.
String uncut(String script) => "trap '' HUP PIPE; $script";

/// How the TV was before the first change. The first record wins: a retry after a half-finished run must never save
/// the half-changed state as the original.
/// The settings Undo everything puts back, as read from the TV now (Installer.settingsNow).
typedef SettingsNow = ({String a11yServices, String a11yEnabled, String timeFormat});

class Backup {
  Backup({
    required this.tvId,
    required this.takenAt,
    required this.homeComponent,
    required this.stockLauncher,
    required this.stockEnabled,
    required this.a11yServices,
    required this.a11yEnabled,
    required this.scales,
    required this.launcherVersionBefore,
    this.themeFiles,
    this.themeReadable = true,
    this.themeMissing = false,
    this.timeFormat,
    this.nightColours,
    this.nightGrants,
  });

  final String tvId;
  final DateTime takenAt;
  final String homeComponent;
  final String? stockLauncher;
  final bool stockEnabled;
  final String a11yServices;
  final String a11yEnabled;
  final Map<String, String> scales;
  final String? launcherVersionBefore;

  /// The launcher's theme files as they were (name to MD5), when the launcher was already on the TV. The files
  /// themselves are kept next to this record on the computer and in [themeRemoteDir] on the TV.
  final Map<String, String>? themeFiles;

  /// False when the TV didn't let the shell read the launcher's folder (some firmware locks Android/data).
  final bool themeReadable;

  /// The launcher had never made its theme folder (installed but not opened yet), so there was no theme to save.
  final bool themeMissing;

  /// The TV's 12 or 24-hour setting as it was (system time_12_24): '12', '24', or 'null' when it wasn't set. Null when
  /// the record is older than the Clock page and the app hasn't changed it since (see Installer.rememberTimeFormat).
  final String? timeFormat;

  /// How each picture mode was before Night light touched it, as one line (NightNotes): a copy of the TV's own notes,
  /// kept up to date whenever this app connects. Null until Night light was ever turned on.
  final String? nightColours;

  /// The permissions this app gave the launcher for Night light, which Undo everything takes back. Null as above.
  final List<String>? nightGrants;

  /// The record with [timeFormat] as the time setting it had, for a record that didn't say, or with Night light's part.
  Backup amended({String? timeFormat, String? nightColours, List<String>? nightGrants}) => Backup(
    tvId: tvId,
    takenAt: takenAt,
    homeComponent: homeComponent,
    stockLauncher: stockLauncher,
    stockEnabled: stockEnabled,
    a11yServices: a11yServices,
    a11yEnabled: a11yEnabled,
    scales: scales,
    launcherVersionBefore: launcherVersionBefore,
    themeFiles: themeFiles,
    themeReadable: themeReadable,
    themeMissing: themeMissing,
    timeFormat: timeFormat ?? this.timeFormat,
    nightColours: nightColours ?? this.nightColours,
    nightGrants: nightGrants ?? this.nightGrants,
  );

  /// 'settings get system time_12_24' as a record value: '12', '24', else 'null' (not set).
  static String timeFormatValue(String out) {
    final v = out.trim();
    return v == '12' || v == '24' ? v : 'null';
  }

  static const remotePath = '/data/local/tmp/tvsetup-backup.json';
  static const themeRemoteDir = '/data/local/tmp/tvsetup-theme-backup';
  static const scaleKeys = ['window_animation_scale', 'transition_animation_scale', 'animator_duration_scale'];

  Map<String, dynamic> toJson() => {
    'format': 1,
    'tv': tvId,
    'taken_at': takenAt.toUtc().toIso8601String(),
    'home': homeComponent,
    'stock_launcher': stockLauncher,
    'stock_enabled': stockEnabled,
    'enabled_accessibility_services': a11yServices,
    'accessibility_enabled': a11yEnabled,
    'scales': scales,
    'launcher_version_before': launcherVersionBefore,
    'theme_files': themeFiles,
    'theme_readable': themeReadable,
    'theme_missing': themeMissing,
    'time_12_24': ?timeFormat,
    'night_colours': ?nightColours,
    'night_grants': ?nightGrants,
  };

  factory Backup.fromJson(Map<String, dynamic> m) => Backup(
    tvId: m['tv'] as String,
    takenAt: DateTime.parse(m['taken_at'] as String),
    homeComponent: m['home'] as String,
    stockLauncher: m['stock_launcher'] as String?,
    stockEnabled: m['stock_enabled'] as bool,
    a11yServices: m['enabled_accessibility_services'] as String,
    a11yEnabled: m['accessibility_enabled'] as String,
    scales: Map<String, String>.from(m['scales'] as Map),
    launcherVersionBefore: m['launcher_version_before'] as String?,
    themeFiles: m['theme_files'] == null ? null : Map<String, String>.from(m['theme_files'] as Map),
    themeReadable: (m['theme_readable'] as bool?) ?? true,
    themeMissing: (m['theme_missing'] as bool?) ?? false,
    timeFormat: m['time_12_24'] as String?,
    nightColours: m['night_colours'] as String?,
    nightGrants: (m['night_grants'] as List?)?.cast<String>(),
  );
}

/// One line in "Review changes" and in "Installing".
class PlannedChange {
  const PlannedChange(this.id, this.title, this.detail);
  final String id, title, detail;
}

/// Undo everything stopped before changing anything but Night light: a picture mode the TV isn't showing now still has
/// its warm colours, and only the launcher can put those back, when that mode shows.
class ColoursElsewhere implements Exception {
  const ColoursElsewhere();
}

class Installer {
  Installer({
    required this.tv,
    required this.profile,
    required this.launcher,
    required this.apk,
    required this.theme,
    required this.backupFolder,
    required this.log,
    this.tvKey,
  });

  /// The TV's identity (core/saved_tvs.dart), which its backup on this device is filed under; null when it couldn't be
  /// told, and the backup is then filed under [tvId], as every backup was up to 1.0.4.
  final String? tvKey;

  final TvShell tv;
  final DeviceProfile profile;
  final LauncherInfo launcher;
  final Uint8List apk;
  final ThemePack? theme;
  final Directory backupFolder;
  final SetupLog log;

  DeviceInfo get info => profile.info;

  /// Names this kind of TV: two of the same model with the same firmware share it, and an update of the firmware
  /// changes it. MD5 rather than hashCode, which Dart doesn't promise to keep the same from one run to the next.
  String get tvId => tvIdOf(info);
  static String tvIdOf(DeviceInfo info) =>
      md5.convert(utf8.encode('${info.manufacturer}-${info.model}-${info.fingerprint}')).toString().substring(0, 12);
  File get _localBackup => File('${backupFolder.path}/${tvKey ?? tvId}.json');

  /// Where 1.0.4 and earlier kept this TV's backup, and that of every TV like it.
  File get _formerBackup => File('${backupFolder.path}/$tvId.json');

  /// The record of this TV that isn't filed under its identity yet: the TV's own copy, which can only be this TV's;
  /// else the one 1.0.4 filed under its model, which is taken only when the launcher is on the TV already. A TV without
  /// the launcher was never set up, so that record is another TV's of the same model.
  Future<String?> _unfiledRecord() async {
    final onTv = (await tv.run('cat ${Backup.remotePath} 2>/dev/null')).trim();
    if (onTv.startsWith('{')) {
      log.add('backup: the TV already had a record from an earlier run; using that one');
      return onTv;
    }
    if (tvKey == null || info.installedLauncherVersion == null || !_formerBackup.existsSync()) return null;
    log.add('backup: using the record an earlier version of this app kept for this model');
    return _formerBackup.readAsStringSync();
  }

  /// This device's copy of the saved theme file [name], whole (its MD5 is [sum]), or null. Also from where 1.0.4 kept
  /// it, and from the folders it set aside although the record was still in use.
  Uint8List? _savedThemeFile(String name, String sum) {
    final former = '$tvId-theme';
    final folders = [
      _localTheme,
      Directory('${backupFolder.path}/$former'),
      if (backupFolder.existsSync())
        for (final d in backupFolder.listSync().whereType<Directory>())
          if (d.path.split(Platform.pathSeparator).last.startsWith('$former.undone-')) d,
    ];
    for (final d in folders) {
      final f = File('${d.path}/$name');
      if (!f.existsSync()) continue;
      final b = f.readAsBytesSync();
      if (md5.convert(b).toString() == sum) return b;
    }
    return null;
  }

  /// Written whole to a temporary name and flushed, then renamed: a record on this computer is never half written.
  static void _writeLocal(File f, List<int> bytes) {
    final t = File('${f.path}.new')..writeAsBytesSync(bytes, flush: true);
    t.renameSync(f.path);
  }

  /// The TV has this launcher version or a newer one (another device may have a newer app): it's never replaced by an
  /// older one, which Android refuses anyway.
  bool get _upToDate =>
      info.installedLauncherVersion == launcher.versionName ||
      (compareVersions(info.installedLauncherVersion, launcher.versionName) ?? -1) >= 0;

  /// Exactly what Make these changes will do, in order.
  /// [keeping] says the TV keeps its own theme (its pictures), so no theme is applied.
  List<PlannedChange> plan({Map<String, String>? remoteSums, ExistingPictures? keeping}) {
    final stock = profile.stockLauncher;
    final themeDelta = theme == null ? null : themePlan(theme!, remoteSums);
    return [
      PlannedChange(
        'backup',
        'Save how the TV is set up now',
        'Kept on $thisDevice and on the TV, so Undo everything can put it back.',
      ),
      PlannedChange(
        'install',
        info.installedLauncherVersion == null
            ? 'Install the launcher'
            : _upToDate
            ? 'Check the launcher'
            : 'Update the launcher',
        info.installedLauncherVersion == null
            ? 'Version ${launcher.versionName}.'
            : _upToDate
            ? 'Version ${info.installedLauncherVersion} is already on the TV.'
            : 'From ${info.installedLauncherVersion} to ${launcher.versionName}.',
      ),
      const PlannedChange(
        'grants',
        'Let the launcher read channels and the Wi-Fi name',
        'Two permissions: the TV\'s channel list for the Inputs menu, and location, which Android asks of any app that shows the Wi-Fi network\'s name. The launcher never looks up where the TV is.',
      ),
      if (!profile.launcherOnly && !profile.alreadyHome)
        PlannedChange(
          'home',
          'Make it the Home screen',
          profile.previousLauncher != null
              ? 'Your current launcher stays on the TV as it is. Undo everything makes it Home again.'
              : '${_cap(DeviceProfile.homeName(stock))} is switched off, not removed. Undo everything turns it back on.',
        ),
      if (profile.wantsHomeKeyService && !profile.launcherOnly)
        const PlannedChange(
          'homekey',
          'Turn on the Home key helper',
          'An accessibility helper so this remote\'s Home key opens the launcher.',
        ),
      if (theme != null)
        PlannedChange(
          'theme',
          'Apply the ${theme!.manifest.name} theme',
          themeDelta!.send.isEmpty && themeDelta.delete.isEmpty
              ? 'Already on the TV.'
              : '${themeDelta.send.length} ${themeDelta.send.length == 1 ? 'file' : 'files'}, ${_kb(themeDelta.sendBytes)}.',
        ),
      if (theme == null && keeping != null && keeping.fromLauncher != null)
        PlannedChange(
          'copytheme',
          'Bring your current theme to the new launcher',
          keeping.count == 0
              ? 'A copy of its settings. Your current launcher keeps its own.'
              : 'A copy of its ${keeping.count} ${keeping.count == 1 ? 'picture' : 'pictures'} and its settings. '
                    'Your current launcher keeps its own.',
        )
      else if (theme == null && keeping != null)
        PlannedChange(
          'keeptheme',
          'Keep your current theme',
          !keeping.readable
              ? 'It stays as it is. You can replace it later in the editor.'
              : keeping.count == 0
              ? 'Its settings stay as they are, and the editor starts from them.'
              : 'Its settings and its ${keeping.count} ${keeping.count == 1 ? 'picture stay' : 'pictures stay'} as they '
                    'are, and the editor starts from them.',
        ),
      if (!profile.launcherOnly)
        const PlannedChange(
          'check',
          'Check that Home opens the launcher',
          'Presses Home on the TV once and looks at what opens.',
        ),
    ];
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String _kb(int b) =>
      b < 1024 * 1024 ? '${(b / 1024).ceil()} KB' : '${(b / 1024 / 1024).toStringAsFixed(1)} MB';

  Future<void> guard(String before) async {
    final p = Playback.parse(await tv.run(Playback.command));
    final why = p.block;
    log.add(
      'guard before $before: ${why ?? 'clear'} (front ${p.front}, media ${p.media?.name}, inputs ${p.tvSessions})',
    );
    if (why != null) throw StepFailed(why);
  }

  Future<void> runStep(String id) async {
    switch (id) {
      case 'backup':
        await backup();
      case 'install':
        await guard('install');
        await installLauncher();
      case 'grants':
        await grants();
      case 'home':
        await guard('home');
        await takeHome();
      case 'homekey':
        await guard('home key helper');
        await enableHomeKeyService();
      case 'theme':
        await guard('theme');
        await applyTheme(theme!);
      case 'copytheme':
        await guard('copy theme');
        await copyThemeFrom(profile.previousLauncher!);
      case 'check':
        await guard('home check');
        await homeCheck(expect: launcher.package);
    }
  }

  // ---- backup ----

  Future<Backup> backup() async {
    if (_localBackup.existsSync()) {
      log.add('backup: kept the first record from an earlier run');
      return Backup.fromJson(jsonDecode(_localBackup.readAsStringSync()) as Map<String, dynamic>);
    }
    if (await _unfiledRecord() case final record?) {
      final b = Backup.fromJson(jsonDecode(record) as Map<String, dynamic>);
      backupFolder.createSync(recursive: true);
      _writeLocal(_localBackup, utf8.encode(record));
      return b;
    }
    // A new record: theme files still here belong to one that was undone.
    if (_localTheme.existsSync()) {
      _localTheme.renameSync('${_localTheme.path}.undone-${DateTime.now().millisecondsSinceEpoch}');
    }
    final stock = profile.stockLauncher;
    final out = await tv.run(
      [
        'echo @@a11y; settings get secure enabled_accessibility_services',
        'echo @@a11yon; settings get secure accessibility_enabled',
        for (final k in Backup.scaleKeys) 'echo @@$k; settings get global $k',
        'echo @@time; settings get system time_12_24',
        if (stock != null) 'echo @@stock; pm list packages -d $stock',
      ].join('; '),
    );
    final s = sections(out);
    // Before the record, so a record never exists without its theme files.
    final snapshot = info.installedLauncherVersion == null ? null : await _snapshotTheme();
    final b = Backup(
      tvId: tvId,
      takenAt: DateTime.now(),
      homeComponent: info.homeComponent,
      stockLauncher: stock,
      stockEnabled: stock == null || !(s['stock'] ?? '').contains('package:$stock'),
      a11yServices: (s['a11y'] ?? '').trim(),
      a11yEnabled: (s['a11yon'] ?? '').trim(),
      scales: {for (final k in Backup.scaleKeys) k: (s[k] ?? '').trim()},
      launcherVersionBefore: info.installedLauncherVersion,
      themeFiles: snapshot?.files,
      themeReadable: snapshot?.readable ?? true,
      themeMissing: snapshot?.missing ?? false,
      timeFormat: Backup.timeFormatValue(s['time'] ?? ''),
    );
    // On the TV too, in a place that survives removing the launcher. Written only if no record is there yet.
    await _saveRecord(b, replace: false);
    log.add('backup: saved (home ${b.homeComponent}, stock ${b.stockLauncher}, a11y ${b.a11yServices})');
    return b;
  }

  /// Writes [b] on this computer and on the TV, the TV's copy only once the copy sent is checked whole. [replace] false
  /// leaves a record already on the TV as it is (the first record wins).
  Future<void> _saveRecord(Backup b, {required bool replace}) async {
    final json = const JsonEncoder.withIndent('  ').convert(b.toJson());
    backupFolder.createSync(recursive: true);
    _writeLocal(_localBackup, utf8.encode(json));
    final bytes = Uint8List.fromList(utf8.encode(json));
    await tv.push(bytes, '${Backup.remotePath}.new');
    final move = 'mv -f ${Backup.remotePath}.new ${Backup.remotePath}';
    await tv.run(
      'case "\$(md5sum ${Backup.remotePath}.new 2>/dev/null)" in ${md5.convert(bytes)}*) '
      '${replace ? move : '[ -f ${Backup.remotePath} ] || $move'} ;; esac; '
      'rm -f ${Backup.remotePath}.new; sync',
    );
  }

  /// The TV's 12 or 24-hour setting as it is now, added to the backup [b] when the record doesn't have it yet (one
  /// taken before the Clock page existed). Called before the app first changes the setting, so what's recorded is how
  /// the TV had it; once recorded it's never replaced.
  Future<Backup> rememberTimeFormat(Backup b) async {
    if (b.timeFormat != null) return b;
    final now = Backup.timeFormatValue(await tv.run('settings get system time_12_24'));
    final amended = b.amended(timeFormat: now);
    await _saveRecord(amended, replace: true);
    log.add('backup: added the TV\'s time format as it was ($now)');
    return amended;
  }

  // ---- clock and screensaver ----

  /// Sets the TV's own 12 or 24-hour setting, which the launcher's clocks follow, and reads it back.
  Future<void> setTimeFormat({required bool use24h}) async {
    final want = use24h ? '24' : '12';
    final out = (await tv.run('settings put system time_12_24 $want; settings get system time_12_24')).trim();
    log.add('clock: time format $want (TV says ${out.split('\n').last})');
    if (!out.endsWith(want)) throw StepFailed('The TV didn\'t take the 12 or 24-hour setting.', detail: out);
  }

  /// MainActivity's idle_key action: Home shows its idle screen (the screensaver) now.
  static const idleNowAction = 'com.gathin.tvhome.action.IDLE_NOW';

  /// Shows the screensaver now, as a few presses of the remote's button would (the launcher's IDLE_NOW).
  Future<void> showIdleNow() async {
    final out = await tv.run('am start -n ${launcher.component} -a $idleNowAction 2>&1');
    log.add('preview: screensaver shown (${out.trim().split('\n').first})');
    if (out.contains('Error')) throw StepFailed('The TV didn\'t show the screensaver.', detail: out.trim());
  }

  /// A key the launcher's Home ignores, so it only wakes Home from its idle screen: a person who already woke it with
  /// the remote sees nothing happen.
  static const quietKey = 'KEYCODE_F12';

  /// Ends the preview: wakes Home with [quietKey], but only while the launcher is what's in front, so nothing reaches
  /// an app the person opened meanwhile.
  Future<void> endIdlePreview() async {
    final front = Playback.parse(await tv.run(Playback.command)).front;
    if (front != launcher.package) {
      log.add('preview: ended, $front is in front now, so no key was sent');
      return;
    }
    await tv.run('input keyevent $quietKey');
    log.add('preview: ended, Home woken');
  }

  Directory get _localTheme => Directory('${backupFolder.path}/${tvKey ?? tvId}-theme');

  /// The files a theme can change: what the theme tools manage, and the revision marker.
  static bool themeOwned(String name) => managed(name) || name == 'theme_revision';

  /// Copies the launcher's theme files aside on the TV (survives removing the launcher) and onto this computer,
  /// each checked against the TV's own MD5.
  Future<({Map<String, String>? files, bool readable, bool missing})> _snapshotTheme() async {
    final sums = await remoteSums();
    if (sums == null) {
      // Not there at all, as opposed to there but closed to the shell: Android/data lists, and the folder isn't in it.
      final dir = launcher.themeDir, data = dir.substring(0, dir.indexOf('/${launcher.package}/'));
      if ((await tv.run('ls $data >/dev/null 2>&1 && [ ! -e $dir ] && echo MISSING')).contains('MISSING')) {
        log.add('backup: the launcher hasn\'t made its theme folder yet, so there is no theme to save');
        return (files: const <String, String>{}, readable: true, missing: true);
      }
      log.add('backup: the launcher\'s theme folder can\'t be read on this TV, so it can\'t be saved');
      return (files: null, readable: false, missing: false);
    }
    final files = {
      for (final e in sums.entries)
        if (themeOwned(e.key)) e.key: e.value,
    };
    final dir = launcher.themeDir, keep = Backup.themeRemoteDir;
    await tv.run('rm -rf $keep; mkdir -p $keep');
    final names = files.keys.toList();
    for (var i = 0; i < names.length; i += 100) {
      await tv.run(
        names
            .sublist(i, min(i + 100, names.length))
            .map((n) {
              final folder = n.contains('/') ? n.substring(0, n.lastIndexOf('/')) : null;
              return '${folder == null ? '' : 'mkdir -p $keep/$folder; '}cp $dir/$n $keep/$n';
            })
            .join('; '),
        timeout: const Duration(minutes: 2),
      );
    }
    await tv.run('sync', timeout: const Duration(minutes: 1));
    if (_localTheme.existsSync()) _localTheme.deleteSync(recursive: true);
    var bytes = 0;
    for (final n in names) {
      final data = await tv.pull('$keep/$n');
      if (md5.convert(data).toString() != files[n])
        throw StepFailed(
          'The launcher\'s theme changed while it was being saved. Try again.',
          detail: '$n changed during the snapshot',
        );
      File('${_localTheme.path}/$n')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data, flush: true);
      bytes += data.length;
    }
    log.add('backup: saved ${files.length} theme files (${_kb(bytes)}), checked');
    return (files: files, readable: true, missing: false);
  }

  /// Whether the launcher can open a file the shell copied into its folder; found out once per TV.
  bool? _cpReadable;

  /// Writes [names] from [fromDir] on the TV into the launcher's theme folder, so the launcher can open them. [sums]
  /// gives each file's MD5. Every file is checked before it takes the place of the old one (lib/core/safe_write.dart),
  /// so a write that's cut off never leaves an empty or half-written file, and everything is synced to storage.
  ///
  /// The files take their places in [writeOrder]: config.json always last, so the launcher never reads a config that
  /// names a font, wallpaper or photo that isn't there yet.
  Future<void> _writeThemeFiles(String fromDir, List<String> given, Map<String, String> sums, String why) async {
    if (given.isEmpty) return;
    final names = writeOrder(given);
    final dir = launcher.themeDir, uri = launcher.themeUri;
    SafeItem item(String n) => (src: '$fromDir/$n', name: n, sum: sums[n]!);
    final done = <String>{};
    Future<void> write(List<String> part, {required bool provider}) async {
      final out = await tv.run(
        SafeWrite.script(dir: dir, uri: uri, provider: provider, items: [for (final n in part) item(n)]),
        timeout: Duration(seconds: 30 + (provider ? 3 : 0) * part.length),
      );
      final r = SafeWrite.parse(out);
      if (r.recovered.isNotEmpty) log.add('$why: put back ${r.recovered} after an earlier write was cut off');
      final missing = part.where((n) => !r.ok.contains(n)).toList();
      if (missing.isNotEmpty || !r.synced) {
        throw StepFailed(
          'Part of the theme couldn\'t be written. Your files were kept as they were. Try again.',
          detail: '$why: not written ${missing.take(10).toList()}${r.synced ? '' : ' (output cut off before sync)'}',
        );
      }
      done.addAll(part);
    }

    // How to write: the launcher must be able to open every file. On many TVs a file the shell copies into the
    // launcher's folder is readable by the launcher, and copying is fast. Where it isn't (theme.sh notes Android 14),
    // each file goes through the launcher's provider, about a second a file. One file is written by copy first, then
    // read back through the provider, which opens it as the launcher: the same check the launcher itself would face.
    if (_cpReadable == null) {
      final n = names.first;
      await write([n], provider: false);
      final back = (await tv.run('content read --uri $uri/$n 2>/dev/null | md5sum')).trim();
      _cpReadable = back.startsWith(sums[n]!);
      log.add(
        '$why: the launcher ${_cpReadable! ? 'can' : 'can\'t'} read a copied file, so files are written with '
        '${_cpReadable! ? 'copy, check and rename' : 'its provider, checked and kept until each one reads back'}',
      );
      if (_cpReadable!) {
        done.add(n);
      } else {
        done.remove(n);
      }
    }
    final rest = names.where((n) => !done.contains(n)).toList();
    final batch = _cpReadable! ? 100 : 50;
    for (var i = 0; i < rest.length; i += batch) {
      await write(rest.sublist(i, min(i + batch, rest.length)), provider: !_cpReadable!);
    }
  }

  /// The theme folder of another launcher of the family.
  static String themeDirOf(String package) => '/sdcard/Android/data/$package/files';

  /// Copies the theme of [other] (the launcher that was Home) into the new launcher, checked by MD5. [other]'s own
  /// files are only read: it keeps its theme as it is.
  Future<int> copyThemeFrom(String other) async {
    if (!packageRe.hasMatch(other)) throw StepFailed('Your current launcher\'s theme can\'t be copied.');
    final theirs = await remoteSumsOf(themeDirOf(other));
    if (theirs == null) {
      throw StepFailed('Your current launcher\'s theme can\'t be read on this TV, so it can\'t be copied.');
    }
    final files = {
      for (final e in theirs.entries)
        if (themeOwned(e.key) && e.key != 'theme_revision') e.key: e.value,
    };
    // Staged in /data/local/tmp first: a plain folder the writer can read from, separate from the other launcher's.
    const stage = '/data/local/tmp/tvsetup-theme-copy';
    final from = themeDirOf(other), names = files.keys.toList();
    await tv.run('rm -rf $stage; mkdir -p $stage; mkdir -p ${launcher.themeDir} 2>/dev/null; true');
    for (var i = 0; i < names.length; i += 100) {
      await tv.run(
        names
            .sublist(i, min(i + 100, names.length))
            .map((n) {
              final folder = n.contains('/') ? n.substring(0, n.lastIndexOf('/')) : null;
              return '${folder == null ? '' : 'mkdir -p $stage/$folder; '}cp $from/$n $stage/$n';
            })
            .join('; '),
        timeout: const Duration(minutes: 2),
      );
    }
    final now = await remoteSums() ?? const {};
    final write = [
      for (final e in files.entries)
        if (now[e.key] != e.value) e.key,
    ];
    final extra = [
      for (final n in now.keys)
        if (managed(n) && !files.containsKey(n)) n,
    ];
    if (theirs.containsKey(TvTheme.removedFile)) {
      // Titles taken off on the TV are still in their config, hidden by the launcher's own list, which the new launcher
      // must write itself: they stay off by leaving them out of the copy.
      final look = await TvThemeReader.look(tv, other);
      if (look != null && look.removed.isNotEmpty && look.configBytes != null) {
        final less = Uint8List.fromList(
          utf8.encode(const JsonEncoder.withIndent('  ').convert(WatchlistKeys.without(look.config, look.removed))),
        );
        await tv.push(less, '$stage/config.json');
        files['config.json'] = md5.convert(less).toString();
        if (!write.contains('config.json')) write.add('config.json');
        log.add('copy theme: ${look.removed.length} titles taken off on the TV stay off');
      }
    }
    log.add('copy theme from $other: ${files.length} files, ${write.length} to write, ${extra.length} to remove');
    final rev = await _stageRevision(stage);
    await _writeThemeFiles(stage, [...write, 'theme_revision'], {...files, 'theme_revision': rev}, 'copy theme');
    if (extra.isNotEmpty) await _deleteAll(extra);
    final after = await remoteSums() ?? const {};
    final wrong = [
      for (final e in files.entries)
        if (after[e.key] != e.value) e.key,
    ];
    await tv.run('rm -rf $stage');
    if (wrong.isNotEmpty) {
      throw StepFailed(
        'Part of your current theme didn\'t copy intact. Try again.',
        detail: 'checksum differs: $wrong',
      );
    }
    await tv.run(restartCommand(launcher.package, launcher.component), timeout: const Duration(seconds: 40));
    log.add('copy theme: ${files.length} files match, and the launcher was restarted');
    return files.length;
  }

  /// Puts the saved theme back and checks every file's MD5. Only what differs is written; files the setup added are
  /// removed.
  Future<int> restoreTheme(Map<String, String> saved) async {
    final now = await remoteSums();
    if (now == null)
      throw StepFailed('The launcher\'s theme folder can\'t be read any more, so the theme wasn\'t put back.');
    final write = [
      for (final e in saved.entries)
        if (now[e.key] != e.value) e.key,
    ];
    final extra = [
      for (final n in now.keys)
        if (themeOwned(n) && !saved.containsKey(n)) n,
    ];
    log.add('undo theme: ${write.length} to write, ${extra.length} to remove');

    // The source is the copy kept on the TV when it's intact, otherwise this computer's copy is sent back up.
    final keep = Backup.themeRemoteDir;
    final kept = await remoteSumsOf(keep) ?? const <String, String>{};
    for (final n in write) {
      if (kept[n] == saved[n]) continue;
      final local = _savedThemeFile(n, saved[n]!);
      if (local == null)
        throw StepFailed(
          'Part of the saved theme is missing, so it can\'t be put back.',
          detail: '$n missing locally and on the TV',
        );
      await tv.push(local, '$keep/$n');
    }

    await _writeThemeFiles(keep, write, saved, 'undo theme');
    final uri = launcher.themeUri;
    if (extra.isNotEmpty) await _deleteAll(extra);

    final after = await remoteSums() ?? const {};
    final wrong = [
      for (final e in saved.entries)
        if (after[e.key] != e.value) e.key,
    ];
    final left = [
      for (final n in after.keys)
        if (themeOwned(n) && !saved.containsKey(n)) n,
    ];
    if (wrong.isNotEmpty || left.isNotEmpty) {
      throw StepFailed(
        'The theme was put back, but part of it doesn\'t match what was saved.',
        detail: 'checksum differs: $wrong; left over: $left',
      );
    }
    // And the launcher can open them: a few read back through its provider, which opens files as the launcher.
    final names = saved.keys.toList();
    for (final n in {
      if (names.isNotEmpty) names.first,
      if (names.length > 2) names[names.length ~/ 2],
      if (names.isNotEmpty) names.last,
    }) {
      final got = (await tv.run('content read --uri $uri/$n 2>/dev/null | md5sum')).trim();
      if (!got.startsWith(saved[n]!))
        throw StepFailed(
          'The theme was put back, but the launcher can\'t open it.',
          detail: 'provider read of $n gave $got',
        );
    }
    await tv.run(restartCommand(launcher.package, launcher.component), timeout: const Duration(seconds: 40));
    log.add('undo theme: ${saved.length} files match the saved checksums, and the launcher can open them');
    return saved.length;
  }

  Future<Backup?> readBackup() async {
    if (_localBackup.existsSync()) {
      return Backup.fromJson(jsonDecode(_localBackup.readAsStringSync()) as Map<String, dynamic>);
    }
    final record = await _unfiledRecord();
    return record == null ? null : Backup.fromJson(jsonDecode(record) as Map<String, dynamic>);
  }

  // ---- launcher ----

  Future<void> installLauncher() async {
    if (_upToDate) {
      log.add('install: version ${info.installedLauncherVersion} already installed');
    } else {
      final out = await tv.install(apk);
      log.add('install: $out');
      if (!out.contains('Success')) {
        if (out.contains('INSTALL_FAILED_OLDER_SDK'))
          throw StepFailed('This TV\'s Android is too old for the launcher.');
        if (out.contains('INSUFFICIENT_STORAGE'))
          throw StepFailed('The TV is out of space. Free some up and try again.');
        if (out.contains('UPDATE_INCOMPATIBLE')) {
          throw StepFailed('A launcher with the same name but a different signature is on the TV. Remove it first.');
        }
        throw StepFailed('The TV refused the launcher. The log has the details.');
      }
    }
    // Start it on its own before Home is touched: a launcher that can't start must never be made Home.
    final start = await tv.run(
      'am start -W -a android.intent.action.MAIN -c android.intent.category.HOME -n ${launcher.component}',
    );
    log.add('start: ${start.trim().split('\n').join(' | ')}');
    if (!start.contains('Status: ok') || RegExp(r'^Error', multiLine: true).hasMatch(start)) {
      throw StepFailed(
        profile.alreadyHome
            ? 'The new launcher is on the TV but didn\'t start. Undo everything brings back the TV\'s own Home.'
            : 'The launcher was installed but did not start. Home was left as it was.',
      );
    }
  }

  Future<void> grants() async {
    final out = await tv.run(
      [
        'pm grant ${launcher.package} android.permission.READ_TV_LISTINGS 2>/dev/null; echo listings \$?',
        'pm grant ${launcher.package} android.permission.ACCESS_FINE_LOCATION 2>/dev/null; echo location \$?',
        'cmd package compile -m speed -f ${launcher.package} >/dev/null 2>&1; echo compiled',
      ].join('; '),
    );
    log.add('grants: ${out.trim().split('\n').join(', ')}');
  }

  Future<String> _home() async => (await tv.run(homeQuery)).trim().split('\n').last.trim();

  /// Ours becomes Home first; only once Home resolves to it is the stock launcher switched off, and Home is set again
  /// afterwards because Android drops the choice whenever the set of Home apps changes.
  ///
  /// Android TV's own launcher (com.google.android.tvlauncher, priority 2) outranks a chosen Home: there the choice is
  /// accepted but Home still resolves to the stock launcher until it is switched off. Then, and only then, the switch
  /// goes ahead: the command below sets Home again, checks it, and turns the stock launcher back on when Home lands
  /// anywhere but ours, so the TV is never left without its Home. Found on tv-clean, a stock Android TV emulator.
  Future<void> takeHome() async {
    final stock = profile.stockLauncher;
    await tv.run('cmd package set-home-activity --user 0 ${launcher.component}');
    var now = await _home();
    log.add('home after set: $now');
    final outranked = stock != null && packageRe.hasMatch(stock) && now.startsWith('$stock/');
    if (!now.startsWith('${launcher.package}/') && !outranked) {
      throw StepFailed('The TV did not accept the launcher as Home. Nothing was switched off.');
    }
    if (outranked) log.add('home: $stock outranks a chosen Home; switching it off with the check that gives it back');
    await _quietOtherLaunchers();
    if (stock != null && packageRe.hasMatch(stock)) {
      // Switching the stock launcher off, setting Home again and checking it, and turning the stock launcher back on
      // when Home lands elsewhere, all in one command on the TV: a TV must never be left with its Home switched off
      // and nothing in its place because this device went away in between.
      final out = await tv.run(
        uncut(
          '{ pm disable-user --user 0 $stock; cmd package set-home-activity --user 0 ${launcher.component}; } '
          '>/dev/null 2>&1; h=\$($homeQuery | tail -n 1); case "\$h" in ${launcher.package}/*) ;; *) '
          '{ pm enable --user 0 $stock; cmd package set-home-activity --user 0 \$($homeQuery $stock | tail -n 1); } '
          '>/dev/null 2>&1; echo @gave-back ;; esac; echo "\$h"',
        ),
      );
      now = out.trim().split('\n').last.trim();
      log.add('home after switching off $stock: $now');
      if (!now.startsWith('${launcher.package}/')) {
        log.add('home given back: ${await _home()}');
        throw StepFailed(
          'Another app took over Home, so the TV\'s own Home screen was turned back on.',
          detail: 'home resolved to $now after disabling $stock',
        );
      }
    }
  }

  /// Another launcher of the family stays installed, but its accessibility helpers (HomeKeyService, InputKeyService)
  /// would still catch the remote's Home key and open it. They come off the enabled list; the backup has the list as
  /// it was, and Undo everything puts it back.
  Future<void> _quietOtherLaunchers() async {
    final others = profile.otherLaunchersInstalled.where(packageRe.hasMatch).toList();
    if (others.isEmpty) return;
    final list = (await tv.run('settings get secure enabled_accessibility_services')).trim();
    if (list.isEmpty || list == 'null') return;
    final keep = [
      for (final c in list.split(':'))
        if (c.isNotEmpty && !others.any((o) => c.startsWith('$o/'))) c,
    ];
    if (keep.length == list.split(':').where((c) => c.isNotEmpty).length) return;
    final value = keep.join(':');
    if (!RegExp(r'^[\w.$/:]*$').hasMatch(value)) return; // only component names go into the command
    await tv.run(
      value.isEmpty
          ? 'settings delete secure enabled_accessibility_services'
          : 'settings put secure enabled_accessibility_services $value',
    );
    log.add('home: the other launcher\'s helpers are off while the new launcher is Home');
  }

  /// Adds the service without dropping anyone else's; see build-and-install.sh's enable_service for the dance.
  Future<void> enableHomeKeyService() => _enableService('HomeKeyService', 'home key helper');

  /// Night light's own service. It can't see a key, so the remote stays as it was; the Home key helper is never turned
  /// on for it.
  Future<void> enableNightService() => _enableService(NightNow.service, 'night light service');

  Future<void> _enableService(String name, String what) async {
    final svc = launcher.componentOf(name);
    // Uncut: the dance empties the list for a moment, which must never be where it stops.
    final out = await tv.run(
      uncut(
        'cmd appops set ${launcher.package} AUTO_START allow >/dev/null 2>&1; '
        's=\$(settings get secure enabled_accessibility_services); case "\$s" in '
        '*$name*) settings put secure enabled_accessibility_services \'\'; settings put secure accessibility_enabled 0; sleep 1; settings put secure enabled_accessibility_services "\$s" ;; '
        "null|'') settings put secure enabled_accessibility_services $svc ;; "
        '*) settings put secure enabled_accessibility_services "\$s:$svc" ;; esac; '
        'settings put secure accessibility_enabled 1; settings get secure enabled_accessibility_services',
      ),
    );
    log.add('$what: ${out.trim()}');
    if (!out.contains(name)) throw StepFailed('The TV did not turn the $what on.');
  }

  /// Presses Home once and checks which app came up.
  Future<void> homeCheck({required String expect}) async {
    await tv.run('input keyevent KEYCODE_HOME');
    String? front;
    for (var i = 0; i < 8 && front != expect; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      front = Playback.parseFront(await tv.run("dumpsys window displays | grep -E 'mCurrentFocus|mFocusedApp'"));
    }
    log.add('home check: expected $expect, front is $front');
    if (front != expect) {
      final name = expect == launcher.package ? 'the new launcher' : DeviceProfile.homeName(expect);
      throw StepFailed(
        'Pressing Home on the TV didn\'t open $name. Press Home on the remote to see what opens, then try again.',
        detail: 'expected $expect, front $front',
      );
    }
  }

  // ---- theme, sent as a delta ----

  /// Theme files are sent here first, then written into the launcher's folder from it.
  static const sendStage = '/data/local/tmp/tvsetup-theme-send';

  /// A new revision tells the launcher to drop on-TV layout choices, even when config.json didn't change. It is put in
  /// [stage] as `theme_revision` and written with the theme's other files, before config.json; returns its MD5.
  Future<String> _stageRevision(String stage) async {
    final rev = Uint8List.fromList(
      utf8.encode(List.generate(16, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join()),
    );
    await tv.push(rev, '$stage/theme_revision');
    return md5.convert(rev).toString();
  }

  /// The order theme files take their places on the TV: every other file first (fonts, wallpaper, screensaver photo,
  /// anything else), then `theme_revision`, and `config.json` last. A write cut off part way then leaves the old
  /// config.json, which names only files that are still there (deletions come after it), never a new config.json
  /// that names a file not yet written.
  static List<String> writeOrder(Iterable<String> names) => [
    for (final n in names)
      if (n != 'config.json' && n != 'theme_revision') n,
    if (names.contains('theme_revision')) 'theme_revision',
    if (names.contains('config.json')) 'config.json',
  ];

  /// One rm for everything (fast), then the launcher's provider only for what the shell wasn't allowed to remove:
  /// each `content delete` starts a process, so hundreds of them take minutes.
  Future<void> _deleteAll(List<String> names) async {
    final dir = launcher.themeDir;
    for (var i = 0; i < names.length; i += 200) {
      final part = names.sublist(i, min(i + 200, names.length));
      await tv.run('cd $dir 2>/dev/null && rm -f ${part.map((n) => "'$n'").join(' ')} 2>/dev/null; true');
    }
    final left = await remoteSums() ?? const {};
    final stuck = names.where(left.containsKey).toList();
    if (stuck.isEmpty) return;
    log.add('theme: ${stuck.length} files needed the provider to delete');
    await tv.run(
      stuck.map((n) => 'content delete --uri ${launcher.themeUri}/$n 2>/dev/null').join('; '),
      timeout: Duration(seconds: 30 + stuck.length),
    );
  }

  /// Files the theme tools own on the TV. Anything else there (the launcher's own state) is never deleted.
  static bool managed(String name) {
    if (const {'config.json', 'wallpaper.jpg', 'wallpaper.png'}.contains(name)) return true;
    final parts = name.split('/');
    return parts.length == 2 &&
        RegExp(r'^[a-z0-9_-]+$').hasMatch(parts[0]) &&
        RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(parts[1]) &&
        RegExp(r'\.(jpe?g|png|webp|ttf|otf)$|^captions\.txt$', caseSensitive: false).hasMatch(parts[1]);
  }

  Future<Map<String, String>?> remoteSums() => remoteSumsOf(launcher.themeDir);

  /// Name to MD5 of every file under [dir] on the TV, or null when the shell can't read it. The listing ends with the
  /// TV's own count of the files; one without that end, or with fewer sums than the count, throws [IncompleteListing]
  /// (the connection dropped part way, say), so a partial list is never taken for the folder.
  Future<Map<String, String>?> remoteSumsOf(String dir) async =>
      parseSums(await tv.run(sumsCommand(dir), timeout: const Duration(minutes: 3)), dir);

  /// Many files to one md5sum, which is far quicker than one each; one each where the TV's find can't, or a sum is
  /// missing.
  static String sumsCommand(String dir) =>
      'if cd $dir 2>/dev/null; then echo LISTED; s=\$(find . -type f -exec md5sum {} + 2>/dev/null); '
      'if [ "\$(echo "\$s" | grep -c .)" -eq "\$(find . -type f 2>/dev/null | wc -l)" ]; then echo "\$s"; else '
      'find . -type f 2>/dev/null | while read f; do md5sum "\$f"; done; fi; '
      'echo "@end \$(find . -type f 2>/dev/null | wc -l)"; else echo "@end unreadable"; fi';

  static Map<String, String>? parseSums(String out, String dir) {
    final end = RegExp(r'^@end (\S+)\s*$', multiLine: true).firstMatch(out);
    if (end == null) throw IncompleteListing('$dir: the listing was cut off (no end marker)');
    if (end[1] == 'unreadable' || !out.contains('LISTED')) return null;
    final sums = <String, String>{};
    for (final line in out.split('\n')) {
      final m = RegExp(r'^([0-9a-f]{32})\s+\./(.+)$').firstMatch(line.trim());
      if (m != null) sums[m[2]!] = m[1]!;
    }
    final count = int.tryParse(end[1]!);
    if (count == null || sums.length != count) {
      throw IncompleteListing('$dir: ${sums.length} sums for ${end[1]} files');
    }
    return sums;
  }

  static ({List<String> send, List<String> delete, int sendBytes}) themePlan(ThemePack t, Map<String, String>? remote) {
    final local = t.sums;
    final send = [
      for (final e in local.entries)
        if (remote == null || remote[e.key] != e.value) e.key,
    ];
    final delete = [
      if (remote != null)
        for (final name in remote.keys)
          if (managed(name) && !local.containsKey(name) && !t.onTv.contains(name)) name,
    ];
    return (send: send, delete: delete, sendBytes: send.fold(0, (a, n) => a + t.files[n]!.length));
  }

  static String restartCommand(String pkg, [String? component]) =>
      "trap '' HUP PIPE; "
      'a=\$(settings get secure enabled_accessibility_services); am force-stop $pkg; case "\$($homeQuery | tail -n 1)" in '
      '$pkg/*) am start -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null ;; *) am start -n '
      '${component ?? '$pkg/.MainActivity'} >/dev/null ;; esac; case "\$a" in *$pkg*) sleep 1; settings put secure '
      'enabled_accessibility_services "\$a"; settings put secure accessibility_enabled 1; sleep 1; settings put '
      "secure enabled_accessibility_services ''; settings put secure accessibility_enabled 0; sleep 1; settings put "
      'secure enabled_accessibility_services "\$a"; settings put secure accessibility_enabled 1 ;; esac';

  /// Keeps the fonts of the person's own that the TV's theme already uses, in the places [places] (fonts' keys) where
  /// [t] would put something else: after the app restarts its own fonts aren't in memory any more, and a Put on TV
  /// that wasn't about fonts mustn't reset those places or delete the files. A font is kept only when [tvConfig] names
  /// it for that place and [remote] shows the file whole (its MD5 starts with the 12 hex digits in its name). Returns
  /// the theme with those places as the TV has them and the files in [ThemePack.onTv], and the places kept with what
  /// each says.
  static ({ThemePack theme, Map<String, Object?> kept}) keepOwnFonts(
    ThemePack t,
    Map<String, Object?>? tvConfig,
    Map<String, String>? remote,
    Set<String> places,
  ) {
    final tvFonts = tvConfig?['fonts'];
    if (tvFonts is! Map || remote == null || places.isEmpty) return (theme: t, kept: const {});
    final Map<String, Object?> config;
    try {
      config = t.config;
    } catch (_) {
      return (theme: t, kept: const {});
    }
    final ours = config['fonts'] is Map ? Map<String, Object?>.from(config['fonts'] as Map) : <String, Object?>{};
    final kept = <String, Object?>{};
    for (final place in places) {
      final theirs = tvFonts[place];
      if (theirs is! Map || theirs['file'] is! String) continue;
      final file = (theirs['file'] as String).trim();
      final m = RegExp(r'^fonts/own-([0-9a-f]{12})\.(ttf|otf)$').firstMatch(file);
      if (m == null || !(remote[file]?.startsWith(m[1]!) ?? false)) continue;
      if (jsonEncode(ours[place]) == jsonEncode(theirs)) continue;
      ours[place] = theirs;
      kept[place] = theirs;
    }
    if (kept.isEmpty) return (theme: t, kept: const {});
    final next = {...config, 'fonts': ours};
    final files = {
      ...t.files,
      'config.json': Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(next))),
    };
    final keptFiles = {for (final v in kept.values) ((v as Map)['file'] as String).trim()};
    // A font the config no longer names isn't sent; the one on the TV is used.
    final used = ThemePack(t.manifest, files).fontFiles.toSet();
    files.removeWhere((k, _) => FontFile.ownPath.hasMatch(k) && !used.contains(k));
    return (theme: ThemePack(t.manifest, files, onTv: {...t.onTv, ...keptFiles}), kept: kept);
  }

  /// The keys of the titles taken off the watchlist on the TV (watchlist_remove, mood_watched): what the launcher
  /// lists in watchlist_removed.json in its theme folder. Empty when there is none or it can't be read.
  Future<Set<String>> watchlistRemovals() async {
    final f = "'${launcher.themeDir}/watchlist_removed.json'";
    try {
      final out = await tv.run('if [ -f $f ]; then cat $f; fi 2>/dev/null');
      if (out.trim().isEmpty) return const {};
      return WatchlistKeys.removedKeys(out);
    } catch (_) {
      return const {};
    }
  }

  /// Empties watchlist_removed.json once its titles are off the list here, so a title added again later isn't hidden
  /// by an old removal. The shell first, the launcher's provider where the shell may not delete.
  Future<void> clearWatchlistRemovals() async {
    final name = 'watchlist_removed.json';
    await tv.run(
      "rm -f '${launcher.themeDir}/$name' 2>/dev/null; "
      "[ -f '${launcher.themeDir}/$name' ] && content delete --uri ${launcher.themeUri}/$name 2>/dev/null; true",
    );
  }

  /// The TV's config.json, or null when it can't be read or isn't a JSON object.
  Future<Map<String, Object?>?> tvConfig() async {
    try {
      final out = await tv.run("cat '${launcher.themeDir}/config.json' 2>/dev/null");
      final v = jsonDecode(out.trim());
      return v is Map<String, Object?> ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// The TV's files as [applyTheme] left them; null when they can't be read.
  Map<String, String>? sumsAfterApply;

  /// Puts [theme] on the TV. With [keepOwnFontsIn] (fonts' place keys the person didn't change), the fonts of their
  /// own the TV's theme already uses there are kept (keepOwnFonts); returns those places with what each says.
  ///
  /// With [expect] (TvTheme.mark of what the TV had when it was last read), nothing is written when the TV has
  /// something else by now: [ThemeChangedOnTv].
  Future<Map<String, Object?>> applyTheme(
    ThemePack theme, {
    Set<String> keepOwnFontsIn = const {},
    Map<String, String>? expect,
  }) async {
    var t = theme;
    final remote = await remoteSums();
    if (expect != null && (remote == null || !TvTheme.sameMark(TvTheme.mark(remote), expect))) {
      log.add('theme: not sent, the TV\'s theme changed since it was read');
      throw const ThemeChangedOnTv();
    }
    var kept = const <String, Object?>{};
    if (keepOwnFontsIn.isNotEmpty && remote != null && remote.containsKey('config.json')) {
      final r = keepOwnFonts(t, await tvConfig(), remote, keepOwnFontsIn);
      t = r.theme;
      kept = r.kept;
      // Where, never which: an own font's name stays out of the log.
      if (kept.isNotEmpty) log.add('theme: kept the own font already on the TV for ${kept.keys.join(', ')}');
    }
    final problems = t.check();
    if (problems.isNotEmpty) throw StepFailed('This theme can\'t be used. ${problems.join(' ')}');
    final p = themePlan(t, remote);
    log.add(
      'theme ${t.manifest.id}: send ${p.send}, delete ${p.delete}${remote == null ? ' (folder not readable, sending all)' : ''}',
    );
    // Sent to a stage first, then each file is checked and takes the old one's place only when it's whole.
    final folders = {
      for (final n in p.send)
        if (n.contains('/')) n.substring(0, n.lastIndexOf('/')),
    };
    await tv.run(
      ['rm -rf $sendStage', 'mkdir -p $sendStage', for (final f in folders) 'mkdir -p $sendStage/$f'].join('; '),
    );
    // config.json goes up last as well, and takes its place last (writeOrder); files it no longer names are deleted
    // only after it.
    for (final name in writeOrder(p.send)) {
      await tv.push(t.files[name]!, '$sendStage/$name');
    }
    final rev = await _stageRevision(sendStage);
    await _writeThemeFiles(sendStage, [...p.send, 'theme_revision'], {...t.sums, 'theme_revision': rev}, 'theme');
    await tv.run('rm -rf $sendStage');
    if (p.delete.isNotEmpty) await _deleteAll(p.delete);
    final after = await remoteSums();
    sumsAfterApply = after;
    if (after != null) {
      final wrong = [
        for (final n in p.send)
          if (after[n] != t.sums[n]) n,
      ];
      if (wrong.isNotEmpty) {
        throw StepFailed('Part of the theme didn\'t arrive intact. Try again.', detail: 'checksum differs: $wrong');
      }
    }
    await tv.run(restartCommand(launcher.package, launcher.component), timeout: const Duration(seconds: 40));
    return kept;
  }

  static DateTime? _takenAt(File f) {
    try {
      return Backup.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>).takenAt;
    } catch (_) {
      return null;
    }
  }

  // ---- Update the TV's launcher ----

  /// Whether this app brings a newer launcher than the TV has.
  static bool canUpdate(DeviceInfo info, LauncherInfo launcher) =>
      (compareVersions(launcher.versionName, info.installedLauncherVersion) ?? 0) > 0;

  /// Installs the newer launcher over the TV's, on its own: behind the playback check, with the record of how the TV
  /// was in place first, so Undo everything works as before. The theme isn't touched; its files are compared before and
  /// after all the same.
  Future<void> updateLauncher() async {
    await guard('launcher update');
    await backup();
    final before = await remoteSums();
    await installLauncher();
    final now = RegExp(r'versionName=(\S+)')
        .firstMatch(await tv.run('dumpsys package ${launcher.package} | grep -m1 versionName'))?[1];
    if (now != launcher.versionName) {
      throw StepFailed('The TV still has the old launcher. Try again.', detail: 'version after the update: $now');
    }
    await grants();
    // The update is on; what's left presses Home, so it's left out if something started playing meanwhile.
    final playing = Playback.parse(await tv.run(Playback.command)).block;
    if (playing != null) {
      log.add('launcher: not checking Home after the update, $playing');
    } else {
      if (profile.wantsHomeKeyService && !profile.launcherOnly) await enableHomeKeyService();
      final helpers = await tv.run('settings get secure enabled_accessibility_services');
      if (helpers.contains(launcher.componentOf(NightNow.service))) await enableNightService();
      if (profile.alreadyHome) await homeCheck(expect: launcher.package);
    }
    final after = await remoteSums();
    if (before != null && (after == null || !TvTheme.sameMark(TvTheme.mark(before), TvTheme.mark(after)))) {
      throw StepFailed(
        'The launcher was updated, but its theme isn\'t the same any more. Put your theme on the TV again.',
      );
    }
    log.add(
      'launcher: updated from ${info.installedLauncherVersion} to $now, theme ${before == null ? 'not readable' : 'unchanged'}',
    );
  }

  // ---- Night light ----

  /// Night light as the TV has it now, or null when the answer wasn't whole.
  Future<NightNow?> nightNow() async => NightNow.parse(await tv.run(NightNow.command(launcher)), launcher);

  /// The backup's copy of how the picture modes were, brought up to date with the TV's own notes in [n]. Only on this
  /// device ([local]) while nothing on the TV may change yet; nothing at all without a backup of this TV.
  Future<Backup?> keepNightColours(NightNow n, {bool local = false}) async {
    if (!_localBackup.existsSync()) return null;
    final b = Backup.fromJson(jsonDecode(_localBackup.readAsStringSync()) as Map<String, dynamic>);
    final copy = NightNotes.merge(b.nightColours, n.notes.values);
    if (copy == null || copy == b.nightColours) return b;
    final amended = b.amended(nightColours: copy);
    if (local) {
      _writeLocal(_localBackup, utf8.encode(const JsonEncoder.withIndent('  ').convert(amended.toJson())));
    } else {
      await _saveRecord(amended, replace: true);
    }
    log.add('backup: kept how ${NightNotes.parse(copy).length} picture modes were');
    return amended;
  }

  String? _localNightColours() => _localBackup.existsSync()
      ? Backup.fromJson(jsonDecode(_localBackup.readAsStringSync()) as Map<String, dynamic>).nightColours
      : null;

  /// Gives the TV [s], which the launcher takes up at once, with no restart. The first time it's turned on: how the
  /// picture is now goes into the backup, then the launcher gets its two permissions and its helper is turned on.
  /// With [preview] the warmth is shown for a moment, whatever the schedule says; the TV ends that by itself. With
  /// [ready] nothing shows yet, but all that a first preview needs is done.
  ///
  /// [seen] is the TV as last read, a few seconds ago at most. When only the warmth differs from it and the launcher has
  /// the picture in hand ([NightNow.inHand]), the change goes out before anything is read, so that the TV follows the
  /// slider; what the reading afterwards says is kept as always.
  /// Returns the TV as it is afterwards.
  Future<NightNow> setNightLight(
    NightSettings s, {
    bool untilTomorrow = false,
    bool preview = false,
    bool ready = false,
    NightNow? seen,
  }) async {
    if (seen != null &&
        !untilTomorrow &&
        !ready &&
        (!preview || seen.canPreview && seen.clock > 0) &&
        seen.inHand(_localNightColours())) {
      final next = s.copyWith(previewAt: preview ? seen.clockNow : 0);
      if (next.copyWith(warmth: seen.settings.warmth, previewAt: seen.settings.previewAt) == seen.settings) {
        await _writeNight(next);
        final n = await nightNow();
        if (n != null && n.settings == next && n.lookedAfter) {
          await keepNightColours(n);
          log.add('night light: warmth ${next.warmth}${preview ? ', shown for a moment' : ''}');
          return n;
        }
        // Something isn't as it was: from the start.
      }
    }
    var n = await nightNow();
    if (n == null) throw const LinkDropped('Night light\'s state didn\'t arrive whole');
    if (!NightNow.inLauncher(n.launcherVersion)) {
      throw StepFailed('Night light needs launcher ${NightNow.since} on the TV. Update the launcher first.');
    }
    if ((preview || ready) && !n.canPreview) {
      throw StepFailed('The preview needs launcher ${NightNow.previewSince} on the TV. Update the launcher first.');
    }
    if ((untilTomorrow || preview || ready) && n.clock == 0) {
      throw StepFailed('The TV didn\'t say what time it is. Try again.');
    }
    // By the TV's clock when it's sent: what comes first here can take seconds.
    NightSettings stamped() => s.copyWith(
      manualAt: untilTomorrow ? n!.clock : null,
      previewAt: preview ? n!.clockNow : 0,
      readyAt: ready ? n!.clock : null,
    );
    var next = stamped();
    if (next.asks || preview || ready) {
      var b = (await keepNightColours(n)) ?? await backup();
      final p = n.picture;
      final copy = NightNotes.parse(b.nightColours);
      final missing = [
        for (final g in NightNow.permissions)
          if (!n.granted.contains(g)) g,
      ];
      // How it is now, unless Night light has already changed it: then the TV's note, merged above, is the original.
      final fresh = p != null && !n.notes.containsKey(p.mode) && n.owed(b.nightColours).isEmpty
          ? NightNote(
              p.mode,
              p.temp,
              p.red,
              p.green,
              p.blue,
              p.temp == 0 ? (red: p.red, green: p.green, blue: p.blue) : null,
              0,
            )
          : null;
      if (fresh != null) copy[fresh.mode] = fresh;
      final colours = copy.isEmpty ? '' : NightNotes.format(copy.values);
      final grants = {...?b.nightGrants, ...missing}.toList();
      if (colours != (b.nightColours ?? '') || grants.length != (b.nightGrants ?? const []).length) {
        b = b.amended(nightColours: colours, nightGrants: grants);
        await _saveRecord(b, replace: true);
      }
      if (missing.isNotEmpty) {
        await tv.run([for (final g in missing) 'pm grant ${launcher.package} $g 2>&1'].join('; '));
      }
      if (!n.helperOn) await enableNightService();
    }
    next = stamped();
    await _writeNight(next);
    log.add(
      'night light: ${next.schedule.name}${next.manualAt > 0 ? ', until tomorrow' : ''}, warmth ${next.warmth}'
      '${preview ? ', shown for a moment' : ''}',
    );
    n = await nightNow();
    if (n == null) throw const LinkDropped('Night light\'s state didn\'t arrive whole');
    if (n.settings != next) {
      throw StepFailed('The TV didn\'t take the Night light settings. Try again.');
    }
    if ((next.asks || preview || ready) && n.granted.length < NightNow.permissions.length) {
      throw StepFailed('The TV doesn\'t let the launcher change its picture, so Night light can\'t work on it.');
    }
    return n;
  }

  /// Always through the launcher's provider: that is what takes the change up at once.
  Future<void> _writeNight(NightSettings s) => tv.run(
    'echo ${base64.encode(utf8.encode(jsonEncode(s.toJson())))} | base64 -d | '
    'content write --uri ${launcher.themeUri}/${NightSettings.file} 2>&1',
  );

  /// Puts the picture mode the TV is showing back as it was, from this device, for when the launcher can't. Nothing
  /// is written while HDR, Dolby Vision or an HDMI input shows, nor in any other mode. Returns the TV afterwards.
  Future<NightNow> putColoursBack() async {
    final n = await nightNow();
    if (n == null) throw const LinkDropped('the picture settings didn\'t arrive whole');
    final b = await keepNightColours(n, local: true) ?? await readBackup();
    final p = n.picture, note = p == null ? null : n.owed(b?.nightColours)[p.mode];
    if (note == null) return n;
    final skip = NightVideo.skip(await tv.run(NightVideo.command));
    log.add('night light: putting picture mode ${note.mode} back${skip == null ? '' : ', not now: $skip'}');
    if (skip != null) {
      throw StepFailed(
        'Nothing was changed, because ${NightVideo.words(skip)}. Go to Home on the TV, or play an '
        'ordinary video, then try again.',
      );
    }
    final after = NightNow.pictureIn(await tv.run(nightRestoreCommand(note), timeout: const Duration(seconds: 30)));
    if (after == null) throw const LinkDropped('the picture settings didn\'t arrive whole');
    if (after.mode != note.mode) {
      throw StepFailed('The TV changed to another picture mode meanwhile. Leave it on one thing, then try again.');
    }
    if (!(note.user == null ? note : note.marked()).settledIn(after)) {
      throw StepFailed('The TV didn\'t take its colours back. Try again.', detail: 'wanted $note, got $after');
    }
    final notes = nightNotesAfter(n.notes, note.mode, launcher: n.launcherVersion != null);
    await tv.run(
      notes.isEmpty ? 'settings delete global ${NightNotes.key}' : "settings put global ${NightNotes.key} '$notes'",
    );
    log.add('night light: picture mode ${note.mode} is as it was');
    final now = await nightNow();
    if (now == null) throw const LinkDropped('the picture settings didn\'t arrive whole');
    return now;
  }

  /// How long Undo waits for the launcher to put the colours back itself.
  static Duration nightOffWait = const Duration(seconds: 20);

  /// Before Undo everything changes anything else: Night light off, and the picture mode being shown back as it was, by
  /// the launcher, else from here. A mode the TV isn't showing can't be put back now; unless [leaveOthers], this stops
  /// there, with nothing else undone.
  Future<void> _undoNight(Backup b, {required bool leaveOthers}) async {
    var n = await nightNow();
    if (n == null) throw const LinkDropped('Night light\'s state didn\'t arrive whole');
    if (!n.hasSettings && n.notes.isEmpty && n.owed(b.nightColours).isEmpty) return;
    if (n.settings.asks || n.settings.previewAt > 0 || n.settings.readyAt > 0) {
      await _writeNight(n.settings.copyWith(schedule: NightSchedule.off, manualAt: 0, previewAt: 0, readyAt: 0));
    }
    bool owedHere(NightNow n) => n.owed(b.nightColours).containsKey(n.picture?.mode);
    final wait = Stopwatch()..start();
    while (n!.lookedAfter && owedHere(n) && wait.elapsed < nightOffWait) {
      await Future<void>.delayed(const Duration(seconds: 1));
      n = await nightNow() ?? n;
    }
    final held = owedHere(n);
    var services = '';
    if (held) {
      // It can't, or didn't: from here, with the launcher held still so the two never write at the same time.
      // Android takes all its accessibility services off the list with that, the Home key helper too, so it's noted.
      services = (await tv.run('settings get secure enabled_accessibility_services; am force-stop ${launcher.package}'))
          .trim();
      n = await putColoursBack();
    }
    final others = n.owed(b.nightColours);
    if (others.isNotEmpty && !leaveOthers) {
      if (held && n.launcherVersion != null && !n.launcherOff) {
        // Running again with the services it had, so it can put the others back as they show and the remote stays as it
        // was. The restart below reads the list and turns them back on.
        if (services != 'null' && RegExp(r'^[\w.$/:]+$').hasMatch(services)) {
          await tv.run("settings put secure enabled_accessibility_services '$services'");
        }
        await tv.run(restartCommand(launcher.package, launcher.component), timeout: const Duration(seconds: 40));
      }
      log.add('undo: stopped, picture modes ${others.keys.join(', ')} are still warm');
      throw const ColoursElsewhere();
    }
    log.add('undo: night light off${others.isEmpty ? '' : ', left modes ${others.keys.join(', ')}'}');
  }

  // ---- Undo everything ----

  /// What Undo everything will do, for its dialog.
  /// The Home component to give back when Home was another launcher of the family, else null.
  static String? previousHomeOf(Backup b) {
    final c = b.homeComponent;
    if (b.stockLauncher != null || !componentRe.hasMatch(c)) return null;
    return LauncherInfo.others.contains(c.split('/').first) ? c : null;
  }

  /// The settings Undo everything puts back, as the TV has them now, so the plan can leave out what never changed.
  Future<SettingsNow> settingsNow() async {
    final s = sections(
      await tv.run(
        'echo @@a11y; settings get secure enabled_accessibility_services; '
        'echo @@a11yon; settings get secure accessibility_enabled; '
        'echo @@time; settings get system time_12_24',
      ),
    );
    return (
      a11yServices: (s['a11y'] ?? '').trim(),
      a11yEnabled: (s['a11yon'] ?? '').trim(),
      timeFormat: (s['time'] ?? '').trim(),
    );
  }

  /// What Undo everything will do, one line each. With [now] (the TV's settings as they are), the accessibility and
  /// 12/24-hour lines are there only when the TV's value differs from the backup's; without it they're always listed.
  /// Undo everything puts every saved setting back either way, which changes nothing where nothing changed.
  List<String> undoPlan(Backup b, {required bool removeLauncher, SettingsNow? now, NightNow? night}) {
    String plain(String v) => v == 'null' ? '' : v;
    final a11y =
        now == null ||
        plain(now.a11yServices) != plain(b.a11yServices) ||
        (RegExp(r'^[01]$').hasMatch(b.a11yEnabled) && plain(now.a11yEnabled) != b.a11yEnabled);
    final time = b.timeFormat != null && (now == null || plain(now.timeFormat) != plain(b.timeFormat!));
    return [
      if (night != null && (night.settings.asks || night.owed(b.nightColours).isNotEmpty))
        night.tint ? 'Turn Night light off.' : 'Turn Night light off and put the picture\'s colours back as they were.',
      if (previousHomeOf(b) != null) 'Make your current launcher Home again. It was never switched off or removed.',
      if (b.stockLauncher != null) 'Turn ${DeviceProfile.homeName(b.stockLauncher)} back on and make it Home again.',
      if (a11y && time)
        'Put the accessibility settings and the clock\'s 12 or 24-hour setting back as they were.'
      else if (a11y)
        'Put the accessibility settings back as they were.'
      else if (time)
        'Put the clock\'s 12 or 24-hour setting back as it was.',
      if (b.launcherVersionBefore != null) ...[
        'Keep the launcher, which was on the TV before this app.',
        if (b.themeMissing)
          'This launcher hasn\'t saved a theme yet, so there\'s nothing to put back.'
        else if (!b.themeReadable)
          'Its theme can\'t be put back: this TV doesn\'t let other apps read the launcher\'s files, so none were saved.'
        else if (b.themeFiles == null || b.themeFiles!.isEmpty)
          'Remove this app\'s theme, so the launcher looks as it did.'
        else
          'Put its theme back as it was: ${b.themeFiles!.length} ${b.themeFiles!.length == 1 ? 'file' : 'files'}, '
              'each checked against the copy saved before setup.',
      ] else if (removeLauncher)
        'Remove the launcher and its theme.'
      else
        'Take back the permissions the launcher was given.',
      if (b.stockLauncher != null) 'Check that Home opens ${DeviceProfile.homeName(b.stockLauncher)}.',
    ];
  }

  /// Whether the "Also remove the launcher" choice means anything on this TV.
  static bool canRemoveLauncher(Backup b) => b.launcherVersionBefore == null;

  /// [leaveOtherColours]: go on although Night light's colours are still in a picture mode the TV isn't showing
  /// ([ColoursElsewhere]); how that mode was stays noted on the TV, and connecting again offers to put it back.
  Future<void> undoEverything({required bool removeLauncher, bool leaveOtherColours = false}) async {
    await guard('undo');
    final b = await readBackup();
    if (b == null) throw StepFailed('No backup was found for this TV, so there is nothing to put back.');
    log.add('undo: from the backup taken ${b.takenAt.toUtc().toIso8601String()}');
    // First, while the launcher that keeps the notes is still there.
    await _undoNight(b, leaveOthers: leaveOtherColours);
    final stock = b.stockLauncher;
    if (stock != null && packageRe.hasMatch(stock)) {
      final home = componentRe.hasMatch(b.homeComponent) && b.homeComponent.startsWith('$stock/')
          ? b.homeComponent
          : '\$($homeQuery $stock | tail -n 1)';
      // One command: the stock launcher back on and Home again, never one without the other.
      await tv.run(
        uncut(
          '{ ${b.stockEnabled ? 'pm enable --user 0 $stock; ' : ''}'
          'cmd package set-home-activity --user 0 $home; } >/dev/null 2>&1; echo done',
        ),
      );
    }
    // Home was another launcher of the family: it was never switched off, so it only needs to be Home again.
    final previous = previousHomeOf(b);
    if (previous != null) await tv.run('cmd package set-home-activity --user 0 $previous');
    String quoted(String v) => "'${v.replaceAll("'", "'\\''")}'";
    await tv.run(
      [
        b.a11yServices == 'null' || b.a11yServices.isEmpty
            ? 'settings delete secure enabled_accessibility_services'
            : 'settings put secure enabled_accessibility_services ${quoted(b.a11yServices)}',
        if (RegExp(r'^[01]$').hasMatch(b.a11yEnabled)) 'settings put secure accessibility_enabled ${b.a11yEnabled}',
        for (final e in b.scales.entries)
          if (RegExp(r'^-?\d+(\.\d+)?$').hasMatch(e.value)) 'settings put global ${e.key} ${e.value}',
        if (b.timeFormat == '12' || b.timeFormat == '24')
          'settings put system time_12_24 ${b.timeFormat}'
        else if (b.timeFormat == 'null')
          'settings delete system time_12_24',
      ].join('; '),
    );
    if (b.launcherVersionBefore != null && b.themeReadable) {
      await restoreTheme(b.themeFiles ?? const {});
    }
    if (removeLauncher && b.launcherVersionBefore == null) {
      log.add('undo: uninstall ${(await tv.run('pm uninstall ${launcher.package}')).trim()}');
    } else {
      await tv.run(
        'pm revoke ${launcher.package} android.permission.READ_TV_LISTINGS 2>/dev/null; '
        'pm revoke ${launcher.package} android.permission.ACCESS_FINE_LOCATION 2>/dev/null; '
        '${[for (final g in b.nightGrants ?? const <String>[])
          if (NightNow.permissions.contains(g)) 'pm revoke ${launcher.package} $g 2>/dev/null; '].join()}'
        '${[
          for (final f in const [NightSettings.file, NightSettings.stateFile]) 'content delete --uri ${launcher.themeUri}/$f >/dev/null 2>&1; ',
        ].join()}true',
      );
    }
    // The notes go only when nothing is owed any more.
    if (NightNotes.parse(await tv.run('settings get global ${NightNotes.key}')).values.every((n) => n.back)) {
      await tv.run('settings delete global ${NightNotes.key}');
    }
    if (stock != null) await homeCheck(expect: stock);
    if (previous != null) await homeCheck(expect: previous.split('/').first);
    await tv.run('rm -f ${Backup.remotePath}; rm -rf ${Backup.themeRemoteDir} $sendStage');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    for (final f in {_localBackup.path, _formerBackup.path}.map(File.new)) {
      // The one an earlier version filed under the model goes with it when it's the same record, or it would be offered
      // again.
      if (f.existsSync() && (f.path == _localBackup.path || _takenAt(f) == b.takenAt)) {
        f.renameSync('${f.path}.undone-$stamp');
      }
    }
    log.add('undo: done');
  }
}
