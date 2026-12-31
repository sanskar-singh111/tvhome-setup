// Night light on the TV (launcher 2.12; the preview, 2.13): a warmer picture in the evening, off unless it's turned on here.
//
// The launcher does the work and keeps the schedule; this app only writes night_light.json (taken up at once, no
// restart), and reads how it's going. On Xiaomi TVs the launcher lowers the picture's blue gain, for the picture mode
// being shown only, and first notes how each mode was: in its own storage and in the TV's settings under [NightNotes.key],
// which outlives the launcher. From those notes this app can put the colours back itself when the launcher was removed,
// switched off or stopped working (NightLight.java and NightColours.java in the fork are the other half).
import 'dart:convert';

import 'device_profile.dart' show sections;
import 'launcher_info.dart';

enum NightSchedule {
  off('off'),
  sun('sun'),
  custom('custom');

  const NightSchedule(this.key);
  final String key;
}

/// What night_light.json says.
class NightSettings {
  const NightSettings({
    this.schedule = NightSchedule.off,
    this.from = 22 * 60,
    this.to = 7 * 60,
    this.warmth = defaultWarmth,
    this.manualAt = 0,
    this.previewAt = 0,
    this.readyAt = 0,
    this.city = '',
    this.lat,
    this.lon,
  });

  static const file = 'night_light.json', stateFile = 'night_light_state.json';

  /// The warmth is the blue gain, where 1024 is a neutral picture: the lower, the warmer (NightPlan.java).
  static const warmest = 500, mildest = 900, defaultWarmth = 600;

  final NightSchedule schedule;

  /// Minutes after midnight, by the TV's clock.
  final int from, to;
  final int warmth;

  /// When "Turn on until tomorrow" was pressed, in milliseconds by the TV's clock; 0 when it wasn't.
  final int manualAt;

  /// When the warmth was last asked to be shown for a moment, in milliseconds by the TV's clock, or 0. The TV ends that
  /// by itself after 20 seconds (NightPlan.PREVIEW_MS), whatever becomes of this app.
  final int previewAt;

  /// When Preview on TV was turned on, likewise, or 0: the launcher watches the picture for the next ten minutes, so the
  /// first preview comes sooner. Nothing shows by that alone.
  final int readyAt;

  /// The place whose sunset and sunrise count: the Weather page's, with where it is.
  final String city;
  final double? lat, lon;

  /// Whether this ever turns it on.
  bool get asks => schedule != NightSchedule.off || manualAt > 0;

  NightSettings copyWith({
    NightSchedule? schedule,
    int? from,
    int? to,
    int? warmth,
    int? manualAt,
    int? previewAt,
    int? readyAt,
  }) => NightSettings(
    schedule: schedule ?? this.schedule,
    from: from ?? this.from,
    to: to ?? this.to,
    warmth: warmth ?? this.warmth,
    manualAt: manualAt ?? this.manualAt,
    previewAt: previewAt ?? this.previewAt,
    readyAt: readyAt ?? this.readyAt,
    city: city,
    lat: lat,
    lon: lon,
  );

  NightSettings at(String city, double? lat, double? lon) => NightSettings(
    schedule: schedule,
    from: from,
    to: to,
    warmth: warmth,
    manualAt: manualAt,
    previewAt: previewAt,
    readyAt: readyAt,
    city: city,
    // About a kilometre: plenty for a sunset.
    lat: lat == null ? null : (lat * 100).round() / 100,
    lon: lon == null ? null : (lon * 100).round() / 100,
  );

  Map<String, Object?> toJson() => {
    'schedule': schedule.key,
    'from': from,
    'to': to,
    'warmth': warmth,
    if (manualAt > 0) 'manual_at': manualAt,
    if (previewAt > 0) 'preview_at': previewAt,
    if (readyAt > 0) 'preview_ready': readyAt,
    if (city.isNotEmpty) 'city': city,
    'lat': ?lat,
    'lon': ?lon,
  };

