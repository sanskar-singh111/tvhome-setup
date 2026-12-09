// TV Monitor: what to ask the TV on each tick, how to read its answers, what follows from two answers in a row (CPU use,
// speeds), and the few actions the page offers. Plain Dart, no Flutter.
//
// Ported from TV Studio's MonitorData.swift, cut down to what any Android TV (Android 9 and later, any brand) gives
// without root and kept light: one shell command per tick, every read filtered on the TV so only a few lines cross the
// network, the slower reads less often, and a read the TV doesn't answer is dropped after two tries instead of being
// asked forever. Nothing here writes to a log: the controller logs counts and timings only, never an app's name.
import 'device_profile.dart' as profile show sections;
import 'installer.dart' show Installer, homeQuery;
import 'launcher_info.dart';
import 'playback_guard.dart';

/// The rows that come from one read each. A part the TV answers with nothing usable twice in a row is "not given": its
/// row is hidden with a one-line note and it isn't asked for again while the page is open.
enum MonitorPart {
  memory('Memory'),
  cpu('CPU'),
  uptime('Uptime'),
  onScreen('On screen now'),
  playback('Playing'),
  apps('Apps using memory'),
  storage('Storage'),
  wifi('Wi-Fi signal'),
  speed('Network speed'),
  temperature('Temperature'),
  launcher('Launcher version'),
  installed('Apps you installed'),
  cache('Clearing a cache'),
  screen('The TV\'s screen');

  const MonitorPart(this.label);
  final String label;
}

abstract final class MonitorPlan {
  /// Between the end of one read and the start of the next.
  static const interval = Duration(seconds: 3);

  /// A read that takes longer than this counts as no answer.
  static const timeout = Duration(seconds: 8);

  /// How many ticks apart the slower reads run: 6 s, 15 s, 1 min.
  static const mediaEvery = 2, slowEvery = 5, rareEvery = 20;

  /// Two answers without the part, and it isn't asked for again.
  static const triesBeforeHiding = 2;

  /// One shell command for tick [tick]; [skip] are the parts this TV doesn't give.
  static String command(int tick, {required LauncherInfo launcher, Set<MonitorPart> skip = const {}}) {
    bool want(MonitorPart p) => !skip.contains(p);
    final parts = <String>['echo @@proc; cat /proc/uptime /proc/meminfo /proc/stat /proc/net/dev 2>/dev/null'];
    if (want(MonitorPart.onScreen)) {
      parts.add("echo @@front; dumpsys window displays 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp'");
    }
    if (tick % mediaEvery == 0 && want(MonitorPart.playback)) {
      parts.add(
        "echo @@media; dumpsys media_session 2>/dev/null | grep -E 'Sessions Stack|package=|state=PlaybackState'",
      );
      parts.add(
        "echo @@tvinput; dumpsys tv_input 2>&1 | sed -n \"/Can't find service/p; /sessionStateMap/,/mCallbacks/p\"",
      );
    }
    if (tick % slowEvery == 0) {
      // Only app processes (their user is u0_a..), so a few dozen short lines.
      if (want(MonitorPart.apps)) parts.add("echo @@ps; ps -A -o RSS,USER,NAME 2>/dev/null | grep -E ' u[0-9]+_a'");
      if (want(MonitorPart.storage)) parts.add('echo @@df; df /data 2>/dev/null | tail -n 1');
      if (want(MonitorPart.wifi)) parts.add('echo @@wifi; $wifiCommand');
    }
    if (tick % rareEvery == 0 && want(MonitorPart.temperature)) {
      parts.add('echo @@temp; cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null | head -n 8');
    }
    if (tick == 0) {
      if (want(MonitorPart.launcher)) {
        parts.add('echo @@launcher; dumpsys package ${launcher.package} 2>/dev/null | grep -m 1 versionName');
      }
      parts.add('echo @@home; $homeQuery 2>/dev/null | tail -n 1');
      parts.add('echo @@installed; pm list packages -3 2>/dev/null');
      parts.add('echo @@cacheprobe; $cacheProbe');
    }
    parts.add('echo @@end');
    return parts.join('; ');
  }

  /// The signal, and whether the TV is on a cable. `cmd wifi status` from Android 11, `dumpsys wifi`'s one line before;
  /// grep keeps only the line with the number, never the network's name.
  static const wifiCommand =
      "{ cmd wifi status 2>/dev/null | grep -m 1 -o -E 'RSSI: -?[0-9]+' || "
      "dumpsys wifi 2>/dev/null | grep -m 1 'mWifiInfo' | grep -o -E 'RSSI: -?[0-9]+'; }; "
      'echo eth=\$(cat /sys/class/net/eth0/operstate 2>/dev/null)';

