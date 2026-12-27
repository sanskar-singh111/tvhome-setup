// TV Monitor's live readings and its few actions. It reads only while the page is open and the app is in front: one
// command every 3 seconds on the connection the editor already holds, never two at once, and nothing while changes
// are going to the TV. The log gets counts and timings only: never an app's name, what's on screen, or a screenshot.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/device_profile.dart' show DeviceProfile;
import '../core/launcher_info.dart';
import '../core/playback_guard.dart';
import '../core/tv_monitor.dart';
import '../core/tv_shell.dart';
import '../setup/setup_controller.dart';

enum MonitorStatus { stopped, noTv, connecting, live, paused, lost }

enum MonitorAction { stop, clearCache, restartHome }

class MonitorController extends ChangeNotifier {
  MonitorController({required this.setup, bool Function()? busy, this.interval = MonitorPlan.interval})
    : _busy = busy ?? (() => false);

  final SetupController setup;
  final bool Function() _busy;
  final Duration interval;

  LauncherInfo get launcher => setup.env.launcher;

  MonitorStatus status = MonitorStatus.stopped;

  /// Why it's paused, in words, while [status] is paused.
  String? pausedBecause;
  MonitorSnapshot? snapshot;

  /// What the last action did, or that one is running; [acting] while it runs.
  String? note;
  bool acting = false;

  /// While Show the TV's screen is reading.
  bool grabbing = false;

  final _tracker = MonitorTracker();
  bool _open = false, _front = true, _disposed = false;
  int _generation = 0;
  Timer? _timer;
  Future<void> _queue = Future.value();

