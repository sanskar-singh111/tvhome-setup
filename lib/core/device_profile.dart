// What kind of TV this is, and what the app may do on it.
//
// One read-only command gathers everything; the parse is pure so it can be tested on dumps from real TVs.
import 'launcher_info.dart';

class DeviceInfo {
  const DeviceInfo({
    required this.manufacturer,
    required this.brand,
    required this.model,
    required this.device,
    required this.android,
    required this.sdk,
    required this.fingerprint,
    required this.homeComponent,
    required this.homeClaimants,
    required this.installedLauncherVersion,
    required this.packages,
    this.tvApps = const [],
    this.timeFormat,
    this.passthroughInputs,
  });

  final String manufacturer, brand, model, device, android, fingerprint;
  final int sdk;

  /// Who owns Home now, as package/activity; "android/..." is Android's chooser; empty when the TV didn't say.
  final String homeComponent;
  final Set<String> homeClaimants;

  /// Our launcher's versionName if it's already on the TV.
  final String? installedLauncherVersion;
  final Set<String> packages;

  /// Packages with a TV launcher entry (LEANBACK_LAUNCHER), in the TV's order: the apps a TV Home screen lists.
  final List<String> tvApps;

  /// The TV's own 12 or 24-hour setting (system time_12_24), which the launcher's clocks follow: '12', '24', or null
  /// when it isn't set (the TV then goes by its language).
  final String? timeFormat;

  /// The TV's HDMI and other passthrough inputs that aren't hidden in its settings, by input id; null when the TV
  /// wasn't asked (an older dump).
  final Set<String>? passthroughInputs;

  /// What a saved TV keeps of this, so the editor can open before the TV answers (saved_tvs.dart): of the packages,
  /// only those this app tells TVs apart by, never the list of everything installed.
  Map<String, Object?> toSaved() => {
    'manufacturer': manufacturer,
    'brand': brand,
    'model': model,
    'device': device,
    'android': android,
    'sdk': sdk,
    'fingerprint': fingerprint,
    'home': homeComponent,
    'claimants': homeClaimants.toList(),
    'launcher': installedLauncherVersion,
    'packages': packages.intersection(_kept).toList(),
    'apps': tvApps,
    'time': timeFormat,
    'inputs': passthroughInputs?.toList(),
  };

  static const _kept = {
    'com.amazon.tv.launcher',
    'com.google.android.apps.tv.launcherx',
    'com.skyworth.tv',
    defaultLiveTv,
    ...LauncherInfo.others,
  };

  /// Throws when [m] isn't what [toSaved] made.
  factory DeviceInfo.fromSaved(Map<String, Object?> m) {
    Set<String> set(Object? v) => {...(v as List).cast<String>()};
    return DeviceInfo(
      manufacturer: m['manufacturer'] as String,
      brand: m['brand'] as String,
      model: m['model'] as String,
      device: m['device'] as String,
      android: m['android'] as String,
      sdk: m['sdk'] as int,
      fingerprint: m['fingerprint'] as String,
      homeComponent: m['home'] as String,
      homeClaimants: set(m['claimants']),
      installedLauncherVersion: m['launcher'] as String?,
      packages: set(m['packages']),
      tvApps: set(m['apps']).toList(),
      timeFormat: m['time'] as String?,
      passthroughInputs: m['inputs'] == null ? null : set(m['inputs']),
    );
  }

  /// Whether the launcher shows its Inputs pill on this TV with [config] (MainActivity.updateInputsButton): a Live TV
  /// app it can open, a source panel or Coocaa's source list set in the theme, or a passthrough input that isn't
  /// hidden. True when the TV wasn't asked, as the launcher's own default is to look.
  bool hasInputs(Map<String, Object?> config) {
    final inputs = passthroughInputs;
    if (inputs == null) return true;
    String text(String k, String fallback) => config[k] is String ? (config[k] as String).trim() : fallback;
    final live = text('live_tv_package', defaultLiveTv);
    if (live.isNotEmpty &&
        (tvApps.contains(live) || (text('live_tv_action', '').isNotEmpty && packages.contains(live)))) {
      return true;
    }
    if (text('source_panel_service', '').isNotEmpty) return true;
    if (config['coocaa_sources'] == true && packages.contains('com.skyworth.tv')) return true;
    return inputs.isNotEmpty;
  }