  /// Which way an app's cache can be cleared here: Android 14's `pm clear --cache-only` (only when its own help lists
  /// the option, since an older pm would read the option as nothing and clear the whole app), and the cache folder an
  /// app keeps in shared storage.
  static const cacheProbe =
      'echo sdk=\$(getprop ro.build.version.sdk); '
      "echo cacheonly=\$(cmd package help 2>/dev/null | grep -c 'clear .*--cache-only'); "
      'ls /sdcard/Android/data >/dev/null 2>&1 && echo shared=yes';
}

/// One answer from the TV, as it came.
class MonitorReading {
  MonitorReading(String text) : sections = profile.sections(text) {
    _readProc(sections['proc'] ?? '');
  }

  final Map<String, String> sections;
  double? uptime;
  final meminfo = <String, int>{};
  int? cpuTotal, cpuIdle;
  int? received, sent;

  /// The answer arrived whole: the end marker is there.
  bool get complete => sections.containsKey('end');

  void _readProc(String text) {
    var first = true;
    for (final line in text.split('\n')) {
      final l = line.trim();
      if (l.isEmpty) continue;
      final f = l.split(RegExp(r'\s+'));
      if (first) {
        first = false;
        final up = double.tryParse(f.first);
        if (up != null && f.length == 2) {
          uptime = up;
          continue;
        }
      }
      if (f.first == 'cpu') {
        final n = f.skip(1).map(int.tryParse).whereType<int>().toList();
        if (n.length < 5) continue;
        cpuTotal = n.fold<int>(0, (a, b) => a + b);
        cpuIdle = n[3] + n[4];
      } else if (f.first.endsWith(':') && f.length >= 3 && f[2] == 'kB') {
        final v = int.tryParse(f[1]);
        if (v != null) meminfo[f.first.substring(0, f.first.length - 1)] = v;
      } else if (l.contains(':')) {
        // wlan0: rx bytes, seven more, tx bytes. The Wi-Fi and wired cards only.
        final i = l.indexOf(':');
        final iface = l.substring(0, i).trim();
        if (!iface.startsWith('wlan') && !iface.startsWith('eth')) continue;
        final n = l.substring(i + 1).trim().split(RegExp(r'\s+')).map(int.tryParse).toList();
        if (n.length < 9 || n[0] == null || n[8] == null) continue;
        received = (received ?? 0) + n[0]!;
        sent = (sent ?? 0) + n[8]!;
      }
    }
  }
}

class MemoryUse {
  const MemoryUse({required this.usedMB, required this.freeMB, required this.totalMB});
  final double usedMB, freeMB, totalMB;
}

class AppMemory {
  const AppMemory(this.package, this.mb);
  final String package;
  final double mb;
}

/// How an app's cache can be cleared on this TV.
enum CacheWay { none, cacheOnly, sharedFolder }

/// What the page shows. Null is "not read yet" or, with the part in [hidden], "this TV doesn't give it".
class MonitorSnapshot {
  DateTime? at;
  MemoryUse? memory;
  double? cpu;
  double? uptime;
  String? front;
  bool frontKnown = false;
  Playback? playback;
  List<AppMemory> apps = const [];
  int? diskFreeKB, diskTotalKB;
  int? rssi;
  bool wired = false;
  double? downMbit, upMbit;
  double? temperature;
  String? launcherVersion;
  bool launcherKnown = false;
  String? home;
  Set<String>? installed;
  CacheWay cache = CacheWay.none;
  final hidden = <MonitorPart>{};
}

abstract final class MonitorParse {
  /// MemAvailable can't be trusted (one Xiaomi kernel says 162 GB on a 1.7 GB set): Android's own sum instead, free
  /// plus cache not mapped by an app, plus the slab's reclaimable part. Anything missing means no number.
  static MemoryUse? memory(Map<String, int> m) {
    final total = m['MemTotal'], free = m['MemFree'], buffers = m['Buffers'], cached = m['Cached'];
    final mapped = m['Mapped'], slab = m['SReclaimable'];
    if (total == null || total <= 0 || free == null || buffers == null || cached == null || mapped == null) {
      return null;
    }
    var available = free + buffers + cached + (slab ?? 0) - mapped;
    if (available < free) available = free;
    if (available > total) available = total;
    return MemoryUse(usedMB: (total - available) / 1024, freeMB: available / 1024, totalMB: total / 1024);
  }

