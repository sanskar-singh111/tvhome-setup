// Night light's page: what the TV has, and each change sent to it as it's made (Installer.setNightLight), like the
// controls in a phone's settings. It reads the TV every few seconds, only while the page is open and nothing is being
// sent. Without a TV (looking around) the controls work and stay here.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/night_light.dart';
import '../core/weather_places.dart';
import 'editor_controller.dart';

class NightController extends ChangeNotifier {
  NightController(this.e);
  final EditorController e;

  static const interval = Duration(seconds: 4);

  /// A slider being dragged sends once it rests, whether the finger is still on it or not.
  static const rest = Duration(milliseconds: 300);

  NightSettings settings = const NightSettings();

  /// The TV as last read; null before, and without one.
  NightNow? now;
  bool sending = false;

  /// Sunset to sunrise was chosen and there is no place yet.
  bool needsPlace = false;

  /// "Preview on TV": a warmth chosen with the slider shows on the TV for a moment, also while Night light is off.
  /// Kept here only, so it's off again the next time.
  bool preview = false;

  /// What went wrong, in words.
  String? problem;

  bool _open = false, _reading = false, _disposed = false, _untilTomorrow = false;
  Timer? _poll, _send;

  /// The change on its way is one to show, or the TV is to get ready for one.
  bool _show = false, _ready = false;

  /// Counts the changes made here, so an answer to an older one never moves the controls back.
  int _rev = 0;

  bool get demo => e.setup.demo;

  /// The TV's launcher, as last seen on this connection.
  String? get _launcher => now?.launcherVersion ?? e.setup.profile?.info.installedLauncherVersion;

  /// The launcher on the TV is too old for it.
  bool get needsUpdate => !demo && !NightNow.inLauncher(_launcher);

  /// The controls can be used: looking around, or a TV that's been read.
  bool get ready => demo || (e.setup.connected && now != null && !needsUpdate);

  /// The TV's launcher can show the warmth for a moment.
  bool get canPreview => demo || (ready && now!.canPreview);

  /// "Turn on until tomorrow" is on.
  bool get untilTomorrow => demo || _pending ? settings.manualAt > 0 || _untilTomorrow : now?.manual ?? false;
  bool get _pending => sending || (_send?.isActive ?? false);

  /// Whether this TV gets the tint over the screen instead of its own colour settings.
  bool get tint => now != null && (now!.state.isEmpty ? now!.picture == null : now!.tint);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void open() {
    if (_open) return;
    _open = true;
    unawaited(_read());
    _poll = Timer.periodic(interval, (_) => unawaited(_read()));
  }

  void close() {
    _open = false;
    _poll?.cancel();
  }

  Future<void> _read() async {
    if (demo || _reading || _pending || !e.setup.connected) return;
    _reading = true;
    final rev = _rev;
    try {
      final n = await e.setup.readNight();
      if (n == null || rev != _rev || _disposed) return;
      now = n;
      settings = n.settings;
      _changed();
    } catch (_) {
      // The next reading, or the status line, says more.
    } finally {
      _reading = false;
    }
  }

  void setWarmth(int v) => _change(
    settings.copyWith(warmth: v.clamp(NightSettings.warmest, NightSettings.mildest)),
    show: preview && canPreview,
  );

  /// Turned on, the TV gets ready for one, and nothing shows before the slider moves. Turned off while the TV shows one,
  /// that ends at once.
  void setPreview(bool on) {
    preview = on;
    _change(settings.copyWith(readyAt: 0), at: Duration.zero, ready: on);
  }

  void setFrom(int v) => _change(settings.copyWith(from: v % 1440));
  void setTo(int v) => _change(settings.copyWith(to: v % 1440));

  void setUntilTomorrow(bool on) {
    _untilTomorrow = on;
    _change(settings.copyWith(manualAt: on && demo ? 1 : 0), at: Duration.zero);
  }

  /// The place the weather uses, which sunset goes by too.
  String get weatherCity => e.weatherLook.city;

  Future<void> setSchedule(NightSchedule s) async {
    needsPlace = false;
    if (s != NightSchedule.sun) return _change(settings.copyWith(schedule: s), at: Duration.zero);
    final city = settings.city.isNotEmpty ? settings.city : weatherCity;
    if (city.isEmpty) {
      needsPlace = true;
      return _changed();
    }
    await usePlace(city);
  }

  /// Sunset to sunrise in [city], looked up by name the way the launcher does for the weather.
  Future<void> usePlace(String city) async {
    final rev = ++_rev;
    needsPlace = false;
    WeatherPlace? at;
    String? why;
    if (settings.city != city || settings.lat == null) {
      try {
        at = launcherPick(await EditorController.placeSearch(lookupName(city)), city);
        if (at == null) why = 'That place wasn\'t found';
      } on PlaceSearchFailed catch (e) {
        why = e.message;
      } catch (_) {
        why = 'The place couldn\'t be looked up.';
      }
      if (_disposed || rev != _rev) return;
    }
    final kept = settings.city == city;
    _change(
      settings
          .copyWith(schedule: NightSchedule.sun)
          .at(city, at?.latitude ?? (kept ? settings.lat : null), at?.longitude ?? (kept ? settings.lon : null)),
      at: Duration.zero,
    );
    if (why != null) {
      problem = '$why Until it can be, the TV goes by its weather\'s place, or 6:30 PM to 7:00 AM.';
      _changed();
    }
  }

  void _change(NightSettings next, {Duration at = rest, bool show = false, bool ready = false}) {
    settings = next;
    _show = show;
    // One that hasn't been sent yet goes with the next change.
    _ready = preview && canPreview && (ready || _ready);
    problem = null;
    _rev++;
    _send?.cancel();
    if (!demo) _send = Timer(at, () => unawaited(_sendNow()));
    _changed();
  }

  Future<void> _sendNow() async {
    if (sending) {
      _send = Timer(const Duration(milliseconds: 50), () => unawaited(_sendNow()));
      return;
    }
    sending = true;
    _changed();
    final rev = _rev, press = _untilTomorrow, show = _show, ready = _ready;
    _ready = false;
    final r = await e.setup.sendNight(
      settings,
      untilTomorrow: press && settings.manualAt == 0,
      preview: show,
      ready: ready,
      seen: now,
    );
    sending = false;
    if (_disposed) return;
    if (r.now case final n?) {
      now = n;
      if (rev == _rev) {
        settings = n.settings;
      } else if (press && _untilTomorrow) {
        // Changed again meanwhile: that is on its way, and the press counts from when it was made.
        settings = settings.copyWith(manualAt: n.settings.manualAt);
      }
      if (press) _untilTomorrow = false;
    } else if (rev == _rev) {
      // The controls go back to what the TV has.
      problem = r.error;
      _untilTomorrow = false;
      settings = now?.settings ?? const NightSettings();
    }
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _send?.cancel();
    super.dispose();
  }
}