  // For the log: counts and timings only.
  int _readings = 0, _failures = 0, _totalMs = 0, _slowestMs = 0, _bytes = 0;
  DateTime? _lastReconnect;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Every command to the TV goes through here, one at a time: a read never overlaps an action.
  Future<T> _one<T>(Future<T> Function() body) {
    final run = _queue.then((_) => body());
    _queue = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  // ---- Open, close, in front ----

  void open() {
    if (_open) return;
    _open = true;
    _generation++;
    _readings = _failures = _totalMs = _slowestMs = _bytes = 0;
    setup.log.add('monitor: opened');
    _schedule(Duration.zero);
  }

  void close() {
    if (!_open) return;
    _open = false;
    _generation++;
    _timer?.cancel();
    _timer = null;
    status = MonitorStatus.stopped;
    final avg = _readings == 0 ? 0 : _totalMs ~/ _readings;
    final kb = _readings == 0 ? 0 : _bytes ~/ _readings ~/ 1024;
    setup.log.add(
      'monitor: closed after $_readings readings, $_failures without an answer, '
      '$avg ms average, $_slowestMs ms slowest, about $kb KB each',
    );
  }

  /// The app came to the front (true) or left it (false): readings stop in the background.
  void setForeground(bool front) {
    if (front == _front) return;
    _front = front;
    if (!_open) return;
    _generation++;
    _timer?.cancel();
    _timer = null;
    if (front) {
      setup.log.add('monitor: back in front, reading again');
      _tracker.restart(); // rates over a long gap would mean nothing
      _schedule(Duration.zero);
    } else {
      setup.log.add('monitor: paused, the app is in the background');
      status = MonitorStatus.paused;
      pausedBecause = 'Paused while TV Setup is in the background.';
      _changed();
    }
  }

  bool get reading => _open && _front;

  void _schedule(Duration after) {
    _timer?.cancel();
    final g = _generation;
    if (after == Duration.zero) {
      _timer = null;
      scheduleMicrotask(() {
        if (g == _generation) unawaited(_tick(g));
      });
      return;
    }
    _timer = Timer(after, () {
      if (g == _generation) unawaited(_tick(g));
    });
  }

  // ---- Reading ----

  Future<void> _tick(int g) async {
    _timer = null;
    if (!reading || g != _generation) return;
    if (setup.demo) {
      status = MonitorStatus.noTv;
      _changed();
      return;
    }
    if (_busy() || setup.undoing || setup.updatingLauncher) {
      status = MonitorStatus.paused;
      pausedBecause = 'Waiting while changes go to the TV.';
      _changed();
      _schedule(const Duration(seconds: 1));
      return;
    }
    final tv = setup.monitorShell;
    if (tv == null) {
      status = MonitorStatus.lost;
      _changed();
      final now = DateTime.now();
      if (_lastReconnect == null || now.difference(_lastReconnect!) > const Duration(seconds: 15)) {
        _lastReconnect = now;
        unawaited(setup.reconnectIfLost());
      }
      _schedule(const Duration(seconds: 3));
      return;
    }
    if (snapshot == null) {
      status = MonitorStatus.connecting;
      _changed();
    }
    final watch = Stopwatch()..start();
    String text;
    final hiddenBefore = {..._tracker.hidden};
    try {
      final command = _tracker.nextCommand(launcher);
      text = await _one(() => tv.run(command, timeout: MonitorPlan.timeout));
    } catch (e) {
      if (g != _generation) return;
      _failed('no answer (${e.runtimeType})');
      return;
    }
    if (g != _generation || !reading) return;
    final r = MonitorReading(text);
    if (!r.complete) {
      _failed('an answer cut short');
      return;
    }
    final ms = watch.elapsedMilliseconds;
    _readings++;
    _totalMs += ms;
    if (ms > _slowestMs) _slowestMs = ms;
    _bytes += text.length;
    snapshot = _tracker.add(r, now: DateTime.now());
    for (final p in _tracker.hidden.difference(hiddenBefore)) {
      setup.log.add('monitor: ${p.name} not given by this TV, row hidden');
    }
    status = MonitorStatus.live;
    _changed();
    _schedule(interval);
  }

  void _failed(String why) {
    _failures++;
    setup.log.add('monitor: reading failed, $why; trying again in 15 s');
    _tracker.restart();
    status = MonitorStatus.lost;
    _changed();
    _schedule(const Duration(seconds: 15));
  }

  // ---- Names ----

  /// An app's name as the TV's launcher shows it; known names for the system's own screens; else its package.
  String nameOf(String package) {
    if (package == launcher.package || LauncherInfo.others.contains(package)) return 'Home';
    if (DeviceProfile.knownStockLaunchers.contains(package)) return 'Home (the TV\'s own)';
    return setup.appLabels[package] ?? _known[package] ?? package;
  }

  static const _known = {
    'com.android.tv.settings': 'Settings',
    'com.google.android.gms': 'Google Play services',
    'com.google.android.gms.persistent': 'Google Play services',
    'com.google.android.gms.unstable': 'Google Play services',
    'com.android.vending': 'Play Store',
    'com.android.systemui': 'System UI',
    'com.google.android.inputmethod.latin': 'Keyboard',
    'com.google.android.leanbackime': 'Keyboard',
    'com.google.android.tvrecommendations': 'Recommendations',
    'com.google.android.tv.remote.service': 'Remote service',
    'com.google.android.apps.mediashell': 'Chromecast built-in',
    'com.google.android.youtube.tv': 'YouTube',
    'com.google.android.youtube.tvkids': 'YouTube Kids',
    'com.google.android.youtube.tvmusic': 'YouTube Music',
    'com.netflix.ninja': 'Netflix',
    'com.amazon.amazonvideo.livingroom': 'Prime Video',
    'com.disney.disneyplus': 'Disney+',
    'in.startv.hotstar': 'JioHotstar',
    'com.jio.media.stb.ondemand': 'JioCinema',
    'com.spotify.tv.android': 'Spotify',
    'com.google.android.katniss': 'Google Assistant',
    'com.mediatek.wwtv.tvcenter': 'Live TV',
    'com.google.android.tv': 'Live Channels',
    'org.videolan.vlc': 'VLC',
    'org.xbmc.kodi': 'Kodi',
    'com.plexapp.android': 'Plex',
  };

  // ---- Actions ----

  /// Whether [package] gets Stop and Clear cache buttons.
  bool canAct(String package) => MonitorActions.canAct(package, installed: snapshot?.installed, launcher: launcher);

  bool get canClearCache => snapshot != null && snapshot!.cache != CacheWay.none;

  /// Why actions wait now, from the last reading: something playing, paused or on an input, or not known yet.
  String? get actionBlock {
    final s = snapshot;
    if (s == null || status != MonitorStatus.live) return 'Waiting for the TV\'s numbers.';
    final p = s.playback;
    if (p == null) return 'Waiting to hear whether anything is playing.';
    return Playback(front: s.front, media: p.media, mediaPackage: p.mediaPackage, tvSessions: p.tvSessions).block;
  }

  String? get restartHomeBlock {
    final s = snapshot;
    if (s == null) return 'Waiting for the TV\'s numbers.';
    return MonitorActions.restartHomeBlock(s, launcher);
  }

  /// Runs [action] on [package] (none for Restart Home), after reading again, right before, what's in front and
  /// whether anything plays: anything that started meanwhile stops it. The confirm is the page's.
  Future<void> act(MonitorAction action, {String? package}) async {
    if (acting) return;
    final tv = setup.monitorShell;
    if (tv == null) {
      note = 'The TV isn\'t connected, so nothing was changed.';
      _changed();
      return;
    }
    acting = true;
    note = switch (action) {
      MonitorAction.stop => 'Stopping…',
      MonitorAction.clearCache => 'Clearing…',
      MonitorAction.restartHome => 'Restarting Home…',
    };
    _changed();
    final watch = Stopwatch()..start();
    try {
      note = await _one(() => _run(tv, action, package, watch));
    } catch (e) {
      setup.log.add('monitor: ${action.name} failed after ${watch.elapsedMilliseconds} ms (${e.runtimeType})');
      note = 'The TV didn\'t answer, so it may not have happened.';
    } finally {
      acting = false;
      _changed();
    }
  }

  Future<String> _run(TvShell tv, MonitorAction action, String? package, Stopwatch watch) async {
    final what = action.name;
    final checked = await tv.run(MonitorActions.before, timeout: MonitorPlan.timeout);
    final before = MonitorReading(checked);
    if (!before.complete) {
      setup.log.add('monitor: $what not run, the check came back cut short');
      return 'The TV didn\'t answer in full, so nothing was changed.';
    }
    final playback = Playback.parse(checked);
    final block = playback.block;
    if (block != null) {
      setup.log.add('monitor: $what not run, the playback check said wait');
      return 'Nothing was changed. $block';
    }
    switch (action) {
      case MonitorAction.stop:
        if (package == null || !canAct(package)) return 'That app can\'t be stopped here.';
        await tv.run(MonitorActions.forceStop(package), timeout: MonitorPlan.timeout);
        // Android takes a moment to hand the memory back.
        await Future<void>.delayed(const Duration(seconds: 2));
        final after = MonitorReading(await tv.run(MonitorActions.after, timeout: MonitorPlan.timeout));
        final freed = _freed(before, after);
        setup.log.add('monitor: stop done in ${watch.elapsedMilliseconds} ms, ${freed ?? '?'} MB freed');
        return 'Stopped ${nameOf(package)}.${freed == null
            ? ''
            : freed >= 1
            ? ' About $freed MB more is free.'
            : ' No more memory is free yet: Android may keep it as cache.'}';
      case MonitorAction.clearCache:
        final way = snapshot?.cache ?? CacheWay.none;
        if (package == null || !canAct(package) || way == CacheWay.none)
          return 'That app\'s cache can\'t be cleared here.';
        final shared = way == CacheWay.sharedFolder;
        final sizeBefore = shared ? _kb(await tv.run(MonitorActions.cacheSize(package))) : null;
        final out = await tv.run(MonitorActions.clearCache(package, way), timeout: const Duration(seconds: 30));
        final sizeAfter = shared ? _kb(await tv.run(MonitorActions.cacheSize(package))) : null;
        final ok = shared ? out.contains('done') : out.contains('Success');
        final mb = sizeBefore != null && sizeAfter != null ? ((sizeBefore - sizeAfter) / 1024).round() : null;
        setup.log.add(
          'monitor: clear cache ${ok ? 'done' : 'refused'} in ${watch.elapsedMilliseconds} ms'
          '${mb != null ? ', $mb MB' : ''} (${way.name})',
        );
        if (!ok) return 'The TV didn\'t clear it.';
        if (shared && sizeBefore == null) return '${nameOf(package)} had no cache in shared storage.';
        return 'Cleared ${nameOf(package)}\'s cache${mb != null && mb >= 1 ? ', about $mb MB' : ''}.';
      case MonitorAction.restartHome:
        final fresh = MonitorSnapshot()
          ..home = snapshot?.home
          ..front = playback.front
          ..frontKnown = playback.front != null;
        final why = MonitorActions.restartHomeBlock(fresh, launcher);
        if (why != null) return 'Home wasn\'t restarted. $why';
        await tv.run(MonitorActions.restartHome(launcher), timeout: const Duration(seconds: 30));
        for (var i = 0; i < 6; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          final front = Playback.parseFront(await tv.run(_frontOnly, timeout: MonitorPlan.timeout));
          if (front == launcher.package) {
            setup.log.add('monitor: restart home done in ${watch.elapsedMilliseconds} ms');
            return 'Home closed and opened again.';
          }
        }
        setup.log.add('monitor: restart home ran, Home not in front after ${watch.elapsedMilliseconds} ms');
        return 'Home was restarted, but the TV doesn\'t show it in front yet. Press Home on the remote.';
    }
  }