  /// "RSS USER NAME" lines of app processes: memory per package, largest first. A process's name after ":" is one of
  /// the app's own processes, so it adds to the app.
  static List<AppMemory> apps(String text) {
    final kb = <String, int>{};
    for (final line in text.split('\n')) {
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length < 3) continue;
      final rss = int.tryParse(f[0]);
      if (rss == null || !RegExp(r'^u\d+_a\d+$').hasMatch(f[1])) continue;
      final pkg = f.last.split(':').first;
      if (!MonitorActions.safeName(pkg)) continue;
      kb[pkg] = (kb[pkg] ?? 0) + rss;
    }
    final out = [for (final e in kb.entries) AppMemory(e.key, e.value / 1024)];
    out.sort((a, b) => b.mb != a.mb ? b.mb.compareTo(a.mb) : a.package.compareTo(b.package));
    return out;
  }

  /// `df /data`'s last line: filesystem, 1K blocks, used, available.
  static ({int freeKB, int totalKB})? disk(String text) {
    final f = text.trim().split(RegExp(r'\s+'));
    if (f.length < 4) return null;
    final total = int.tryParse(f[1]), free = int.tryParse(f[3]);
    if (total == null || free == null || total <= 0) return null;
    return (freeKB: free, totalKB: total);
  }

  /// The signal in dBm, and whether a cable is plugged in. -127 is Android's "no signal yet".
  static ({int? rssi, bool wired}) wifi(String text) {
    final m = RegExp(r'RSSI: (-?\d+)').firstMatch(text);
    var rssi = m == null ? null : int.tryParse(m[1]!);
    if (rssi != null && (rssi <= -127 || rssi >= 0)) rssi = null;
    return (rssi: rssi, wired: RegExp(r'eth=up').hasMatch(text));
  }

  /// From thermal zones in millidegrees; only a value a chip can have (a zone that says 0 or -40 has no sensor).
  static double? temperature(String text) {
    for (final line in text.split('\n')) {
      final n = double.tryParse(line.trim());
      if (n == null) continue;
      final c = n > 1000 ? n / 1000 : n;
      if (c > 5 && c < 130) return c;
    }
    return null;
  }

  static String? versionName(String text) {
    final m = RegExp(r'versionName=(\S+)').firstMatch(text);
    return m?[1];
  }

  /// `cmd package resolve-activity --brief`'s last line, "package/activity", or null.
  static String? home(String text) {
    final l = text.trim().split('\n').last.trim();
    final i = l.indexOf('/');
    if (i <= 0) return null;
    final pkg = l.substring(0, i);
    return MonitorActions.safeName(pkg) ? pkg : null;
  }

  static Set<String> installed(String text) => {
    for (final l in text.split('\n'))
      if (l.trim().startsWith('package:') && MonitorActions.safeName(l.trim().substring(8))) l.trim().substring(8),
  };

  static CacheWay cacheWay(String text) {
    final sdk = int.tryParse(RegExp(r'sdk=(\d+)').firstMatch(text)?[1] ?? '') ?? 0;
    final cacheOnly = (int.tryParse(RegExp(r'cacheonly=(\d+)').firstMatch(text)?[1] ?? '') ?? 0) > 0;
    if (sdk >= 34 && cacheOnly) return CacheWay.cacheOnly;
    if (text.contains('shared=yes')) return CacheWay.sharedFolder;
    return CacheWay.none;
  }
}

/// Keeps the last answer, so two in a row become rates, and what the slower reads last said.
class MonitorTracker {
  MonitorTracker();

  MonitorReading? _last;
  String _asked = '';
  final _snapshot = MonitorSnapshot();
  final _misses = <MonitorPart, int>{};
  int _tick = 0;

  int get tick => _tick;
  MonitorSnapshot get snapshot => _snapshot;
  Set<MonitorPart> get hidden => _snapshot.hidden;

  /// A fresh connection: rates start again; the slower reads stay until read anew.
  void restart() {
    _last = null;
    _tick = 0;
  }

  /// Counts an answer that should have had [part]: two misses and it's hidden.
  void _seen(MonitorPart part, bool ok) {
    if (ok) {
      _misses.remove(part);
      return;
    }
    final n = (_misses[part] ?? 0) + 1;
    _misses[part] = n;
    if (n >= MonitorPlan.triesBeforeHiding) _snapshot.hidden.add(part);
  }