  /// As the launcher reads it: a value that's missing or isn't one leaves the default.
  static NightSettings parse(String text) {
    Object? j;
    try {
      j = jsonDecode(text.trim());
    } on FormatException {
      j = null;
    }
    if (j is! Map) return const NightSettings();
    int n(String k, int or) => j is Map && j[k] is num ? (j[k] as num).toInt() : or;
    double? d(String k) => j is Map && j[k] is num ? (j[k] as num).toDouble() : null;
    final s = j['schedule'];
    return NightSettings(
      schedule: NightSchedule.values.firstWhere((v) => v.key == s, orElse: () => NightSchedule.off),
      from: n('from', 22 * 60) % 1440,
      to: n('to', 7 * 60) % 1440,
      warmth: n('warmth', defaultWarmth).clamp(warmest, mildest),
      manualAt: n('manual_at', 0),
      previewAt: n('preview_at', 0),
      readyAt: n('preview_ready', 0),
      city: j['city'] is String ? j['city'] as String : '',
      lat: d('lat'),
      lon: d('lon'),
    );
  }

  @override
  bool operator ==(Object other) => other is NightSettings && jsonEncode(other.toJson()) == jsonEncode(toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// The TV's picture settings as shown: the mode, its colour temperature (0 is the person's own, "User") and gains.
typedef Picture = ({int mode, int temp, int red, int green, int blue});

/// How one picture mode was before Night light touched it.
class NightNote {
  const NightNote(this.mode, this.temp, this.red, this.green, this.blue, this.user, this.flags);
  final int mode, temp, red, green, blue;

  /// The gains under "User" before Night light borrowed them; null while that isn't known.
  final ({int red, int green, int blue})? user;

  /// 1: someone chose other colours meanwhile, which are then the ones here. 2: being put back, or put back. 4: for the
  /// first few seconds, when a gain of [user] may still be on its way (only the launcher minds). 8: with 2, the launcher
  /// hasn't seen yet that the TV took it, so it may have to be done again.
  final int flags;
  bool get back => flags & 2 != 0 && flags & 8 == 0;

  /// Put back from here, with the TV answering.
  NightNote marked() => NightNote(mode, temp, red, green, blue, user, (flags | 2) & ~8);

  /// Whether [p], in this mode, is as it was, with nothing left to put back (NightColours.putBack and opened).
  bool settledIn(Picture p) {
    if (user == null) return p.temp == temp;
    final same = p.temp == temp && p.red == red && p.green == green && p.blue == blue;
    return same && (back || temp == 0);
  }

  @override
  String toString() {
    final u = user;
    return '$mode:$temp,$red,$green,$blue:${u == null ? '-' : '${u.red},${u.green},${u.blue}'}:$flags';
  }
}

/// The notes, one line as the launcher writes them: v1|mode:temp,r,g,b:user r,g,b or -:flags|...
abstract final class NightNotes {
  static const key = 'tvsetup_night_light';

  static Map<int, NightNote> parse(String? line) {
    final out = <int, NightNote>{};
    final s = (line ?? '').trim();
    if (!s.startsWith('v1|')) return out;
    final form = RegExp(r'^(\d+):(\d+),(\d+),(\d+),(\d+):(?:-|(\d+),(\d+),(\d+)):(\d+)$');
    for (final part in s.substring(3).split('|')) {
      final m = form.firstMatch(part);
      if (m == null) continue;
      int n(int i) => int.parse(m[i]!);
      final note = NightNote(
        n(1),
        n(2),
        n(3),
        n(4),
        n(5),
        m[6] == null ? null : (red: n(6), green: n(7), blue: n(8)),
        n(9),
      );
      // Only what a TV of this kind can have: nothing else is ever written to one.
      final gains = [note.red, note.green, note.blue, ?note.user?.red, ?note.user?.green, ?note.user?.blue];
      if (note.temp > 3 || gains.any((g) => g < 500 || g > 1500)) continue;
      out[note.mode] = note;
    }
    return out;
  }

  static String format(Iterable<NightNote> notes) => notes.isEmpty ? '' : 'v1|${notes.join('|')}';

  /// The backup's copy with what the TV says now: the TV's note of a mode is the newer one; a mode it no longer notes
  /// keeps the copy.
  static String? merge(String? copy, Iterable<NightNote> now) {
    final all = {...parse(copy), for (final n in now) n.mode: n};
    return all.isEmpty ? null : format([for (final k in all.keys.toList()..sort()) all[k]!]);
  }
}

/// Why the colours aren't touched now, as NightVideo.java decides it: HDR or Dolby Vision, an HDMI input or Live TV, or
/// something the TV doesn't say. Null for an ordinary picture.
abstract final class NightVideo {
  static const command =
      "dumpsys -t 4 SurfaceFlinger 2>&1 | grep -iE 'dataspace|sideband|hdr metadata|DUMP TIMEOUT|Permission Denial'; "
      "echo @@tv; dumpsys -t 4 tv_input 2>&1 | sed -n \"/Can't find service/p; /DUMP TIMEOUT/p; "
      '/sessionStateMap/,/mCallbacks/p"; echo @@end';

  static final _hdr = RegExp(
    r'dataspace[=:]\s*[^\s,\]]*(?:PQ|HLG|2020|2100|DOLBY)|hdr metadata types=[1-9]',
    caseSensitive: false,
  );
  static final _sideband = RegExp(r'sideband(?: stream=(\S+))?', caseSensitive: false);

  /// A Mstar TV's list of what its display chip can do, there on every screen. It says nothing about a layer.
  static final _canSideband = RegExp(r'^[ \t]*SidebandStream[ \t]*$', multiLine: true);

  static String? skip(String text) {
    final tv = text.indexOf('@@tv'), end = text.indexOf('@@end');
    if (tv < 0 || end < tv) return 'unknown';
    final layers = text.substring(0, tv), inputs = text.substring(tv, end);
    if (_hdr.hasMatch(layers)) return 'hdr';
    if (inputs.contains('inputId:')) return 'input';
    final listed =
        inputs.contains('sessionStateMap') && inputs.contains('mCallbacks') || inputs.contains("Can't find service");
    if (!listed || text.contains('DUMP TIMEOUT') || layers.contains('Permission Denial')) return 'unknown';
    if (!layers.toLowerCase().contains('dataspace')) return 'unknown';
    for (final m in _sideband.allMatches(layers.replaceAll(_canSideband, ''))) {
      if (m[1] == null || !RegExp(r'^(0x0+|0|null|\(nil\))$').hasMatch(m[1]!)) return 'unknown';
    }
    return null;
  }

  /// [why] in words, after "because" or on its own.
  static String words(String why) => switch (why) {
    'hdr' => 'the TV is showing HDR or Dolby Vision',
    'input' => 'the TV is showing an HDMI input or Live TV',
    _ => 'the TV doesn\'t say what kind of video it\'s showing',
  };
}

/// Night light as the TV has it now.
class NightNow {
  NightNow({
    required this.settings,
    required this.hasSettings,
    required this.state,
    required this.manual,
    this.preview = false,
    required this.tint,
    required this.notes,
    required this.picture,
    required this.launcherVersion,
    required this.launcherOff,
    required this.running,
    required this.helperOn,
    required this.granted,
    required this.clock,
  });

  final NightSettings settings;
  final bool hasSettings;

  /// The launcher's own word for what it's doing (NightLight.say); empty before it ever ran.
  final String state;

  /// "Turn on until tomorrow" holds now.
  final bool manual;

  /// The picture is warm only because this app asked to see it.
  final bool preview;

  /// The launcher lays a tint over the screen now, instead of changing the TV's colours: on a TV without them
  /// ([picture] is null), or in a picture mode it was never tried in.
  final bool tint;
  final Map<int, NightNote> notes;

  /// Null on a TV without these settings.
  final Picture? picture;
  final String? launcherVersion;

  /// Switched off in the TV's app settings.
  final bool launcherOff;
  final bool running, helperOn;

  /// Of [permissions], those it has.
  final Set<String> granted;

  /// The TV's clock, in milliseconds; 0 when it didn't say.
  final int clock;

  /// Since this was read. Not a reading's own time: the TV's clock can be days off.
  final Stopwatch _age = Stopwatch()..start();

  /// The TV's clock by now, in milliseconds; 0 when it didn't say.
  int get clockNow => clock == 0 ? 0 : clock + _age.elapsedMilliseconds;

  /// Whether a change of warmth can go to the TV as it is, with nothing to look at or keep first: the launcher has all it
  /// needs, and how the picture mode being shown was is noted on the TV, or is in the backup's [copy] just as it is now.
  bool inHand(String? copy) {
    if (!lookedAfter || !inLauncher(launcherVersion)) return false;
    final p = picture;
    if (p == null) return tint && state == 'on';
    if (notes.containsKey(p.mode)) return true;
    final c = NightNotes.parse(copy)[p.mode];
    return c != null && c.temp == p.temp && c.red == p.red && c.green == p.green && c.blue == p.blue;
  }

  /// What it needs: to change the picture's settings, and to tell HDR and HDMI from an ordinary picture.
  static const permissions = ['android.permission.WRITE_SECURE_SETTINGS', 'android.permission.DUMP'];

  /// The launcher's service Night light runs in. It asks for no keys, unlike HomeKeyService.
  static const service = 'NightLightService';

  /// The first launcher whose Night light works on a real TV: 2.11's never came on there.
  static const since = '2.12';

  /// The first that can show the warmth for a moment.
  static const previewSince = '2.13';
  bool get canPreview => (compareVersions(launcherVersion, previewSince) ?? -1) >= 0;
  static bool inLauncher(String? version) => (compareVersions(version, since) ?? -1) >= 0;

  /// Whether the launcher is there to look after the colours itself.
  bool get lookedAfter =>
      launcherVersion != null &&
      !launcherOff &&
      running &&
      helperOn &&
      !const {'permission', 'refused', 'stuck', 'unsaved', 'unreadable'}.contains(state) &&
      granted.length == permissions.length;

  static String command(LauncherInfo l) {
    String read(String f) =>
        "cat '${l.themeDir}/$f' 2>/dev/null || content read --uri ${l.themeUri}/$f 2>/dev/null; echo";
    return [
      'echo @@clock; date +%s',
      'echo @@notes; settings get global ${NightNotes.key}',
      'echo @@picture; $pictureCommand',
      'echo @@settings; ${read(NightSettings.file)}',
      'echo @@state; ${read(NightSettings.stateFile)}',
      "echo @@package; dumpsys package ${l.package} | grep -E 'versionName=|${permissions.map((p) => '$p: granted=true').join('|')}'",
      'echo @@off; pm list packages -d ${l.package}',
      'echo @@pid; pidof ${l.package}',
      'echo @@helpers; settings get secure enabled_accessibility_services; settings get secure accessibility_enabled',
      'echo @@end',
    ].join('; ');
  }

  static const pictureCommand =
      'echo "p" \$(for k in mode color_temperature red_gain green_gain blue_gain; do settings get global picture_\$k; done)';

  static Picture? pictureIn(String text) {
    final m = RegExp(r'^p (\d+) ([0-3]) (\d+) (\d+) (\d+)\s*$', multiLine: true).firstMatch(text);
    if (m == null) return null;
    int n(int i) => int.parse(m[i]!);
    final p = (mode: n(1), temp: n(2), red: n(3), green: n(4), blue: n(5));
    return [p.red, p.green, p.blue].any((g) => g < 500 || g > 1500) ? null : p;
  }

  /// Null when the answer isn't whole: a reading cut short says nothing.
  static NightNow? parse(String out, LauncherInfo l) {
    final s = sections(out);
    if (!s.containsKey('end')) return null;
    final settings = (s['settings'] ?? '').trim();
    Object? state;
    try {
      state = jsonDecode((s['state'] ?? '').trim());
    } on FormatException {
      state = null;
    }
    final st = state is Map ? state : const <String, Object?>{};
    final helpers = (s['helpers'] ?? '').trim().split('\n').map((l) => l.trim()).toList();
    final package = s['package'] ?? '';
    return NightNow(
      settings: NightSettings.parse(settings),
      hasSettings: settings.startsWith('{'),
      state: st['state'] is String ? st['state'] as String : '',
      manual: st['manual'] == true,
      preview: st['preview'] == true,
      tint: st['way'] == 'tint',
      notes: NightNotes.parse(s['notes']),
      picture: pictureIn(s['picture'] ?? ''),
      launcherVersion: RegExp(r'versionName=(\S+)').firstMatch(package)?[1],
      launcherOff: (s['off'] ?? '').split('\n').any((e) => e.trim() == 'package:${l.package}'),
      running: RegExp(r'^\d+', multiLine: true).hasMatch((s['pid'] ?? '').trim()),
      helperOn: helpers.first.split(':').any((h) => h == l.componentOf(service)) && helpers.last == '1',
      granted: {
        for (final p in permissions)
          if (package.contains('$p: granted=true')) p,
      },
      clock: (int.tryParse((s['clock'] ?? '').trim()) ?? 0) * 1000,
    );
  }

  /// The modes whose colours aren't as they were, from the TV's notes, and for the mode being shown from the backup's
  /// [copy] when the TV's note is lost. Only the shown mode can be looked at; the others count until the TV shows them.
  Map<int, NightNote> owed(String? copy) {
    final p = picture;
    if (p == null) return const {};
    final all = {...notes};
    final kept = NightNotes.parse(copy)[p.mode];
    if (!all.containsKey(p.mode) && kept != null) {
      // Exactly what Night light leaves behind, and nothing a person would set: their red and green, only less blue.
      final ours =
          p.temp == 0 &&
          p.red == kept.red &&
          p.green == kept.green &&
          p.blue < kept.blue &&
          p.blue <= NightSettings.mildest;
      if (ours) all[p.mode] = kept;
    }
    return {
      for (final n in all.values)
        if (n.mode == p.mode ? !n.settledIn(p) : !n.back) n.mode: n,
    };
  }
}

/// Puts [note]'s picture mode back, in one command that ends by itself if the connection drops. The TV must be showing
/// that mode, which is checked again before every write. "User" gets its own gains back first, then the temperature.
String nightRestoreCommand(NightNote note) {
  final u = note.user;
  String put(String k, int v) => 'same && settings put global picture_$k $v';
  final steps = [
    if (u != null) ...[
      'if [ "\$(settings get global picture_color_temperature)" != 0 ]; then ${put('color_temperature', 0)}; sleep 2; fi',
      put('red_gain', u.red),
      put('green_gain', u.green),
      put('blue_gain', u.blue),
      'sleep 1',
    ],
    put('color_temperature', note.temp),
    'sleep 3',
    NightNow.pictureCommand,
  ];
  return "trap '' HUP PIPE; same() { [ \"\$(settings get global picture_mode)\" = ${note.mode} ]; }; ${steps.join('; ')}";
}

/// The TV's copy of the notes once [mode] is back. With the launcher still there its note is only marked, so the
/// launcher, which has a copy of its own, checks and forgets it too; without it the note goes.
String nightNotesAfter(Map<int, NightNote> notes, int mode, {required bool launcher}) => NightNotes.format([
  for (final n in notes.values)
    if (n.mode != mode) n else if (launcher) n.marked(),
]);