  static const _frontOnly = "dumpsys window displays 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp'";

  static int? _kb(String text) => int.tryParse(text.trim().split(RegExp(r'\s+')).first);

  static int? _freed(MonitorReading before, MonitorReading after) {
    final a = MonitorActions.freeMB(before), b = MonitorActions.freeMB(after);
    return a == null || b == null ? null : (b - a).round();
  }

  // ---- The TV's screen, only when asked ----

  /// The TV's screen as a PNG, read once when the person asks and handed to the page to show; never kept here, saved
  /// or logged. Null when the TV doesn't give it (the button is then hidden with a note).
  Future<Uint8List?> grabScreen() async {
    final tv = setup.monitorShell;
    if (tv == null || grabbing) return null;
    grabbing = true;
    _changed();
    final watch = Stopwatch()..start();
    try {
      final png = await _one(() => tv.runBytes('screencap -p', timeout: const Duration(seconds: 20)));
      final ok = png.length > 8 && png.length < 64 * 1024 * 1024 && png[0] == 0x89 && png[1] == 0x50;
      setup.log.add(
        'monitor: screen ${ok ? 'shown' : 'not given'}, ${png.length ~/ 1024} KB in ${watch.elapsedMilliseconds} ms',
      );
      if (!ok) _hide(MonitorPart.screen);
      return ok ? png : null;
    } catch (e) {
      setup.log.add('monitor: screen not given (${e.runtimeType}) after ${watch.elapsedMilliseconds} ms');
      _hide(MonitorPart.screen);
      return null;
    } finally {
      grabbing = false;
      _changed();
    }
  }

  void _hide(MonitorPart p) {
    (snapshot ??= _tracker.snapshot).hidden.add(p);
  }

  @override
  void dispose() {
    close();
    _disposed = true;
    super.dispose();
  }
}
