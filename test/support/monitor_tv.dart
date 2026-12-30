// A pretend TV for TV Monitor: answers the page's commands section by section (`echo @@name` markers), the way a real
// TV's shell would, and records every command it was sent. Never a real TV.
import 'dart:typed_data';

import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/tv_shell.dart';

class MonitorProcess {
  MonitorProcess(this.package, this.mb, {this.user = 'u0_a90'});
  final String package;
  final int mb;
  final String user;
}

class MonitorTv implements TvShell {
  MonitorTv({
    this.front = 'com.netflix.ninja',
    this.home = 'com.gathin.tvhome',
    Set<String>? installed,
    List<MonitorProcess>? processes,
  }) : installed =
           installed ??
           {
             'com.netflix.ninja',
             'in.startv.hotstar',
             'com.spotify.tv.android',
             'com.gathin.tvhome',
             'com.xiaomi.mitv.x',
           },
       processes =
           processes ??
           [
             MonitorProcess('com.netflix.ninja', 412),
             MonitorProcess('com.google.android.youtube.tv', 288, user: 'u0_a61'),
             MonitorProcess('com.google.android.gms', 207, user: 'u0_a57'),
             MonitorProcess('com.gathin.tvhome', 150, user: 'u0_a82'),
             MonitorProcess('in.startv.hotstar', 156, user: 'u0_a91'),
             MonitorProcess('com.xiaomi.mitv.x', 98, user: 'u0_a93'),
             MonitorProcess('com.spotify.tv.android', 64, user: 'u0_a92'),
           ];

  /// The app in front, or null when the TV doesn't say.
  String? front;
  String home;
  final Set<String> installed;
  final List<MonitorProcess> processes;
  MediaKind media = MediaKind.nothing;
  String? mediaPackage;
  int inputSessions = 0;

  // What this model gives.
  bool wifi = true, wired = false, temperature = true, ps = true, frontGiven = true;
  int sdk = 31;
  bool cacheOnly = false, sharedCache = true;
  String? launcherVersion = '2.6';

  /// What the memory and storage bars are drawn from, in KB.
  int cachedKB = 781828, diskTotalKB = 10167132, diskFreeKB = 8666320;

  /// The screen as a PNG; null and screencap fails.
  Uint8List? screen;

  /// Every command after this throws, as a dropped link does.
  bool dead = false;

  final commands = <String>[];
  int screencaps = 0;
  final stopped = <String>[];
  final cacheCleared = <String>[];

  double _uptime = 4000;
  int _busy = 190000, _idle = 1600000, _rx = 82000000, _tx = 4000000, _freeKB = 342804, _cacheKB = 2048;

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async => answer(command);

  /// What the TV says to [command], straight away.
  String answer(String command) {
    commands.add(command);
    if (dead) throw const LinkDropped();
    if (command.startsWith('am force-stop ')) {
      final pkg = command.substring(14).trim();
      stopped.add(pkg);
      processes.removeWhere((p) => p.package == pkg);
      _freeKB += 120 * 1024;
      return '';
    }
    if (command.startsWith('pm clear')) {
      cacheCleared.add(command.split(' ').last);
      return 'Success\n';
    }
    if (command.startsWith('find ') && command.contains('-delete')) {
      cacheCleared.add(command.split('/')[4]);
      _cacheKB = 8;
      return 'done\n';
    }
    if (command.startsWith('du -sk ')) return sharedCache ? '$_cacheKB\t${command.split(' ')[2]}\n' : '';
    if (command.contains("trap ''") && command.contains('am force-stop')) {
      stopped.add('restart:$home');
      front = home;
      return '';
    }
    final markers = RegExp(r'echo @@(\w+)').allMatches(command).map((m) => m[1]!).toList();
    if (markers.isEmpty && command.contains('dumpsys window displays')) return _front();
    final out = StringBuffer();
    for (final name in markers) {
      out.writeln('@@$name');
      out.write(_section(name));
    }
    return out.toString();
  }

  String _front() => !frontGiven || front == null
      ? ''
      : '  mCurrentFocus=Window{3086346 u0 $front/$front.MainActivity}\n'
            '  mFocusedApp=ActivityRecord{3a35f12 u0 $front/.MainActivity t169}\n';

  String _section(String name) {
    switch (name) {
      case 'proc':
        _uptime += 3;
        _busy += 280;
        _idle += 920;
        _rx += 940000;
        _tx += 21000;
        return '${_uptime.toStringAsFixed(2)} 16084.87\n'
            'MemTotal:        2015580 kB\nMemFree:          $_freeKB kB\nBuffers:           36896 kB\n'
            'Cached:           $cachedKB kB\nMapped:           354516 kB\nSReclaimable:      65992 kB\n'
            'cpu  $_busy 32688 110632 $_idle 608 4310 1257 0 0 0\n'
            'cpu0 31942 7269 20549 425538 211 1733 932 0 0 0\n'
            '    lo:    6887      65    0    0    0     0          0         0     6887      65    0    0    0     0       0          0\n'
            ' wlan0: $_rx   66431    0    0    0     0          0         0  $_tx   27872    0    0    0     0       0          0\n';
      case 'front':
        return _front();
      case 'media':
        if (media == MediaKind.nothing) return '  Sessions Stack - have 0 sessions:\n';
        final state = media == MediaKind.playing ? 3 : 2;
        return '  Sessions Stack - have 1 sessions:\n    ${mediaPackage ?? front}/session (userId=0)\n'
            '      package=${mediaPackage ?? front}\n'
            '      state=PlaybackState {state=$state, position=1000, buffered position=0, speed=1.0}\n';
      case 'tvinput':
        return '  sessionStateMap: ITvInputSession -> SessionState\n'
            '${'    inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW5\n' * inputSessions}'
            '  mCallbacks:\n';
      case 'ps':
        if (!ps) return '';
        return '${[for (final p in processes) '${p.mb * 1024} ${p.user.padRight(12)} ${p.package}'].join('\n')}\n';
      case 'df':
        return '/dev/block/dm-4  $diskTotalKB ${diskTotalKB - diskFreeKB}   $diskFreeKB  14% /data\n';
      case 'wifi':
        return '${wifi ? 'RSSI: -58\n' : ''}eth=${wired ? 'up' : ''}\n';
      case 'temp':
        return temperature ? '47000\n' : '';
      case 'launcher':
        return launcherVersion == null ? '' : '    versionName=$launcherVersion\n';
      case 'home':
        return '$home/.MainActivity\n';
      case 'installed':
        return '${[for (final p in installed) 'package:$p'].join('\n')}\n';
      case 'cacheprobe':
        return 'sdk=$sdk\ncacheonly=${cacheOnly ? 1 : 0}\n${sharedCache ? 'shared=yes\n' : ''}';
      default:
        return '';
    }
  }

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    if (command == 'screencap -p') screencaps++;
    if (dead) throw const LinkDropped();
    final s = screen;
    if (s == null) return Uint8List.fromList('screencap: not allowed\n'.codeUnits);
    return s;
  }

  @override
  Future<void> push(Uint8List data, String remote) => throw UnimplementedError('TV Monitor never pushes');
  @override
  Future<String> install(Uint8List apk) => throw UnimplementedError('TV Monitor never installs');
  @override
  Future<Uint8List> pull(String remote) => throw UnimplementedError('TV Monitor never pulls');
}