  /// The launcher's live_tv_package when a theme doesn't set one (res/values/config.xml).
  static const defaultLiveTv = 'com.mediatek.wwtv.tvcenter';

  String get homePackage => homeComponent.split('/').first;

  /// "Xiaomi MiTV-MOOQ3", without saying the brand twice.
  String get displayName {
    final b = _title(brand.isNotEmpty ? brand : manufacturer);
    return model.toLowerCase().startsWith(b.toLowerCase()) ? model : '$b $model';
  }

  /// The firmware line: model plus the start of the build fingerprint, which is what a debloat list will be matched on.
  String get firmwareLine {
    final parts = fingerprint.split('/');
    return parts.length > 3 ? parts.take(3).join('/') : fingerprint;
  }

  static String _title(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// The single command [parse] reads. Read-only.
  static String command(String launcherPackage) => [
    'echo @@props',
    for (final p in [
      'ro.product.manufacturer',
      'ro.product.brand',
      'ro.product.model',
      'ro.product.device',
      'ro.build.version.release',
      'ro.build.version.sdk',
      'ro.build.fingerprint',
    ])
      'echo "$p=\$(getprop $p)"',
    'echo @@home',
    'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -n 1',
    'echo @@claimants',
    'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME',
    'echo @@launcher',
    'dumpsys package $launcherPackage | grep -m1 versionName',
    'echo @@packages',
    'pm list packages',
    'echo @@apps',
    'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER',
    'echo @@time',
    'settings get system time_12_24',
    // Passthrough inputs have ids ending in /HW<n> (the TV's own ports) or /HDMI<n> (devices behind them).
    'echo @@inputs',
    "dumpsys tv_input | grep -oE '[A-Za-z0-9_.\$]+/[A-Za-z0-9_.\$]+/(HW|HDMI)[0-9]+' | sort -u",
    'echo @@hidden',
    'settings get secure tv_input_hidden_inputs',
  ].join('; ');

  static DeviceInfo parse(String out) {
    final s = sections(out);
    final props = <String, String>{};
    for (final line in (s['props'] ?? '').split('\n')) {
      final i = line.indexOf('=');
      if (i > 0) props[line.substring(0, i).trim()] = line.substring(i + 1).trim();
    }
    final claimants = RegExp(r'([A-Za-z0-9_.]+)/').allMatches(s['claimants'] ?? '').map((m) => m[1]!).toSet();
    final version = RegExp(r'versionName=(\S+)').firstMatch(s['launcher'] ?? '')?[1];
    final packages = (s['packages'] ?? '')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.startsWith('package:'))
        .map((l) => l.substring(8))
        .toSet();
    final home = (s['home'] ?? '').trim().split('\n').last.trim();
    final apps = <String>{
      for (final m in RegExp(r'^\s*([A-Za-z0-9_.]+)/', multiLine: true).allMatches(s['apps'] ?? '')) m[1]!,
    };
    return DeviceInfo(
      manufacturer: props['ro.product.manufacturer'] ?? '',
      brand: props['ro.product.brand'] ?? '',
      model: props['ro.product.model'] ?? '',
      device: props['ro.product.device'] ?? '',
      android: props['ro.build.version.release'] ?? '',
      sdk: int.tryParse(props['ro.build.version.sdk'] ?? '') ?? 0,
      fingerprint: props['ro.build.fingerprint'] ?? '',
      homeComponent: home.contains('/') ? home : '',
      homeClaimants: claimants,
      installedLauncherVersion: version,
      packages: packages,
      tvApps: apps.toList(),
      timeFormat: timeFormatOf(s['time']),
      passthroughInputs: s.containsKey('inputs') ? inputsOf(s['inputs']!, s['hidden']) : null,
    );
  }

