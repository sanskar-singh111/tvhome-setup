// Every change the app makes to a TV, and how each one is undone.
//
// The order and the shell commands come from CleanYourTV's build-and-install.sh, theme_sync.py and recovery.py, which
// were worked out on real TVs; the comments there explain the odd ones. What's different here:
//  - one connection for everything (TvShell), no relay;
//  - the playback guard runs right before every step that changes something;
//  - Home is confirmed as ours before the stock launcher is switched off, and checked again by pressing Home.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'device_profile.dart';
import 'launcher_info.dart';
import 'playback_guard.dart';
import 'setup_log.dart';
import 'theme_pack.dart';
import 'tv_shell.dart';

class StepFailed implements Exception {
  StepFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Anything from the TV that ends up inside a command must look like a package name or a component, nothing more.
final packageRe = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$');
final componentRe = RegExp(r'^[A-Za-z_][\w.]*/[\w.$]+$');

const homeQuery = 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME';

/// How the TV was before the first change. The first record wins: a retry after a half-finished run must never save
/// the half-changed state as the original.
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

  static const remotePath = '/data/local/tmp/tvsetup-backup.json';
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
  );
}

/// One line in "Review changes" and in "Installing".
class PlannedChange {
  const PlannedChange(this.id, this.title, this.detail);
  final String id, title, detail;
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
  });

  final TvShell tv;
  final DeviceProfile profile;
  final LauncherInfo launcher;
  final Uint8List apk;
  final ThemePack? theme;
  final Directory backupFolder;
  final SetupLog log;

  DeviceInfo get info => profile.info;
  String get tvId => '${info.manufacturer}-${info.model}-${info.fingerprint}'.hashCode.toUnsigned(32).toRadixString(16);
  File get _localBackup => File('${backupFolder.path}/$tvId.json');

  bool get _sameVersion => info.installedLauncherVersion == launcher.versionName;

  /// Exactly what Make these changes will do, in order.
  List<PlannedChange> plan({Map<String, String>? remoteSums}) {
    final stock = profile.stockLauncher;
    final themeDelta = theme == null ? null : themePlan(theme!, remoteSums);
    return [
      const PlannedChange(
        'backup',
        'Save how the TV is set up now',
        'Kept on this computer and on the TV, so Undo everything can put it back.',
      ),
      PlannedChange(
        'install',
        info.installedLauncherVersion == null
            ? 'Install the launcher'
            : _sameVersion
            ? 'Check the launcher'
            : 'Update the launcher',
        info.installedLauncherVersion == null
            ? 'Version ${launcher.versionName}.'
            : _sameVersion
            ? 'Version ${launcher.versionName} is already on the TV.'
            : 'From ${info.installedLauncherVersion} to ${launcher.versionName}.',
      ),
      const PlannedChange(
        'grants',
        'Let the launcher read channels and the weather location',
        'Two permissions: the TV\'s channel list for the Inputs menu, and location for the weather.',
      ),
      if (!profile.launcherOnly && !profile.alreadyHome)
        PlannedChange(
          'home',
          'Make it the Home screen',
          '${_cap(DeviceProfile.homeName(stock))} is switched off, not removed. Undo everything turns it back on.',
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
    final onTv = await tv.run('cat ${Backup.remotePath} 2>/dev/null');
    if (onTv.trim().startsWith('{')) {
      log.add('backup: the TV already had a record from an earlier run; using that one');
      backupFolder.createSync(recursive: true);
      _localBackup.writeAsStringSync(onTv.trim());
      return Backup.fromJson(jsonDecode(onTv) as Map<String, dynamic>);
    }
    final stock = profile.stockLauncher;
    final out = await tv.run(
      [
        'echo @@a11y; settings get secure enabled_accessibility_services',
        'echo @@a11yon; settings get secure accessibility_enabled',
        for (final k in Backup.scaleKeys) 'echo @@$k; settings get global $k',
        if (stock != null) 'echo @@stock; pm list packages -d $stock',
      ].join('; '),
    );
    final s = sections(out);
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
    );
    final json = const JsonEncoder.withIndent('  ').convert(b.toJson());
    backupFolder.createSync(recursive: true);
    _localBackup.writeAsStringSync(json);
    // On the TV too, in a place that survives removing the launcher. Written only if no record is there yet.
    await tv.push(Uint8List.fromList(utf8.encode(json)), '${Backup.remotePath}.new');
    await tv.run(
      '[ -f ${Backup.remotePath} ] || mv ${Backup.remotePath}.new ${Backup.remotePath}; rm -f ${Backup.remotePath}.new',
    );
    log.add('backup: saved (home ${b.homeComponent}, stock ${b.stockLauncher}, a11y ${b.a11yServices})');
    return b;
  }

  Future<Backup?> readBackup() async {
    if (_localBackup.existsSync()) {
      return Backup.fromJson(jsonDecode(_localBackup.readAsStringSync()) as Map<String, dynamic>);
    }
    final onTv = await tv.run('cat ${Backup.remotePath} 2>/dev/null');
    return onTv.trim().startsWith('{') ? Backup.fromJson(jsonDecode(onTv) as Map<String, dynamic>) : null;
  }

  // ---- launcher ----

  Future<void> installLauncher() async {
    if (_sameVersion) {
      log.add('install: version ${launcher.versionName} already installed');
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
      throw StepFailed('The launcher was installed but did not start. Home was left as it was.');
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
  Future<void> takeHome() async {
    final stock = profile.stockLauncher;
    await tv.run('cmd package set-home-activity --user 0 ${launcher.component}');
    var now = await _home();
    log.add('home after set: $now');
    if (!now.startsWith('${launcher.package}/')) {
      throw StepFailed('The TV did not accept the launcher as Home. Nothing was switched off.');
    }
    if (stock != null && packageRe.hasMatch(stock)) {
      await tv.run('pm disable-user --user 0 $stock');
      await tv.run('cmd package set-home-activity --user 0 ${launcher.component}');
      now = await _home();
      log.add('home after switching off $stock: $now');
      if (!now.startsWith('${launcher.package}/')) {
        await _giveHomeBack(stock);
        throw StepFailed('Home moved to $now instead of the launcher, so $stock was turned back on.');
      }
    }
  }

  Future<void> _giveHomeBack(String stock) async {
    await tv.run('pm enable --user 0 $stock');
    await tv.run('cmd package set-home-activity --user 0 \$($homeQuery $stock | tail -n 1)');
    log.add('home given back: ${await _home()}');
  }

  /// Adds the service without dropping anyone else's; see build-and-install.sh's enable_service for the dance.
  Future<void> enableHomeKeyService() async {
    final svc = '${launcher.package}/.HomeKeyService';
    final out = await tv.run(
      'cmd appops set ${launcher.package} AUTO_START allow 2>/dev/null; '
      's=\$(settings get secure enabled_accessibility_services); case "\$s" in '
      '*HomeKeyService*) settings put secure enabled_accessibility_services \'\'; settings put secure accessibility_enabled 0; sleep 1; settings put secure enabled_accessibility_services "\$s" ;; '
      "null|'') settings put secure enabled_accessibility_services $svc ;; "
      '*) settings put secure enabled_accessibility_services "\$s:$svc" ;; esac; '
      'settings put secure accessibility_enabled 1; settings get secure enabled_accessibility_services',
    );
    log.add('home key helper: ${out.trim()}');
    if (!out.contains('HomeKeyService')) throw StepFailed('The TV did not turn the Home key helper on.');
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
    if (front != expect) throw StepFailed('Pressing Home opened ${front ?? 'something the TV did not name'}.');
  }

  // ---- theme, sent as a delta ----

  String _stage(String name) => '/data/local/tmp/tvsetup-theme-${name.replaceAll('/', '-')}';

  /// theme.sh's put(): through the launcher's ThemeProvider so the file belongs to the launcher, cp as the fallback.
  String _put(String name) {
    final dir = launcher.themeDir, uri = launcher.themeUri, s = _stage(name);
    return 'rm -f $dir/$name 2>/dev/null; { o=\$(content write --uri $uri/$name < $s 2>&1) && case "\$o" in '
        "*'Unsupported operation'*) false ;; esac; } || cp $s $dir/$name 2>/dev/null; rm -f $s";
  }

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

  Future<Map<String, String>?> remoteSums() async {
    final out = await tv.run(
      'cd ${launcher.themeDir} 2>/dev/null && echo LISTED && find . -type f 2>/dev/null | '
      'while read f; do md5sum "\$f"; done',
    );
    if (!out.contains('LISTED')) return null;
    final sums = <String, String>{};
    for (final line in out.split('\n')) {
      final m = RegExp(r'^([0-9a-f]{32})\s+\./(.+)$').firstMatch(line.trim());
      if (m != null) sums[m[2]!] = m[1]!;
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
          if (managed(name) && !local.containsKey(name)) name,
    ];
    return (send: send, delete: delete, sendBytes: send.fold(0, (a, n) => a + t.files[n]!.length));
  }

  static String restartCommand(String pkg) =>
      'a=\$(settings get secure enabled_accessibility_services); am force-stop $pkg; case "\$($homeQuery | tail -n 1)" in '
      '$pkg/*) am start -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null ;; *) am start -n '
      '$pkg/.MainActivity >/dev/null ;; esac; case "\$a" in *$pkg*) sleep 1; settings put secure '
      'enabled_accessibility_services "\$a"; settings put secure accessibility_enabled 1; sleep 1; settings put '
      "secure enabled_accessibility_services ''; settings put secure accessibility_enabled 0; sleep 1; settings put "
      'secure enabled_accessibility_services "\$a"; settings put secure accessibility_enabled 1 ;; esac';

  Future<void> applyTheme(ThemePack t) async {
    final problems = t.check();
    if (problems.isNotEmpty) throw StepFailed('This theme can\'t be used: ${problems.first}');
    final remote = await remoteSums();
    final p = themePlan(t, remote);
    log.add(
      'theme ${t.manifest.id}: send ${p.send}, delete ${p.delete}${remote == null ? ' (folder not readable, sending all)' : ''}',
    );
    await tv.run('mkdir -p ${launcher.themeDir} 2>/dev/null; true');
    for (final name in p.send) {
      final folder = name.contains('/') ? name.substring(0, name.indexOf('/')) : null;
      if (folder != null) await tv.run('mkdir -p ${launcher.themeDir}/$folder 2>/dev/null; true');
      await tv.push(t.files[name]!, _stage(name));
      await tv.run(_put(name));
    }
    if (p.delete.isNotEmpty) await _deleteAll(p.delete);
    // A new revision tells the launcher to drop on-TV layout choices, even when config.json didn't change.
    final rev = List.generate(16, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    await tv.push(Uint8List.fromList(utf8.encode(rev)), _stage('theme_revision'));
    await tv.run(_put('theme_revision'));
    final after = await remoteSums();
    if (after != null) {
      final wrong = [
        for (final n in p.send)
          if (after[n] != t.sums[n]) n,
      ];
      if (wrong.isNotEmpty) throw StepFailed('These theme files did not arrive intact: ${wrong.join(', ')}.');
    }
    await tv.run(restartCommand(launcher.package), timeout: const Duration(seconds: 40));
  }

  // ---- Undo everything ----

  /// What Undo everything will do, for its dialog.
  List<String> undoPlan(Backup b, {required bool removeLauncher}) => [
    if (b.stockLauncher != null) 'Turn ${DeviceProfile.homeName(b.stockLauncher)} back on and make it Home again.',
    'Put the accessibility settings back as they were.',
    if (b.launcherVersionBefore != null)
      'Keep the launcher, which was on the TV before this app. Its theme stays as this app left it.'
    else if (removeLauncher)
      'Remove the launcher and its theme.'
    else
      'Take back the permissions the launcher was given.',
    if (b.stockLauncher != null) 'Check that Home opens the TV\'s own Home screen.',
  ];

  /// Whether the "Also remove the launcher" choice means anything on this TV.
  static bool canRemoveLauncher(Backup b) => b.launcherVersionBefore == null;

  Future<void> undoEverything({required bool removeLauncher}) async {
    await guard('undo');
    final b = await readBackup();
    if (b == null) throw StepFailed('No backup was found for this TV, so there is nothing to put back.');
    log.add('undo: from the backup taken ${b.takenAt.toUtc().toIso8601String()}');
    final stock = b.stockLauncher;
    if (stock != null && packageRe.hasMatch(stock)) {
      if (b.stockEnabled) await tv.run('pm enable --user 0 $stock');
      final home = componentRe.hasMatch(b.homeComponent) && b.homeComponent.startsWith('$stock/')
          ? b.homeComponent
          : '\$($homeQuery $stock | tail -n 1)';
      await tv.run('cmd package set-home-activity --user 0 $home');
    }
    String quoted(String v) => "'${v.replaceAll("'", "'\\''")}'";
    await tv.run(
      [
        b.a11yServices == 'null' || b.a11yServices.isEmpty
            ? 'settings delete secure enabled_accessibility_services'
            : 'settings put secure enabled_accessibility_services ${quoted(b.a11yServices)}',
        if (RegExp(r'^[01]$').hasMatch(b.a11yEnabled)) 'settings put secure accessibility_enabled ${b.a11yEnabled}',
        for (final e in b.scales.entries)
          if (RegExp(r'^-?\d+(\.\d+)?$').hasMatch(e.value)) 'settings put global ${e.key} ${e.value}',
      ].join('; '),
    );
    if (removeLauncher && b.launcherVersionBefore == null) {
      log.add('undo: uninstall ${(await tv.run('pm uninstall ${launcher.package}')).trim()}');
    } else {
      await tv.run(
        'pm revoke ${launcher.package} android.permission.READ_TV_LISTINGS 2>/dev/null; '
        'pm revoke ${launcher.package} android.permission.ACCESS_FINE_LOCATION 2>/dev/null; true',
      );
    }
    if (stock != null) await homeCheck(expect: stock);
    await tv.run('rm -f ${Backup.remotePath}');
    if (_localBackup.existsSync())
      _localBackup.renameSync('${_localBackup.path}.undone-${DateTime.now().millisecondsSinceEpoch}');
    log.add('undo: done');
  }
}