  /// The snapshot after [r], the answer to the last [nextCommand].
  MonitorSnapshot add(MonitorReading r, {required DateTime now}) {
    final s = _snapshot;
    final asked = _asked;
    bool askedFor(String section) => asked.contains('echo @@$section;');
    s.at = now;
    s.uptime = r.uptime;
    _seen(MonitorPart.uptime, r.uptime != null);
    s.memory = MonitorParse.memory(r.meminfo);
    _seen(MonitorPart.memory, s.memory != null);

    if (askedFor('front')) {
      final t = r.sections['front'];
      s.front = t == null ? null : Playback.parseFront(t);
      s.frontKnown = s.front != null;
      _seen(MonitorPart.onScreen, s.frontKnown);
    }
    if (askedFor('media')) {
      final media = Playback.parseMedia(r.sections['media'] ?? '');
      final sessions = Playback.parseTvSessions(r.sections['tvinput'] ?? '');
      s.playback = media == null
          ? null
          : Playback(front: s.front, media: media.$1, mediaPackage: media.$2, tvSessions: sessions);
      _seen(MonitorPart.playback, media != null);
    } else if (s.playback != null) {
      final p = s.playback!;
      s.playback = Playback(front: s.front, media: p.media, mediaPackage: p.mediaPackage, tvSessions: p.tvSessions);
    }
    if (askedFor('ps')) {
      s.apps = MonitorParse.apps(r.sections['ps'] ?? '');
      _seen(MonitorPart.apps, s.apps.isNotEmpty);
    }
    if (askedFor('df')) {
      final d = MonitorParse.disk(r.sections['df'] ?? '');
      s.diskFreeKB = d?.freeKB;
      s.diskTotalKB = d?.totalKB;
      _seen(MonitorPart.storage, d != null);
    }
    if (askedFor('wifi')) {
      final w = MonitorParse.wifi(r.sections['wifi'] ?? '');
      s.rssi = w.rssi;
      s.wired = w.wired;
      // On a cable there's no Wi-Fi to measure: that isn't a failure.
      _seen(MonitorPart.wifi, w.rssi != null || w.wired);
    }
    if (askedFor('temp')) {
      s.temperature = MonitorParse.temperature(r.sections['temp'] ?? '');
      // One try: a TV without a readable sensor doesn't grow one.
      if (s.temperature == null) s.hidden.add(MonitorPart.temperature);
    }
    if (askedFor('launcher')) {
      s.launcherVersion = MonitorParse.versionName(r.sections['launcher'] ?? '');
      s.launcherKnown = r.sections.containsKey('launcher');
    }
    if (askedFor('home')) s.home = MonitorParse.home(r.sections['home'] ?? '');
    if (askedFor('installed')) {
      final t = r.sections['installed'];
      s.installed = t == null ? null : MonitorParse.installed(t);
    }
    if (askedFor('cacheprobe')) {
      s.cache = MonitorParse.cacheWay(r.sections['cacheprobe'] ?? '');
      if (s.cache == CacheWay.none) s.hidden.add(MonitorPart.cache);
    }

    // CPU: the share of all cores, so 100 % is every core busy.
    s.cpu = null;
    final last = _last;
    if (last != null) {
      final t0 = last.cpuTotal, i0 = last.cpuIdle, t1 = r.cpuTotal, i1 = r.cpuIdle;
      if (t0 != null && i0 != null && t1 != null && i1 != null && t1 > t0 && i1 >= i0) {
        s.cpu = (100 * (1 - (i1 - i0) / (t1 - t0))).clamp(0, 100).toDouble();
      }
      // Speeds. A counter that went back means a new interface or a wrapped number: not this time.
      final u0 = last.uptime, u1 = r.uptime;
      s.downMbit = s.upMbit = null;
      if (u0 != null && u1 != null && u1 > u0) {
        final secs = u1 - u0;
        if (last.received != null && r.received != null && r.received! >= last.received!) {
          s.downMbit = (r.received! - last.received!) * 8 / 1e6 / secs;
        }
        if (last.sent != null && r.sent != null && r.sent! >= last.sent!) {
          s.upMbit = (r.sent! - last.sent!) * 8 / 1e6 / secs;
        }
      }
      _seen(MonitorPart.cpu, s.cpu != null);
      _seen(MonitorPart.speed, s.downMbit != null);
    }
    _last = r;
    _tick++;
    return s;
  }

  /// The command for the next tick.
  String nextCommand(LauncherInfo launcher) => _asked = MonitorPlan.command(_tick, launcher: launcher, skip: hidden);
}