  /// Input ids from the @@inputs section, less those in Settings.Secure tv_input_hidden_inputs (ids joined by ':',
  /// each Uri-encoded, as TvInputInfo.TvInputSettings writes them).
  static Set<String> inputsOf(String listed, String? hiddenSetting) {
    final hidden = <String>{
      for (final h in (hiddenSetting ?? '').trim().split(':'))
        if (h.isNotEmpty && h != 'null') Uri.decodeComponent(h),
    };
    return {
      for (final l in listed.split('\n'))
        if (l.trim().isNotEmpty && !hidden.contains(l.trim())) l.trim(),
    };
  }

  /// '12' or '24' from `settings get system time_12_24`; anything else (null, unset) is null.
  static String? timeFormatOf(String? out) {
    final v = (out ?? '').trim();
    return v == '12' || v == '24' ? v : null;
  }
}

/// A remote button the launcher's idle_key can listen for: its name on the remote and the scancode it sends.
typedef RemoteButton = ({String name, int scancode});

/// Splits "echo @@name" sections from one command's output.
Map<String, String> sections(String out) {
  final result = <String, String>{};
  String? name;
  final buf = StringBuffer();
  for (final line in out.replaceAll('\r', '').split('\n')) {
    if (line.startsWith('@@')) {
      if (name != null) result[name] = buf.toString();
      name = line.substring(2).trim();
      buf.clear();
    } else if (name != null) {
      buf.writeln(line);
    }
  }
  if (name != null) result[name] = buf.toString();
  return result;
}

enum Support { yes, limited, no }

class Capability {
  const Capability(this.support, this.title, this.detail);
  final Support support;
  final String title;
  final String detail;
}

/// What the app will and won't do on this TV. Phase 1 never removes or disables apps; that's Phase 1.5, and only on
/// models whose lists were checked through a reboot.
class DeviceProfile {
  DeviceProfile(this.info, this.launcher);
  final DeviceInfo info;
  final LauncherInfo launcher;

  static const knownStockLaunchers = {
    'com.google.android.tvlauncher',
    'com.google.android.apps.tv.launcherx',
    'com.google.android.leanbacklauncher',
    'com.mitv.tvhome',
  };
  static const googleTvSetup = 'com.google.android.tungsten.setupwraith';

  /// What people call a Home app, instead of its package name.
  static String homeName(String? package) => switch (package) {
    'com.google.android.tvlauncher' || 'com.google.android.leanbacklauncher' => 'the Android TV Home screen',
    'com.google.android.apps.tv.launcherx' => 'the Google TV Home screen',
    'com.mitv.tvhome' => 'PatchWall',
    'com.gathin.tvhome' => 'your current launcher',
    _ => 'the TV\'s own Home screen',
  };

  bool get tooOld => info.sdk < launcher.minSdk;
  bool get fireTv => info.manufacturer.toLowerCase() == 'amazon' || info.packages.contains('com.amazon.tv.launcher');
  bool get googleTv => info.packages.contains('com.google.android.apps.tv.launcherx');
  bool get alreadyHome => info.homePackage == launcher.package;

  /// Home belongs to another launcher of the same family (com.gathin.tvhome). It's kept as it is, never switched off
  /// or removed; the new launcher only becomes Home in its place, and Undo everything makes it Home again.
  String? get previousLauncher => LauncherInfo.others.contains(info.homePackage) ? info.homePackage : null;

  /// Other launchers of the family installed on the TV, Home or not.
  Set<String> get otherLaunchersInstalled => info.packages.intersection(LauncherInfo.others);

  /// The stock launcher we hand Home over from, or null if Home is something we don't know.
  String? get stockLauncher {
    if (knownStockLaunchers.contains(info.homePackage)) return info.homePackage;
    if (info.homePackage == 'android') {
      final known = info.homeClaimants.intersection(knownStockLaunchers);
      if (known.length == 1) return known.first;
    }
    return null;
  }

  /// The debugging settings to turn off again when done, as this TV names them in Developer options (README, "Turning
  /// on debugging on the TV"): ADB debugging on Fire TV; USB and Wireless debugging when the TV was paired over
  /// Wireless debugging ([wireless], Google TV on Android 12+); USB and Network debugging on Xiaomi; USB debugging,
  /// and Network debugging where it's there, on TCL; USB debugging elsewhere.
  String debuggingToTurnOff({required bool wireless}) {
    if (fireTv) return 'ADB debugging';
    if (wireless) return 'USB debugging and Wireless debugging';
    if (wantsHomeKeyService) return 'USB debugging and Network debugging';
    if ('${info.brand} ${info.manufacturer}'.toLowerCase().contains('tcl')) {
      return 'USB debugging, and Network debugging if your TV has it';
    }
    return 'USB debugging';
  }

  /// Xiaomi remotes send "all apps" for Home on several sets; the launcher's HomeKeyService turns it back into Home.
  bool get wantsHomeKeyService {
    final b = '${info.brand} ${info.manufacturer}'.toLowerCase();
    return b.contains('xiaomi') || RegExp(r'\bmi\b').hasMatch(b) || b.contains('redmi');
  }

  /// The remote button that can show the screensaver with a few quick presses (the launcher's idle_key), on models whose
  /// remote was checked: the button's scancode is the kernel's, so it's per remote, and the launcher's Home key helper
  /// (HomeKeyService, which setup turns on for these remotes) is what listens. The Xiaomi MiTV-MOOQ3's PatchWall button
  /// sends KEY_APPSELECT, 580, and does nothing once PatchWall is no longer Home (themes/README.md). The Mi Box S sends
  /// the same scancode for its Apps button, but there the helper already turns it into Home, so it isn't offered.
  RemoteButton? get idleButton {
    if (!wantsHomeKeyService || launcherOnly) return null;
    return switch (info.model.trim().toLowerCase()) {
      'mitv-mooq3' => (name: 'PatchWall button', scancode: 580),
      _ => null,
    };
  }

  /// Fire TV keeps its own Home, so the launcher can be installed and opened but never becomes Home.
  bool get launcherOnly => fireTv || (stockLauncher == null && previousLauncher == null && !alreadyHome);

  bool get canInstall => !tooOld;

  List<Capability> get capabilities => [
    if (tooOld)
      Capability(Support.no, 'Launcher', 'This TV runs Android ${info.android}. The launcher needs Android 8 or newer.')
    else if (info.installedLauncherVersion case final v?)
      Capability(
        Support.yes,
        'Launcher',
        (compareVersions(v, launcher.versionName) ?? (v == launcher.versionName ? 0 : -1)) >= 0
            ? 'Already installed, version $v.'
            : 'Already installed, version $v. Setup updates it to version ${launcher.versionName}.',
      )
    else
      const Capability(Support.yes, 'Launcher', 'Can be installed.'),
    if (tooOld)
      const Capability(Support.no, 'Home button', 'Not possible without the launcher.')
    else if (fireTv)
      const Capability(
        Support.limited,
        'Home button',
        'Fire TV keeps its own Home. The launcher opens from the apps row instead.',
      )
    else if (alreadyHome)
      const Capability(Support.yes, 'Home button', 'Already opens this launcher.')
    else if (previousLauncher != null)
      const Capability(
        Support.yes,
        'Home button',
        'Will open the new launcher. Your current launcher stays on the TV as it is, and Undo everything makes it '
            'Home again.',
      )
    else if (stockLauncher == null)
      const Capability(
        Support.limited,
        'Home button',
        'Home belongs to an app this version does not know yet, so Home stays as it is. The launcher is still installed.',
      )
    else
      Capability(
        Support.yes,
        'Home button',
        'Will open the launcher. ${_cap(homeName(stockLauncher))} is switched off, not removed, and Undo everything '
            'turns it back on.${wantsHomeKeyService ? ' The remote\'s Home key also gets a small helper, which these remotes need.' : ''}',
      ),
    const Capability(Support.yes, 'Themes', 'Wallpaper, dock, clock, fonts, screensaver and weather can be changed.'),
    const Capability(Support.limited, 'Removing apps', 'Not in this version: no app on the TV is removed.'),
    if (googleTv)
      const Capability(
        Support.limited,
        'Google TV',
        'Google TV can take Home back after an update. If it does, run this app again.',
      ),
  ];
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