/// The page's only changes to the TV. Each one is for an app the person installed themselves (`pm list packages -3`),
/// never the system's parts, Google's or Xiaomi's own, and never this app's launcher (Restart Home is its own action),
/// and runs only after the playback check, read again right before.
abstract final class MonitorActions {
  /// Never offered, whatever else is true of them.
  static const core = {
    'system_server', 'android', 'com.google.android.gms', 'com.google.android.gsf', 'com.google.android.gsf.login',
    'com.google.android.tvlauncher', 'com.google.android.apps.tv.launcherx', 'com.google.android.katniss',
    'com.google.android.backdrop', 'com.google.android.tts', 'com.google.android.webview',
    'com.google.android.tungsten.setupwraith', 'com.google.android.tv.remote.service',
    'com.google.android.apps.mediashell', 'com.google.android.marvin.talkback', 'com.google.android.leanbacklauncher',
    'com.android.vending', 'com.mitv.tvhome', //
  };

  /// Whole families: Android's own, Google's system parts, the boards' (MediaTek, MStar, CVTE, Realtek, Amlogic) and
  /// Xiaomi's (PatchWall, its services and its media apps) and Sony's TV parts. Fire TV's own apps are system apps, so
  /// the installed-apps rule already leaves them out.
  static const corePrefixes = [
    'android.', 'com.android.', 'com.google.android.ext.', 'com.google.android.inputmethod',
    'com.google.android.leanbackime', 'com.google.android.permissioncontroller', 'com.google.android.packageinstaller',
    'com.google.android.overlay', 'com.google.android.modulemetadata', 'com.google.android.tv',
    'com.google.android.gms', 'com.google.android.apps.tv.', 'com.google.android.tvrecommendations',
    'com.mediatek.', 'com.mstar.', 'com.cvte.', 'com.realtek.', 'com.amlogic.', 'com.droidlogic.',
    'com.xiaomi.', 'com.mitv.', 'com.miui.', 'com.mi.', 'com.duokan.', 'com.sony.dtv.', //
  ];

  static bool isCore(String package) => core.contains(package) || corePrefixes.any(package.startsWith);

  /// A name that can go in a shell command as it stands. It comes from the TV, so it's checked all the same.
  static bool safeName(String package) =>
      package.length < 200 && RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$').hasMatch(package);

  /// Stop and Clear cache: only an app the person installed (the TV lists it with `pm list packages -3`), never a core
  /// part, and never a launcher of this app's family. Unknown until the TV has listed its apps.
  static bool canAct(String package, {required Set<String>? installed, required LauncherInfo launcher}) =>
      installed != null &&
      safeName(package) &&
      installed.contains(package) &&
      !isCore(package) &&
      package != launcher.package &&
      !LauncherInfo.others.contains(package);

  /// Right before an action: what's in front, what's playing, the memory, as they are now.
  static const before = '${Playback.command}; echo @@proc; cat /proc/uptime /proc/meminfo; echo @@end';
  static const after = 'echo @@proc; cat /proc/uptime /proc/meminfo; echo @@end';

  static String forceStop(String package) {
    assert(safeName(package));
    return 'am force-stop $package';
  }

  /// The shared-storage cache folder: its size before, then its contents removed (the folder stays, as Android leaves
  /// it), then its size after. Android 14's way clears the app's own cache as Settings does.
  static String sharedCacheDir(String package) => '/sdcard/Android/data/$package/cache';
  static String cacheSize(String package) => 'du -sk ${sharedCacheDir(package)} 2>/dev/null | tail -n 1';
  static String clearCache(String package, CacheWay way) {
    assert(safeName(package));
    return switch (way) {
      CacheWay.cacheOnly => 'pm clear --cache-only $package',
      CacheWay.sharedFolder => 'find ${sharedCacheDir(package)} -mindepth 1 -delete >/dev/null 2>&1; echo done',
      CacheWay.none => throw StateError('no way to clear a cache here'),
    };
  }

  /// Restart Home: only this app's launcher, only while it is Home and in front, through the installer's restart (which
  /// puts its Home key helper back on, as a force-stop switches accessibility services off).
  static String restartHome(LauncherInfo launcher) => Installer.restartCommand(launcher.package, launcher.component);

  /// Why Restart Home isn't offered now, or null when it is.
  static String? restartHomeBlock(MonitorSnapshot s, LauncherInfo launcher) {
    if (s.home != launcher.package) return 'Home on this TV isn\'t this app\'s launcher.';
    if (!s.frontKnown) return 'The TV didn\'t say what\'s on screen.';
    if (s.front != launcher.package) return 'Go to Home on the TV first.';
    return null;
  }

  static double? freeMB(MonitorReading r) => MonitorParse.memory(r.meminfo)?.freeMB;
}
