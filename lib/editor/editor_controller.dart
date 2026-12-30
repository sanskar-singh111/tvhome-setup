// The editor's state: which theme, the changes made to it in the Adjust panel, and putting the result on the TV.
//
// Changes are kept per theme as overrides on top of the theme's own config.json, so switching themes and back keeps
// them, and Reset drops them. Nothing reaches the TV until Put on TV.
//
// The Dock page edits three of the launcher's keys, read the way Config.java reads them: dock_apps (the dock's apps in
// order; the launcher's own list when a theme doesn't set it), app_colors (a glow colour by package, instead of the
// one sampled from the app's picture) and dock_taglines (lines above the dock by package).
//
// The Wallpaper page puts a photo of the person's own in place of the theme's wallpaper.jpg (wallpaper_photo.dart), per
// theme like every other change, and sets wallpaper_dim. The photo is prepared for the TV when its crop settles, and
// Put on TV waits for that.
//
// The Clock page edits the launcher's clock keys (clock_look.dart): big_clock with its size, place and opacity, and
// clock_only. 12 or 24-hour time is the TV's own setting, not the theme's: it's kept apart and set with Put on TV.
//
// The Fonts page owns fonts, every place of it (font_look.dart): clock, line, labels and taglines, each a font the
// launcher bundles, one this app adds to the theme's fonts/ folder from its own assets (Outfit, the clock digits), or a
// font of the person's own, checked by its content (core/font_file.dart) and kept in memory until Put on TV sends it
// into the theme's fonts/ folder on the TV. The Clock page shows the clock's font and links to the Fonts page.
//
// The Screensaver page edits the idle fade's keys (idle_fade_minutes, screensaver, screensaver_dim, wake_animation,
// idle_key). Its photo goes through the Wallpaper page's pipeline (1920 x 1080, no EXIF) into screensaver/photo.jpg,
// sent only while the screensaver shows it.
//
// The big clock's size and place are kept clear of the launcher's top bar and of the line above the dock (the focused
// app's name or its tagline; clock_room.dart): the sliders stop where the clock or its date line would reach either,
// choosing the big clock puts it where it's clear, and a theme's own place that isn't is shown with a way to move it.
//
// The Weather page edits weather_city (weather_look.dart): a place found by name with Open-Meteo's geocoding, as the
// launcher finds it (weather_places.dart), written only as the name the launcher needs. With the screensaver's big
// clock, the weather can show under it too (screensaver "clock_weather").
//
// Start from this TV: the editor opens on what the TV has (loadFromTv, core/tv_theme.dart). A look of its own becomes
// a theme among the picks, kept key for key and file for file, so changing one thing changes only that; its watchlist
// and mood cards go to the Watchlist and Moods pages. Put on TV then says what it last read: when the TV has something
// else by now, nothing is written, and the editor offers to load it again with the changes made here kept.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui show Image, Rect, instantiateImageCodec;
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show ImageProvider, MemoryImage;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show AssetBundle, FontLoader, rootBundle;

import '../core/font_file.dart';
import '../core/glass.dart';
import '../core/theme_pack.dart';
import '../core/tv_theme.dart';
import '../core/watchlist.dart';
import '../core/weather_places.dart';
import '../setup/setup_controller.dart';
import '../ui/wallpaper_tone.dart' show measureLuminance;
import 'app_art_images.dart';
import 'app_colour.dart';
import 'clock_look.dart';
import 'clock_room.dart';
import 'font_look.dart';
import 'glass_maker.dart';
import 'home_look.dart';
import 'mini_apps.dart';
import 'night_controller.dart';
import 'tv_picture.dart';
import 'wallpaper_photo.dart';
import 'watchlist_state.dart';
import 'weather_look.dart';

enum AdjustKind { toggle, slider, stepper }

/// One control in the Adjust panel, tied to one config.json key. [fallback] is the launcher's own default
/// (config.xml), which applies when the theme doesn't set the key.
class Adjustment {
  const Adjustment.toggle(this.key, this.label, this.detail, {required bool this.fallback, this.inverted = false})
    : kind = AdjustKind.toggle,
      min = 0,
      max = 1,
      step = 1,
      unit = '';
  const Adjustment.slider(
    this.key,
    this.label,
    this.detail, {
    required int this.fallback,
    required this.min,
    required this.max,
    this.step = 5,
    this.unit = '',
  }) : kind = AdjustKind.slider,
       inverted = false;
  const Adjustment.stepper(
    this.key,
    this.label,
    this.detail, {
    required int this.fallback,
    required this.min,
    required this.max,
  }) : kind = AdjustKind.stepper,
       step = 1,
       unit = '',
       inverted = false;

  final String key, label;
  final String? detail;
  final AdjustKind kind;
  final Object fallback;
  final int min, max, step;
  final String unit;

  /// The control shows the opposite of the key ("Calm focus" on means focus_overshoot false).
  final bool inverted;
}

const adjustments = [
  Adjustment.stepper('columns', 'Apps per row', null, fallback: 5, min: 3, max: 8),
  Adjustment.slider(
    'dock_opacity',
    'Dock band',
    'Lower lets the wallpaper show through',
    fallback: 100,
    min: 30,
    max: 100,
    unit: '%',
  ),
  Adjustment.toggle('app_glow', 'Glow in the app\'s colour', null, fallback: false),
  Adjustment.toggle('ambient_glow', 'Soft light from the wallpaper', null, fallback: true),
  Adjustment.toggle(
    'focus_overshoot',
    'Calm focus',
    'Moves straight to the next app, no swing',
    fallback: true,
    inverted: true,
  ),
  Adjustment.toggle('always_show_names', 'Names under every app', null, fallback: false),
  Adjustment.toggle('dock_title', 'App name above the dock', 'The app in focus, over the dock', fallback: true),
  Adjustment.toggle(
    'top_buttons',
    'Buttons at the top',
    'Off only with the glass dock, which has Settings',
    fallback: true,
  ),
];

enum SendState { idle, sending, sent, failed }

/// Reading the TV's own theme: not asked for (no TV), a saved TV being opened, being read, shown from what this device
/// kept of a saved TV while the TV itself isn't read yet, read, or it couldn't be.
enum TvLoad { none, opening, reading, saved, ready, failed }

/// The editor's pages: the theme and its Adjust controls, the dock's apps, the wallpaper, the clock and the screensaver.
/// Night light belongs to the TV, not the theme, and goes to it at once.
enum EditorPage { theme, dock, wallpaper, clock, fonts, screensaver, weather, night, watchlist, moods }

/// Where a photo of the person's own goes: in place of the wallpaper, or on the screensaver.
enum PhotoSlot { wallpaper, screensaver }

/// One app in the dock list: [onTv] false when the TV doesn't have it (the launcher skips it), [inDock] false when
/// it comes after the dock's places.
typedef DockEntry = ({MiniApp app, bool onTv, bool inDock});

/// The launcher's reading of dock_apps, app_colors and dock_taglines (Config.stringList, packageEntries and
/// packageLines, colorMap): a value of the wrong type leaves the default, a bad entry is skipped on its own.
abstract final class DockKeys {
  static const apps = 'dock_apps', colors = 'app_colors', lines = 'dock_taglines';

  /// dock_apps: a list of package names; anything else keeps [fallback].
  static List<String> appsOf(Object? v, {List<String> fallback = MiniApps.dockApps}) => v is List
      ? [
          for (final x in v)
            if (x is String && x.trim().isNotEmpty) x.trim(),
        ]
      : fallback;

  /// app_colors: {"package": "#RRGGBB"} or a list of "package=#RRGGBB"; a later entry for a package wins, and one that
  /// isn't a colour is left out.
  static Map<String, Color> colorsOf(Object? v) {
    final entries = <(String, String)>[
      if (v is Map)
        for (final e in v.entries)
          if (e.key is String && e.value is String) ((e.key as String).trim(), (e.value as String).trim()),
      if (v is List)
        for (final x in v.whereType<String>())
          if (x.indexOf('=') > 0) (x.substring(0, x.indexOf('=')).trim(), x.substring(x.indexOf('=') + 1).trim()),
    ];
    return {
      for (final (pkg, value) in entries)
        if (pkg.isNotEmpty && HomeLook.parseColor(value) != null) pkg: HomeLook.parseColor(value)!,
    };
  }

  /// dock_taglines as the launcher reads them.
  static Map<String, List<String>> linesOf(Object? v) => HomeLook.fromConfig({lines: v}).dockTaglines;
}

/// Whether the TV's own theme has the person's own photo as its wallpaper ([EditorController.ownWallpaper]).
enum OwnWallpaper {
  none,

  /// It's on the TV and shown here.
  here,

  /// It's on the TV, which isn't read yet: own photos are never kept on this device.
  notHere,
}

/// A photo in place of a theme's wallpaper: the photo as opened, its crop, and the picture made for the TV from it.
class ThemePhoto {
  ThemePhoto(this.id, this.source);

  /// Which photo this is (a count of the photos opened), so a new one with the same crop still differs.
  final int id;
  final PhotoSource source;
  PhotoCrop crop = const PhotoCrop();

  /// True while a finger or the mouse moves the crop.
  bool moving = false;

  /// The TV's picture for [preparedFor], and the editor's backdrop from it.
  PreparedPhoto? prepared;
  PhotoCrop? preparedFor;
  MemoryImage? image;
  Future<void>? preparing;

  /// What went wrong making the TV's picture, in words.
  String? problem;

  bool get ready => prepared != null && preparedFor == crop && !moving;
}

class EditorController extends ChangeNotifier {
  EditorController(this.setup)
    : watch = WatchlistState(secrets: setup.env.secrets, folder: setup.env.supportFolder, log: setup.log) {
    watch.appsOnTv = () => setup.demo ? null : {for (final a in apps) a.package};
    watch.addListener(_watchChanged);
    // What setup just put on the TV counts as already there; a TV that kept its own theme has none of ours.
    _onTv = setup.keepingTheme ? null : _key();
    _onTvConfig = setup.keepingTheme ? null : _sentConfig();
    _onTvTheme = theme.manifest.id;
    setup.addListener(_syncArt);
    _syncArt();
    setup.addListener(_syncTv);
    addListener(_syncIcons);
  }

  /// The TV's app pictures for the mini TV, decoded off the UI thread. None in demo mode: the launcher's own dock
  /// apps are shown as letter tiles there.
  final art = AppArtImages();

  void _syncArt() {
    final bytes = setup.demo ? const <String, Uint8List>{} : setup.appArt;
    art.update(bytes).then((changed) {
      if (changed) setup.log.mark('editor: ${art.images.length} app pictures shown');
    });
    _syncIcons();
  }

  /// The glass dock's square icons, decoded: each app's own as setup reads them, and the theme's (dock_icons).
  final _icons = AppArtImages(), _ownIcons = AppArtImages();
  Map<String, Object?>? _iconsFor;
  Map<String, Uint8List> _iconsFrom = const {}, _ownFrom = const {};

  DockIcons get dockIcons => DockIcons(apps: _icons.images, own: _ownIcons.images, corners: art.corners);

  /// Asks for the icons of the apps the glass dock shows, and takes in what has come.
  void _syncIcons() {
    if (_disposed) return;
    void shown(bool changed) {
      if (changed && !_disposed) super.notifyListeners();
    }

    final got = setup.demo ? const <String, Uint8List>{} : setup.dockIcons;
    if (!identical(got, _iconsFrom)) _icons.update(_iconsFrom = got).then(shown);
    if (setup.demo || !editingGlassDock) return;
    setup.wantDockIcons([for (final a in apps.take(math.min(dockedCount, dockPlaces))) a.package]);
    if (identical(config, _iconsFor)) return;
    _iconsFor = config;
    // As the launcher reads it: {"package": "file"} or ["package=file"].
    final named = switch (config['dock_icons']) {
      final Map m => [for (final e in m.entries) '${e.key}=${e.value}'],
      final List l => [for (final s in l) '$s'],
      _ => const <String>[],
    };
    final own = {
      for (final s in named)
        if (s.indexOf('=') case final at when at > 0)
          s.substring(0, at).trim(): ?theme.files[s.substring(at + 1).trim()],
    };
    if (!mapEquals(own, _ownFrom)) _ownIcons.update(_ownFrom = own).then(shown);
  }

  bool get editingGlassDock => glassLook.iconDock;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    setup.removeListener(_syncArt);
    setup.removeListener(_syncTv);
    removeListener(_syncIcons);
    art.dispose();
    _icons.dispose();
    _ownIcons.dispose();
    _prepareTimer?.cancel();
    _searchTimer?.cancel();
    _dockGlass.dispose();
    _clockGlass.dispose();
    // The editor fades out with its last frame still showing the photo: let go of it once that's over.
    for (final p in _photos.values) {
      _releaseLater(p.source);
    }
    _photos.clear();
    photoShown.dispose();
    loadState.dispose();
    watch.removeListener(_watchChanged);
    watch.dispose();
    night.dispose();
    super.dispose();
  }

  final SetupController setup;

  /// The watchlist, the mood cards and Keep watching: the person's own, the same on every theme.
  final WatchlistState watch;

  /// Night light on this TV. Its changes aren't the theme's, so they only repaint.
  late final night = NightController(this)..addListener(super.notifyListeners);

  int _watchRev = -1;

  void _watchChanged() {
    // Only a change to what goes to the TV counts as a change of the theme; the page's own state just repaints.
    if (watch.rev != _watchRev) {
      _watchRev = watch.rev;
      _changedLocally();
    } else {
      notifyListeners();
    }
  }

  final Map<String, Map<String, Object>> _overrides = {};
  String? _onTv;

  SendState send = SendState.idle;
  String? sendMessage;

  /// The config.json the TV has from here (or from setup), to say what Put on TV changes.
  Map<String, Object?>? _onTvConfig;

  /// The theme it was, and the photos in it (_photoMark by slot).
  String? _onTvTheme;
  Map<PhotoSlot, String> _onTvPhotos = {};

  // ---- Start from this TV ----

  /// Where reading stands, for what shows in place of the editor meanwhile.
  final loadState = ValueNotifier<TvLoad>(TvLoad.none);
  TvLoad get tvLoad => loadState.value;

  /// Reading again failed, but the theme read before is still here to go on with.
  bool get canKeepEditing => _loaded;
  bool _loaded = false;

  void keepEditing() {
    if (_loaded && tvLoad == TvLoad.failed) loadState.value = TvLoad.ready;
  }

  /// Putting the pick on would replace a theme of the TV's own.
  bool get replacesTvTheme => _onTvTheme == ThemePack.fromTvId && !theme.fromTv;

  /// While it's read: how many of the theme's files are here, of how many.
  int filesHere = 0, filesOf = 0;

  /// Why it couldn't be read, in words.
  String? loadProblem;

  /// The TV's theme as last read or sent: what Put on TV expects to find there. Null before it's read, and when the
  /// TV doesn't let its folder be read.
  TvTheme? _base;

  /// Set when Put on TV found something else on the TV than it last read, and wrote nothing: what changed, in words.
  List<String>? changedOnTv;

  void forgetChange() {
    changedOnTv = null;
    notifyListeners();
  }

  /// Reads what the TV has into the editor. Changes made here that the TV doesn't have yet are kept on top. False
  /// when it couldn't be read; nothing here changes then.
  Future<bool> loadFromTv() async {
    if (tvLoad == TvLoad.reading || _refreshing) return false;
    if (setup.fromSaved && !setup.connected && !_loaded) {
      // Nothing is kept of its theme here yet: the saved TV has to answer first ([_syncTv] goes on).
      loadProblem = null;
      loadState.value = TvLoad.opening;
      unawaited(setup.connectSaved());
      return false;
    }
    if (!setup.canReadTvTheme) return false;
    loadState.value = TvLoad.reading;
    loadProblem = null;
    filesHere = filesOf = 0;
    notifyListeners();
    await null; // the editor may be opening in a build: what follows tells the setup's listeners
    try {
      final t = await setup.lookAtTvTheme();
      if (_disposed) return false;
      if (t != null) {
        await setup.readTvFiles(
          t,
          progress: (have, of) {
            filesHere = have;
            filesOf = of;
            if (!_disposed) notifyListeners();
          },
        );
        if (_disposed) return false;
        await _take(t, _editsHere);
        if (_disposed) return false;
        setup.rememberTheme(t);
        _keepPicture();
      } else {
        setup.log.add('editor: the TV\'s theme can\'t be read here');
        setup.themeNotReadable();
      }
      _shown = null;
      _base = t;
      changedOnTv = null;
      send = SendState.idle;
      sendMessage = null;
      _loaded = true;
      _changedLocally();
      loadState.value = TvLoad.ready;
      return true;
    } catch (e) {
      setup.log.add('editor: the TV\'s theme wasn\'t loaded: $e');
      if (_disposed) return false;
      loadState.value = TvLoad.failed;
      loadProblem = setup.connected
          ? 'The TV\'s theme couldn\'t be read. Nothing on the TV has changed.'
          : 'The TV isn\'t connected, so its theme couldn\'t be read. Check that it\'s on.';
      notifyListeners();
      return false;
    }
  }

  /// What was changed here and isn't on the TV, for [_take].
  Map<String, Object>? _editsHere() => _onTvTheme == theme.manifest.id
      ? _unsentLook()
      : theme.fromTv
      ? {} // an earlier theme of the TV's, which it no longer has
      : null;

  // ---- A saved TV ----

  /// The theme shown from this device while the TV isn't read yet, and the files of it that aren't here: the person's
  /// own photos and fonts are never kept on this device.
  TvTheme? _shown;
  Set<String> _missing = const {};
  bool get missingOwn => tvLoad == TvLoad.saved && _missing.any(TvThemeReader.personal);

  /// The person's own photo as the wallpaper of the TV's theme shown here: a wallpaper file none of this app's themes
  /// has, with no scene in front of it. A photo chosen since the app started is [photo] instead.
  OwnWallpaper get ownWallpaper {
    final tv = tvLoad == TvLoad.saved ? _shown : _base;
    if (!theme.fromTv || photo != null || tv == null) return OwnWallpaper.none;
    final shown = config;
    if (ThemePicture.layers(shown).isNotEmpty) return OwnWallpaper.none;
    final sum = tv.sums[ThemePicture.file(shown, tv.themeSums.keys)];
    if (sum == null || setup.env.themes.any((t) => t.sums.containsValue(sum))) return OwnWallpaper.none;
    return ThemePicture.file(shown, theme.files.keys) == null ? OwnWallpaper.notHere : OwnWallpaper.here;
  }

  bool _refreshing = false;
  int _refreshedFor = 0;

  /// The TV answered, but its theme couldn't be read; Put on TV reads it again first.
  bool refreshFailed = false;

  /// Whether Put on TV can run: not while it's sending, or while the TV's own theme isn't known.
  bool get canPut => send != SendState.sending && (tvLoad != TvLoad.saved || refreshFailed && !_refreshing);

  /// What was kept is being opened: a moment, with nothing to say.
  bool get openingKept => _openingKept;

  /// Opens on what this device kept of the saved TV's theme; [_syncTv] goes on once the TV answers. Nothing can be put
  /// on the TV before it's read: this theme may lack files, and the TV may have another by now.
  Future<void> openFromSaved() async {
    loadState.value = TvLoad.opening;
    _openingKept = true;
    await null; // the editor may be opening in a build
    if (_disposed) return;
    final kept = setup.current?.theme;
    if (kept?.configBytes != null) {
      try {
        final t = TvTheme(
          package: kept!.package,
          sums: kept.sums,
          configBytes: kept.configBytes,
          removed: kept.removed,
        );
        final want = t.themeSums, files = await setup.fileCache.read(want);
        files['config.json'] = t.configBytes!;
        if (want.keys.any((n) => !files.containsKey(n))) {
          // This app's own pictures aren't kept a second time.
          final ours = {
            for (final p in setup.env.themes)
              for (final e in p.sums.entries) e.value: p.files[e.key]!,
          };
          for (final e in want.entries) {
            if (ours[e.value] case final b?) files.putIfAbsent(e.key, () => b);
          }
        }
        t.files = files;
        if (setup.current?.picture case final p?) {
          if ((await setup.fileCache.read({'picture': p.sum}))['picture'] case final b?) {
            _drawn = (key: p.key, picture: b, own: false);
          }
        }
        if (_disposed) return;
        await _take(t, () => <String, Object>{});
        if (_disposed) return;
        _shown = t;
        _missing = {...want.keys}..removeAll(files.keys);
        _changedLocally();
        loadState.value = TvLoad.saved;
        setup.log.add(
          'editor: shown from this device, ${_missing.length} of ${want.length} files still to come'
          '${appClock.isRunning ? ', ${appClock.elapsedMilliseconds} ms after the app opened' : ''}',
        );
      } catch (e) {
        setup.log.add('editor: what was kept of the TV\'s theme can\'t be shown (${e.runtimeType})');
        if (_disposed) return;
      }
    }
    _openingKept = false;
    _syncTv();
  }

  /// Reads the TV once it answers; says so when it doesn't and there is nothing of its theme to show meanwhile.
  void _syncTv() {
    if (_disposed || !setup.fromSaved || tvLoad != TvLoad.opening && tvLoad != TvLoad.saved) return;
    if (_openingKept) {
      if (setup.connected && setup.savedLink == SavedLink.ready && setup.tvChanges.isEmpty && _early == null) {
        _early = (ready: setup.savedReady, theme: setup.lookAtTvTheme()..ignore());
      }
      return;
    }
    if (setup.connected && setup.savedLink == SavedLink.ready && setup.tvChanges.isEmpty) {
      if (_refreshing || _refreshedFor == setup.savedReady) return;
      _refreshedFor = setup.savedReady;
      unawaited(tvLoad == TvLoad.saved ? _refresh() : _loadFirst());
    } else if (tvLoad == TvLoad.opening && setup.savedLink.stopped) {
      loadProblem = 'The TV isn\'t connected, so its theme couldn\'t be read. Check that it\'s on.';
      loadState.value = TvLoad.failed;
      notifyListeners();
    }
  }

  Future<void> _loadFirst() async {
    if (await loadFromTv()) _saidReady();
  }

  void _keepPicture() {
    if (_drawn case (:final key, :final picture, own: false)) setup.rememberPicture(key, picture);
  }

  /// The TV's theme being listed already, while what was kept of it is still being opened.
  ({int ready, Future<TvTheme?> theme})? _early;

  /// What's kept of the theme is being opened; reading the TV waits for that.
  bool _openingKept = false;

  void _saidReady() => setup.log.add(
    'editor: ready, the TV\'s theme is read'
    '${appClock.isRunning ? ', ${appClock.elapsedMilliseconds} ms after the app opened' : ''}',
  );

  /// Reads the TV behind the editor. What was changed here meanwhile stays on top.
  Future<void> _refresh() async {
    _refreshing = true;
    refreshFailed = false;
    notifyListeners();
    try {
      final early = _early;
      _early = null;
      final t = await (early != null && early.ready == setup.savedReady ? early.theme : setup.lookAtTvTheme());
      if (_disposed) return;
      if (t == null) {
        setup.themeNotReadable();
      } else {
        final same = t.sameAs(_shown!);
        if (same && _missing.isEmpty) {
          t.files = _shown!.files;
        } else {
          // What's shown already is checked: only what's new or was missing comes from the TV.
          t.files = {
            for (final e in _shown!.files.entries)
              if (t.sums[e.key] == _shown!.sums[e.key]) e.key: e.value,
          };
          await setup.readTvFiles(t);
          if (_disposed) return;
          await _take(t, _editsHere);
          if (_disposed) return;
        }
        setup.log.add('editor: the TV\'s theme is ${same ? 'as it was' : 'another one now, taken in'}');
        setup.rememberTheme(t);
      }
      _base = t;
      _shown = null;
      _missing = const {};
      _loaded = true;
      _refreshing = false;
      _changedLocally();
      loadState.value = TvLoad.ready;
      _saidReady();
      _keepPicture();
    } catch (e) {
      setup.log.add('editor: the TV\'s theme wasn\'t read: $e');
      refreshFailed = true;
    } finally {
      _refreshing = false;
      if (!_disposed) notifyListeners();
    }
  }

  static const _pictureKeys = {'glass_strip', 'glass_rim', ClockGlass.key};

  /// The look's keys changed here since the TV last had them, with what they are here.
  Map<String, Object> _unsentLook() {
    final was = _onTvConfig;
    if (was == null) return {};
    final now = _sentConfig();
    return {
      for (final e in now.entries)
        if (e.value != null &&
            !WatchlistKeys.configKeys.contains(e.key) &&
            !_pictureKeys.contains(e.key) &&
            canonicalJson(e.value) != canonicalJson(was[e.key]))
          e.key: e.value!,
    };
  }

  /// Makes the editor show [t], with what [changed] says on top; null keeps the theme picked here, which isn't the
  /// TV's. [changed] is asked last, so a change made while [t]'s picture is prepared isn't lost.
  Future<void> _take(TvTheme t, Map<String, Object>? Function() changed) async {
    final shipped = t.shippedLook(setup.env.themes);
    ThemePack? own;
    var luminance = 0.5;
    if (shipped == null && !t.isEmpty) {
      final background = HomeLook.fromConfig(t.config).background;
      final drawn = tvPictureKey(t.config, t.files, t.sums, background);
      final picture = drawn != null && drawn.key == _drawn?.key
          ? _drawn!.picture
          : await tvPicture(t.config, t.files, background);
      if (_disposed) return;
      _drawn = drawn == null ? null : (key: drawn.key, picture: picture, own: drawn.own);
      try {
        luminance = await measureLuminance(picture);
      } catch (_) {}
      await _loadTvFonts(t);
      own = ThemePack(
        const ThemeManifest(
          id: ThemePack.fromTvId,
          name: 'Your TV',
          description: 'The theme this TV has.',
          format: ThemeManifest.currentFormat,
          minLauncher: '0',
          licences: {},
        ),
        {
          for (final e in t.files.entries)
            if (e.key != 'config.json' && !t.watchFiles.contains(e.key)) e.key: e.value,
          'config.json': _encode(t.lookConfig),
        },
        fromTv: true,
        picture: picture,
        original: t.configBytes,
      );
    }
    if (_disposed) return;
    final mine = changed();
    final from = theme.manifest.id;
    final select = mine == null ? theme : own ?? shipped ?? theme;
    final id = select.manifest.id;
    // The TV's own theme is a new one now: what was measured or typed for the last goes.
    _themeClock.remove(ThemePack.fromTvId);
    _measuring.remove(ThemePack.fromTvId);
    _typing.removeWhere((k, _) => k.startsWith('${ThemePack.fromTvId}/'));
    if (mine != null) {
      // Photos already on the TV are in its theme now; one that isn't goes along.
      for (final slot in PhotoSlot.values) {
        final key = _slotKey(from, slot), p = _photos[key];
        if (p == null) continue;
        if (_photoMark(p) == _onTvPhotos[slot]) {
          if (select.fromTv) _dropPhoto(key);
        } else if (id != from) {
          _photos.remove(key);
          _photos[_slotKey(id, slot)] = p;
        }
      }
      final base = select.config;
      _overrides[id] = {
        for (final e in mine.entries)
          if (canonicalJson(base[e.key]) != canonicalJson(e.value)) e.key: e.value,
      };
      if (_fontsChosen.remove(from) case final chosen? when mine.isNotEmpty) _fontsChosen[id] = chosen;
      if (mine.isNotEmpty) setup.log.add('editor: kept ${mine.length} changes made here: ${mine.keys.join(', ')}');
    }
    final watchOnTv = watch.takeFromTv(t, setup.tvId!, formerId: setup.formerTvId);
    setup.useTvTheme(own, select: select, luminance: luminance);
    photoShown.value++;
    final shown = own ?? shipped;
    _onTvTheme = shown?.manifest.id;
    _onTvPhotos = {};
    _onTvConfig = t.config;
    _onTv = shown == null ? null : _keyOf(shown.manifest.id, const {}, watchOnTv, cutOuts: watch.cutOutMarksOnTv);
    setup.fileCache.keepOnly({...t.themeSums.values, ...?watch.data.tv?.files.values, ...setup.saved.themeFiles});
  }

  /// The last picture drawn from a scene, so the same one isn't drawn twice.
  ({String key, Uint8List picture, bool own})? _drawn;

  /// The theme's fonts, so the mini TV draws the TV's words in them.
  Future<void> _loadTvFonts(TvTheme t) async {
    TvFonts.forgetAll();
    for (final e in t.files.entries) {
      if (!e.key.startsWith('fonts/') || TvFont.files.containsKey(e.key)) continue;
      FontFileInfo? info;
      try {
        info = FontFile.inspect(e.value);
      } on FontProblem {
        if (!FontFile.wellFormed(e.value)) continue; // the launcher wouldn't use it either
      }
      final own = info != null && info.path == e.key;
      if (own && OwnFonts.bytesOf(e.key) != null) continue;
      final family = own ? OwnFonts.familyOf(e.key) : 'TvTheme-${t.sums[e.key]}';
      try {
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(e.value)))).load();
      } catch (_) {
        continue;
      }
      own ? OwnFonts.remember(info, e.value) : TvFonts.remember(e.key, family: family, info: info);
    }
  }

  static Uint8List _encode(Map<String, Object?> config) =>
      Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(config)));

  EditorPage page = EditorPage.theme;

  void showPage(EditorPage p) {
    if (p == page && !monitorOpen) return;
    monitorOpen = false;
    page = p;
    pageChangeOnly = true;
    try {
      notifyListeners();
    } finally {
      pageChangeOnly = false;
    }
  }

  /// True while listeners hear of a page change and nothing else, so what doesn't show the page (the phone's mini TV
  /// and theme picks) can let it pass without being built again.
  bool pageChangeOnly = false;

  /// Back from the Dock or Wallpaper page goes to the Theme page, the editor's top level. False when already there.
  /// TV Monitor is open in place of the editor's pages (beside the sidebar on a computer, over everything on a phone).
  bool monitorOpen = false;

  void openMonitor() {
    if (monitorOpen) return;
    monitorOpen = true;
    notifyListeners();
  }

  void closeMonitor() {
    if (!monitorOpen) return;
    monitorOpen = false;
    notifyListeners();
  }

  bool backAPage() {
    if (monitorOpen) {
      closeMonitor();
      return true;
    }
    if (page == EditorPage.theme) return false;
    showPage(EditorPage.theme);
    return true;
  }

  ThemePack get theme => setup.selectedTheme;

  // ---- the glass dock (core/glass.dart) -------------------------------------------------------------------------

  /// The glass dock's keys as edited.
  GlassLook get glassLook => HomeLook.fromConfig(config).glass;

  /// The glass dock's pictures (glass_strip and glass_rim) and the big clock's (big_clock_glass), made for the edited
  /// look and the wallpaper the TV will show (glass_maker.dart).
  late final _dockGlass = GlassMaker<GlassFiles>(
    what: 'glass pictures',
    input: _dockGlassJob,
    log: setup.log.add,
    changed: super.notifyListeners,
  );
  late final _clockGlass = GlassMaker<Uint8List>(
    what: 'clock glass',
    input: _clockGlassJob,
    log: setup.log.add,
    changed: super.notifyListeners,
  );

  /// The dock's pictures for the mini TV: the latest made, null while there is no panel.
  GlassFiles? get glassPictures => _dockGlass.shown;

  /// The clock's picture for the mini TV: the latest made, null without glass digits.
  Uint8List? get clockGlassPicture => _clockGlass.shown;

  /// The wallpaper the pictures are made from and the part of their key that says which it is: the theme's, or the
  /// person's own photo once it's prepared for its crop, none when the wallpaper is off; the background; the dim.
  ({String key, GlassSource source}) _glassSourceOf(HomeLook look, {ThemePhoto? photo}) {
    final jpeg = photo?.prepared?.jpeg;
    final bytes = !look.wallpaper && photo == null ? null : jpeg ?? theme.wallpaper;
    final bg = look.background.toARGB32() & 0xFFFFFF;
    return (
      key:
          '${theme.manifest.id}${theme.fromTv ? identityHashCode(theme) : ''}:${jpeg == null ? '-' : _photoKey(photo!)}:${bytes != null}:$bg:'
          '${look.wallpaperDim}',
      source: GlassSource(wallpaper: bytes, background: bg, dim: look.wallpaperDim),
    );
  }

  /// Which photo, and the crop its picture was prepared for, exactly (its toString rounds).
  static String _photoKey(ThemePhoto p) {
    final c = p.preparedFor;
    return '${p.id} ${c?.cx} ${c?.cy} ${c?.zoom}';
  }

  /// The theme's own look's key, for its own pictures: they stand for it until something changes them (a shipped
  /// theme's are the bytes this app makes, test/glass_test.dart).
  String? _themeKey(String Function(HomeLook look) more) {
    if (photo != null) return null;
    final look = HomeLook.fromConfig(_shownConfig(theme, theme.config));
    return '${_glassSourceOf(look).key}:${more(look)}';
  }

  /// [c] as this app draws it: a theme from the TV whose scene stands behind Home shows it as its wallpaper.
  Map<String, Object?> _shownConfig(ThemePack t, Map<String, Object?> c) =>
      t.fromTv && c['wallpaper'] == false && ThemePicture.layers(c).isNotEmpty ? {...c, 'wallpaper': true} : c;

  /// The TV's own theme with its dock's glass, or its clock's, as the TV has it: its own pictures and keys stay, word
  /// for word, whoever made them.
  bool get _dockGlassAsOnTv {
    if (!theme.fromTv || photo != null) return false;
    final now = HomeLook.fromConfig(config), was = HomeLook.fromConfig(_shownConfig(theme, theme.config));
    if (now.glass.panel != was.glass.panel) return false;
    String key(HomeLook l) => '${_glassSourceOf(l).key}:${l.glass.pictureKey(dim: l.wallpaperDim)}';
    return !now.glass.panel || key(now) == key(was);
  }

  bool get _clockGlassAsOnTv {
    if (!theme.fromTv || photo != null) return false;
    final c = config, was = _shownConfig(theme, theme.config);
    if (ClockGlass.wanted(c) != ClockGlass.wanted(was)) return false;
    return !ClockGlass.wanted(c) ||
        _glassSourceOf(HomeLook.fromConfig(c)).key == _glassSourceOf(HomeLook.fromConfig(was)).key;
  }

  GlassJob<GlassFiles>? _dockGlassJob() {
    final look = HomeLook.fromConfig(config);
    final g = look.glass;
    if (!g.panel) return null;
    final from = _glassSourceOf(look, photo: photo);
    final key = '${from.key}:${g.pictureKey(dim: look.wallpaperDim)}';
    final strip = theme.files[GlassLook.stripFile], rim = theme.files[GlassLook.rimFile];
    final own = strip != null && rim != null && key == _themeKey((l) => l.glass.pictureKey(dim: l.wallpaperDim))
        ? (strip: strip, rim: rim)
        : null;
    return (key: key, own: own, make: () => _makeDockGlass(from.source, g));
  }

  GlassJob<Uint8List>? _clockGlassJob() {
    if (!ClockGlass.wanted(config)) return null;
    final from = _glassSourceOf(HomeLook.fromConfig(config), photo: photo);
    final key = '${from.key}:clock';
    final mine = theme.files[ClockGlass.file];
    final own = mine != null && key == _themeKey((_) => 'clock') ? mine : null;
    return (key: key, own: own, make: () => _makeClockGlass(from.source));
  }

  // Static, so what runs on the other isolate holds only the source and the look.
  static Future<GlassFiles> _makeDockGlass(GlassSource source, GlassLook look) =>
      Isolate.run(() => GlassPictures.make(source, look));
  static Future<Uint8List> _makeClockGlass(GlassSource source) => Isolate.run(() => GlassPictures.clock(source));

  @override
  void notifyListeners() {
    if (!_disposed) {
      _dockGlass.schedule();
      _clockGlass.schedule();
    }
    super.notifyListeners();
  }

  /// Whether the look has glass whose picture isn't made for it as it is now (being made, or it couldn't be).
  bool get glassMissing =>
      (!_dockGlassAsOnTv && _dockGlassJob() != null && _dockGlass.current == null) ||
      (!_clockGlassAsOnTv && _clockGlassJob() != null && _clockGlass.current == null);

  /// Waits for every glass picture of the look as it is now: Put on TV.
  Future<void> glassReady() =>
      Future.wait([if (!_dockGlassAsOnTv) _dockGlass.ready(), if (!_clockGlassAsOnTv) _clockGlass.ready()]);

  /// The glass dock on or off: icon_dock with plain_focus (no band and no focus glass, which a glass panel replaces),
  /// glass at full when the theme had none, and more_apps with library_button. Off brings the buttons at the top
  /// back, the way to Settings again, and the theme's own more_apps and library_button.
  void setGlassDock(bool on) {
    setup.log.mark('dock: glass dock ${on ? 'on' : 'off'}');
    final k = GlassLook.keys;
    _put(k.iconDock, on, theme.config[k.iconDock] ?? false);
    _put(k.plainFocus, on, theme.config[k.plainFocus] ?? false);
    if (on && glassLook.intensity == 0) _put(k.intensity, 100, theme.config[k.intensity] ?? 0);
    if (!on) _put(k.topButtons, true, theme.config[k.topButtons] ?? true);
    // Home stops after the dock row and the TV's other apps wait in the More apps grid (more_apps), whose button goes
    // to the top bar (library_button) rather than under the dock, where the More apps tile already is. Without them
    // the other apps sit in rows below the screen, which scroll up past the glass panel when focus goes down.
    _put('more_apps', on || (theme.config['more_apps'] ?? false), theme.config['more_apps'] ?? false);
    _put('library_button', on || (theme.config['library_button'] ?? false), theme.config['library_button'] ?? false);
    _changedLocally();
  }

  /// One of the glass dock's numbers: glass_intensity, icon_dock_size, dock_blur or glass_shine.
  void setGlassNumber(String key, int value) {
    final k = GlassLook.keys;
    final base = switch (key) {
      _ when key == k.intensity => 0,
      _ when key == k.iconSize => 62,
      _ when key == k.blur => 100,
      _ => 0,
    };
    setup.log.mark('dock: $key $value');
    _put(key, value, theme.config[key] ?? base);
    _changedLocally();
  }

  /// How clear the glass is, 50 to 150: dock_transparency up to 100, then dock_clear for the sharp wallpaper mixed
  /// into the strip, as TV Studio's one Clearness slider.
  int get glassClearness => math.min(glassLook.transparency, 100) + glassLook.clear;

  void setGlassClearness(int value) {
    final k = GlassLook.keys;
    final v = value.clamp(50, 150);
    setup.log.mark('dock: clearness $v');
    _put(k.transparency, math.min(v, 100), theme.config[k.transparency] ?? 88);
    _put(k.clear, math.max(0, v - 100), theme.config[k.clear] ?? 0);
    _changedLocally();
  }

  void setDockCentered(bool centered) {
    final k = GlassLook.keys;
    setup.log.mark('dock: ${centered ? 'centred' : 'left'}');
    _put(k.align, centered ? 'center' : 'left', theme.config[k.align] ?? 'left');
    _changedLocally();
  }

  void setGlassSweep(bool on) {
    final k = GlassLook.keys;
    _put(k.sweep, on, theme.config[k.sweep] ?? false);
    _changedLocally();
  }

  Map<String, Object> get _mine => _overrides.putIfAbsent(theme.manifest.id, () => {});

  Object _raw(Adjustment a) => _mine[a.key] ?? theme.config[a.key] ?? a.fallback;

  /// What the control shows.
  Object valueOf(Adjustment a) {
    final v = _raw(a);
    return a.inverted && v is bool ? !v : v;
  }

  /// Whether the control can be changed: the buttons at the top go only with the glass dock, whose Settings tile
  /// stands in for theirs (without either, the TV's own Settings would be out of reach from Home).
  bool canSet(Adjustment a) => a.key != GlassLook.keys.topButtons || glassLook.iconDock || valueOf(a) == false;

  void set(Adjustment a, Object shown) {
    final value = a.inverted && shown is bool ? !shown : shown;
    setup.log.mark('adjust ${a.key} = $value');
    final base = theme.config[a.key] ?? a.fallback;
    if (value == base) {
      _mine.remove(a.key);
    } else {
      _mine[a.key] = value;
    }
    _changedLocally();
  }

  void chooseTheme(ThemePack t) {
    setup.chooseTheme(t);
    _changedLocally();
  }

  void reset() {
    setup.log.add('editor: reset ${theme.manifest.id} to the theme');
    for (final slot in PhotoSlot.values) {
      _dropPhoto(_slotKey(theme.manifest.id, slot));
    }
    _mine.clear();
    _own.remove(theme.manifest.id);
    _fontsChosen.remove(theme.manifest.id);
    _typing.removeWhere((k, _) => k.startsWith('${theme.manifest.id}/'));
    _changedLocally();
  }

  bool get hasOverrides =>
      _mine.isNotEmpty || PhotoSlot.values.any((s) => _photos.containsKey(_slotKey(theme.manifest.id, s)));

  /// The theme's config.json as edited, for the mini TV: the same map until something changes, and what the Dock page
  /// reads from it, read once per change.
  Map<String, Object?> get config => _derived.config;

  /// Bumped by every change, so what's read from the config is worked out once per change, not once per use.
  int _rev = 0;
  ({
    int rev,
    ThemePack theme,
    Map<String, Object?> config,
    List<String> dock,
    int places,
    Map<String, Color> glows,
    Map<String, List<String>> lines,
    ClockLook clock,
    SaverLook saver,
    FontLook fonts,
  })?
  _d;

  ({
    int rev,
    ThemePack theme,
    Map<String, Object?> config,
    List<String> dock,
    int places,
    Map<String, Color> glows,
    Map<String, List<String>> lines,
    ClockLook clock,
    SaverLook saver,
    FontLook fonts,
  })
  get _derived {
    final d = _d;
    if (d != null && d.rev == _rev && identical(d.theme, theme)) return d;
    final config = configOf(theme);
    return _d = (
      rev: _rev,
      theme: theme,
      config: config,
      dock: [...DockKeys.appsOf(config[DockKeys.apps]).toSet()],
      places: HomeLook.fromConfig(config).columns,
      glows: DockKeys.colorsOf(config[DockKeys.colors]),
      lines: DockKeys.linesOf(config[DockKeys.lines]),
      clock: ClockLook.fromConfig(config),
      saver: SaverLook.fromConfig(config),
      fonts: FontLook.fromConfig(config),
    );
  }

  /// Any theme's config.json with the changes made to it here.
  Map<String, Object?> configOf(ThemePack t) =>
      _shownConfig(t, {...t.config, ...?_overrides[t.manifest.id], ...watch.config});

  /// The TV's apps as the launcher would order them, by the TV's own labels (and, from launcher 2.9, exactly the apps
  /// its Home shows), the edited dock first, each with its glow colour: worked out again only when one of those
  /// changes. Demo mode has a stand-in TV with the launcher's dock apps and a few more.
  List<MiniApp> get apps {
    final home = setup.demo ? null : setup.homeApps;
    final tvApps = setup.demo ? MiniApps.demoApps : home ?? setup.profile?.info.tvApps;
    final labels = setup.demo ? const <String, String>{} : setup.appLabels;
    final d = _derived;
    if (identical(tvApps, _appsFor) &&
        identical(labels, _labelsFor) &&
        identical(art.colors, _artFor) &&
        identical(d, _derivedFor) &&
        _apps != null) {
      return _apps!;
    }
    final dock = d.dock, glows = {...art.colors, ...d.glows};
    _derivedFor = d;
    _artFor = art.colors;
    _entries = null;
    if (!identical(tvApps, _appsFor) ||
        !identical(labels, _labelsFor) ||
        !listEquals(dock, _dockFor) ||
        !mapEquals(glows, _glowsFor) ||
        _apps == null) {
      _appsFor = tvApps;
      _labelsFor = labels;
      _dockFor = dock;
      _glowsFor = glows;
      _apps = MiniApps.forTv(tvApps, dock: dock, labels: labels, glows: glows, fromHome: home != null);
    }
    return _apps!;
  }

  List<String>? _appsFor, _dockFor;
  Map<String, String>? _labelsFor;
  Map<String, Color>? _glowsFor, _artFor;
  Object? _derivedFor;
  List<MiniApp>? _apps;
  List<DockEntry>? _entries;

  // ---- Dock ----

  /// The dock's apps in order, as the edited theme lists them (the launcher's own list when it doesn't).
  List<String> get dock => _derived.dock;

  /// How many places the dock has: one per column.
  int get dockPlaces => _derived.places;

  /// The apps at the start of the order that are on the dock's list: the glass dock puts only these before Settings
  /// and More apps (AppAdapter: docked counts the leading apps that are docked), the TV's next apps after them.
  int get dockedCount {
    final list = dock.toSet();
    var n = 0;
    for (final a in apps) {
      if (!list.contains(a.package)) break;
      n++;
    }
    return n;
  }

  /// The dock list for the Dock page: each app in dock_apps, whether the TV has it, and whether it's within the
  /// dock's places (apps the TV doesn't have take no place).
  List<DockEntry> get dockEntries {
    final all = apps;
    if (_entries case final e?) return e;
    final byPackage = {for (final a in all) a.package: a};
    final places = dockPlaces;
    var placed = 0;
    return _entries = [
      for (final p in dock)
        if (byPackage[p] case final a?)
          (app: a, onTv: true, inDock: placed++ < places)
        else
          (app: MiniApps.of(p).withGlow(chosenGlows[p]), onTv: false, inDock: false),
    ];
  }

  /// The TV's apps that aren't in the dock list, by name.
  List<MiniApp> get notInDock {
    final inDock = dock.toSet();
    return [
      for (final a in apps)
        if (!inDock.contains(a.package)) a,
    ];
  }

  String? _picked;

  /// The dock app picked on the Dock page (its colour and lines show there, and the mini TV focuses it): the last one
  /// tapped while it's still in the dock, else the first.
  String? get picked {
    final entries = dockEntries;
    return entries.any((d) => d.app.package == _picked) ? _picked : entries.firstOrNull?.app.package;
  }

  void pick(String package) {
    if (_picked == package) return;
    _picked = package;
    notifyListeners();
  }

  /// Which tile the mini TV focuses: the picked app on the Dock page when it's in the dock, else the first tile.
  int get tvFocus {
    if (page != EditorPage.dock) return 0;
    final i = apps.indexWhere((a) => a.package == picked);
    return i >= 0 && i < dockPlaces ? i : 0;
  }

  void _setDock(List<String> next, String what) {
    setup.log.mark('dock: $what');
    _setValue(DockKeys.apps, next, DockKeys.appsOf(theme.config[DockKeys.apps]), same: listEquals);
  }

  /// Moves the app at [from] in the dock list to [to] (its index once moved).
  void moveInDock(int from, int to) {
    final d = [...dock.toSet()];
    if (from < 0 || from >= d.length || to < 0 || to >= d.length || from == to) return;
    final p = d.removeAt(from);
    d.insert(to, p);
    _setDock(d, 'moved $p to ${to + 1}');
  }

  void addToDock(String package) {
    final d = [...dock.toSet()];
    if (d.contains(package)) return;
    _picked = package;
    _setDock([...d, package], 'added $package');
  }

  /// Takes [package] out of the dock list. Its colour and lines stay in the theme, so adding it back brings them.
  void removeFromDock(String package) {
    _setDock([
      for (final p in dock.toSet())
        if (p != package) p,
    ], 'removed $package');
  }

  /// The glow colours the edited theme sets (app_colors).
  Map<String, Color> get chosenGlows => _derived.glows;

  /// The colour the launcher takes from the app's picture; in demo mode, and for an app without one, its letter
  /// tile's.
  Color autoGlowOf(String package) => art.colors[package] ?? MiniApps.of(package).color;

  /// What the app's glow is: the colour chosen for it, else the one from its picture.
  Color glowOf(String package) => chosenGlows[package] ?? autoGlowOf(package);

  /// A glow colour for [package], or null to take it from the picture again.
  void setGlow(String package, Color? colour) {
    setup.log.mark('dock: glow of $package ${colour == null ? 'from its picture' : AppColour.hex(colour)}');
    final next = {
      for (final e in chosenGlows.entries)
        if (e.key != package) e.key: AppColour.hex(e.value),
      if (colour != null) package: AppColour.hex(colour),
    };
    final base = {
      for (final e in DockKeys.colorsOf(theme.config[DockKeys.colors]).entries) e.key: AppColour.hex(e.value),
    };
    _setValue(DockKeys.colors, next, base, same: (a, b) => mapEquals(a, b));
  }

  /// Lines being typed, blank ones included, by theme and package: a new line is blank until something's typed in it,
  /// and the theme only ever gets the lines with words in them.
  final Map<String, List<String>> _typing = {};

  /// The lines above the dock for [package], as typed.
  List<String> linesOf(String package) =>
      _typing['${theme.manifest.id}/$package'] ?? _derived.lines[package] ?? const [];

  void setLines(String package, List<String> lines) {
    _typing['${theme.manifest.id}/$package'] = [...lines];
    final kept = [
      for (final l in lines)
        if (l.trim().isNotEmpty) l.trim(),
    ];
    final current = _derived.lines;
    if (listEquals(current[package] ?? const [], kept)) {
      notifyListeners(); // a blank line came or went: only the list here changes
      return;
    }
    setup.log.mark('dock: ${kept.length} lines for $package');
    final next = {...current}..remove(package);
    if (kept.isNotEmpty) next[package] = kept;
    _setValue(
      DockKeys.lines,
      next,
      DockKeys.linesOf(theme.config[DockKeys.lines]),
      same: (a, b) => a.length == b.length && a.keys.every((k) => b.containsKey(k) && listEquals(a[k], b[k])),
    );
  }

  // ---- Wallpaper ----

  /// Photos by theme and slot (_slotKey).
  final Map<String, ThemePhoto> _photos = {};
  int _photoCount = 0;

  static String _slotKey(String themeId, PhotoSlot slot) =>
      slot == PhotoSlot.wallpaper ? themeId : '$themeId#${slot.name}';

  /// The edited theme's wallpaper photo, if it has one.
  ThemePhoto? get photo => _photos[theme.manifest.id];

  /// The edited theme's photo in [slot], if it has one.
  ThemePhoto? photoIn(PhotoSlot slot) => _photos[_slotKey(theme.manifest.id, slot)];

  /// Bumped when a theme's prepared photo changes, for what shows it outside the editor's own pages (the backdrop).
  final photoShown = ValueNotifier<int>(0);

  /// Opening a photo: true while it's read (and for which slot), and what went wrong if it couldn't be.
  bool openingPhoto = false;
  PhotoSlot openingSlot = PhotoSlot.wallpaper;
  String? photoProblem;
  PhotoSlot problemSlot = PhotoSlot.wallpaper;

  void showPhotoProblem(String? message, {PhotoSlot slot = PhotoSlot.wallpaper}) {
    photoProblem = message;
    problemSlot = slot;
    notifyListeners();
  }

  /// A theme's wallpaper as edited: its photo's picture for the TV once one is made, else null (the theme's own).
  ImageProvider? photoImageOf(ThemePack t) => _photos[t.manifest.id]?.image;

  /// The edited theme's photo for the mini TV, while it's being cropped and after.
  ({ui.Image image, ui.Rect src, bool live})? get miniTvPhoto {
    final p = photo;
    if (p == null) return null;
    return (image: p.source.image, src: p.crop.rectIn(p.source.size), live: p.moving);
  }

  /// Opens [bytes] as a photo for the edited theme's [slot], its largest 16:9 part in the middle to start with. A photo
  /// for the screensaver also makes the screensaver show it.
  Future<void> usePhoto(Uint8List bytes, {PhotoSlot slot = PhotoSlot.wallpaper}) async {
    if (openingPhoto) return;
    final id = _slotKey(theme.manifest.id, slot);
    final what = slot == PhotoSlot.wallpaper ? 'wallpaper' : 'screensaver';
    openingPhoto = true;
    openingSlot = slot;
    photoProblem = null;
    problemSlot = slot;
    notifyListeners();
    final PhotoSource source;
    try {
      source = await openPhoto(bytes);
    } on PhotoProblem catch (e) {
      setup.log.add('$what: photo not opened: ${e.message}');
      openingPhoto = false;
      photoProblem = e.message;
      if (!_disposed) notifyListeners();
      return;
    } catch (e) {
      setup.log.add('$what: photo not opened: $e');
      openingPhoto = false;
      photoProblem = 'This photo couldn\'t be opened.';
      if (!_disposed) notifyListeners();
      return;
    }
    openingPhoto = false;
    if (_disposed) {
      source.dispose();
      return;
    }
    // Only sizes go to the log: never the file's name or anything in it.
    setup.log.add(
      '$what: photo opened, ${source.width} x ${source.height}, ${source.fileBytes ~/ 1024} KB, '
      'kept at ${source.image.width} x ${source.image.height}',
    );
    _dropPhoto(id);
    final p = _photos[id] = ThemePhoto(++_photoCount, source)..crop = const PhotoCrop().clampedTo(source.size);
    if (slot == PhotoSlot.screensaver) {
      _setSaverMode('slideshow');
    } else {
      _changedLocally();
    }
    unawaited(_prepare(p, id));
  }

  /// Moves or zooms the crop. [moving] while a finger or the mouse is still on it: the TV's picture is made once it
  /// settles.
  void setCrop(PhotoCrop crop, {bool moving = false, PhotoSlot slot = PhotoSlot.wallpaper}) {
    final p = photoIn(slot);
    if (p == null) return;
    final c = crop.clampedTo(p.source.size);
    if (c == p.crop && p.moving == moving) return;
    p.crop = c;
    p.moving = moving;
    _changedLocally();
    if (!moving) _schedulePrepare(p, _slotKey(theme.manifest.id, slot));
  }

  /// Back to the theme's own picture.
  void removePhoto() {
    if (!_photos.containsKey(theme.manifest.id)) return;
    setup.log.mark('wallpaper: back to the theme\'s own picture');
    _dropPhoto(theme.manifest.id);
    _changedLocally();
  }

  void _dropPhoto(String id) {
    final old = _photos.remove(id);
    if (old == null) return;
    photoShown.value++;
    _releaseLater(old.source);
  }

  /// Lets go of a photo after [frames] more frames: what's on screen, or fading out, may still draw it until then.
  static void _releaseLater(PhotoSource source, [int frames = 40]) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (frames <= 0) {
        source.dispose();
      } else {
        _releaseLater(source, frames - 1);
      }
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  Timer? _prepareTimer;

  void _schedulePrepare(ThemePhoto p, String id) {
    _prepareTimer?.cancel();
    _prepareTimer = Timer(const Duration(milliseconds: 350), () => _prepare(p, id));
  }

  /// Makes the TV's picture for the photo's crop, once at a time; again if the crop moved meanwhile.
  Future<void> _prepare(ThemePhoto p, String id) async {
    _prepareTimer?.cancel();
    while (p.preparing != null) {
      await p.preparing;
    }
    if (_disposed || _photos[id] != p || p.ready) return;
    final crop = p.crop;
    final done = Completer<void>();
    p.preparing = done.future;
    final sw = Stopwatch()..start();
    try {
      final prepared = await preparePhoto(p.source, crop);
      if (_disposed || _photos[id] != p) return;
      p.prepared = prepared;
      p.preparedFor = crop;
      p.problem = null;
      p.image = MemoryImage(prepared.jpeg);
      photoShown.value++;
      setup.log.add(
        '${id.contains('#') ? 'screensaver' : 'wallpaper'}: prepared ${prepared.jpeg.length ~/ 1024} KB at quality '
        '${prepared.quality} in ${sw.elapsedMilliseconds} ms${prepared.soft ? ' (small crop, may look soft)' : ''}',
      );
    } catch (e) {
      setup.log.add('photo: preparing failed: $e');
      p.problem = 'The photo couldn\'t be prepared for the TV.';
    } finally {
      p.preparing = null;
      done.complete();
      if (!_disposed) notifyListeners();
    }
    if (!_disposed && _photos[id] == p && !p.moving && p.preparedFor != p.crop) await _prepare(p, id);
  }

  /// wallpaper_dim, as edited.
  int get wallpaperDim => HomeLook.fromConfig(config).wallpaperDim;

  void setWallpaperDim(int percent) {
    setup.log.mark('wallpaper: dim $percent%');
    final base = HomeLook.fromConfig(theme.config).wallpaperDim;
    _setValue<int>('wallpaper_dim', percent.clamp(0, PhotoRules.maxDim), base, same: (a, b) => a == b);
  }

  /// The pixels behind the clock of each theme's own wallpaper, measured once.
  final Map<String, Uint8List> _themeClock = {};
  final Set<String> _measuring = {};

  /// [t] is the TV's own theme as it was before it was read again.
  bool _replaced(ThemePack t) => t.fromTv && !identical(setup.tvTheme, t);

  /// The pixels behind the clock in the wallpaper shown: the photo's, or the theme's own (measured once, off a
  /// small decode). Null until known.
  Uint8List? get clockSamples {
    final p = photo;
    if (p != null) return p.prepared?.clock;
    final t = theme, id = t.manifest.id;
    final known = _themeClock[id];
    if (known != null || !_measuring.add(id)) return known;
    final bytes = t.wallpaper;
    if (bytes == null) return _themeClock[id] = Uint8List(0);
    () async {
      try {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 960);
        final frame = await codec.getNextFrame();
        codec.dispose();
        final samples = await clockSamplesOf(frame.image);
        frame.image.dispose();
        if (_replaced(t)) return; // the TV's theme was read again meanwhile
        _themeClock[id] = samples;
      } catch (_) {
        if (_replaced(t)) return;
        _themeClock[id] = Uint8List(0);
      }
      if (!_disposed) notifyListeners();
    }();
    return null;
  }

  /// Sets a key to [value], or drops the change when [value] is what the theme has anyway.
  void _setValue<T>(String key, T value, T base, {required bool Function(T a, T b) same}) {
    if (same(value, base)) {
      _mine.remove(key);
    } else {
      _mine[key] = value as Object;
    }
    _changedLocally();
  }

  /// The config.json Put on TV sends. A photo is always shown, even by a theme that had its wallpaper off.
  Map<String, Object?> _sentConfig() {
    final c = <String, Object?>{
      ...theme.config,
      ..._mine,
      ...watch.config,
      if (_photos.containsKey(theme.manifest.id)) 'wallpaper': true,
    };
    // A scene stands in front of the wallpaper: with a photo in its place it goes, and Reset brings it back.
    if (theme.fromTv && _photos.containsKey(theme.manifest.id)) c.removeWhere((k, _) => _sceneKeys.contains(k));
    // The glass pictures go with a panel, made for this look; a theme's own stay with its own look. Without either,
    // the keys go (the launcher draws no panel without its strip, as before).
    // Only pictures made for the look as it is now are named: before they're made (Put on TV waits for them), or if
    // they couldn't be, the keys go and the TV shows no panel or plain digits, never glass of an earlier wallpaper.
    final k = GlassLook.keys;
    if (!_dockGlassAsOnTv) {
      c.remove(k.strip);
      c.remove(k.rim);
      if (_dockGlass.current != null) {
        c[k.strip] = GlassLook.stripFile;
        c[k.rim] = GlassLook.rimFile;
      }
    }
    if (ClockGlass.wanted(c) && !_clockGlassAsOnTv)
      c[ClockGlass.key] = _clockGlass.current != null ? ClockGlass.file : '';
    return c;
  }

  static const _sceneKeys = {'scene', 'weather_scene'};

  /// The screensaver's photo when it's to be sent: the screensaver shows the slideshow and there is one.
  ThemePhoto? get _sentSaverPhoto => saverLook.mode == 'slideshow' ? photoIn(PhotoSlot.screensaver) : null;

  /// The fonts this app adds to the theme's fonts/ folder, read from its assets once.
  static final Map<String, Uint8List> _fontBytes = {};

  /// Where fonts are read from; tests may put their own bundle here.
  static AssetBundle fontAssets = rootBundle;

  /// Reads the font files the edited theme needs, so [draft] has them; Put on TV waits for this.
  Future<void> loadFonts() => _loadFonts(_sentConfig(), theme.fromTv ? theme.files.keys.toSet() : const {});

  /// Reads the font files [config] needs into [_fontBytes]. A font of the person's own is already in memory; one that
  /// isn't (never the case from this app) stops Put on TV here rather than send a theme that names a missing file.
  static Future<void> _loadFonts(Map<String, Object?> config, Set<String> have) async {
    for (final f in FontKeys.appFilesFor(config)) {
      if (_fontBytes.containsKey(f) || have.contains(f)) continue;
      final data = await fontAssets.load(TvFont.files[f]!);
      _fontBytes[f] = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    for (final f in FontKeys.ownFilesFor(config)) {
      if (OwnFonts.bytesOf(f) == null && !have.contains(f)) throw StateError('$f isn\'t in memory');
    }
  }

  /// The theme as edited: its files, with config.json carrying the changes, wallpaper.jpg the photo when there is
  /// one (prepared for its crop; Put on TV waits for that), screensaver/photo.jpg the screensaver's, the fonts from
  /// this app the config names, and the person's own fonts it names (only those: one added but not used stays here).
  ThemePack draft() {
    final config = _sentConfig();
    final jpeg = photo?.prepared?.jpeg;
    final saver = _sentSaverPhoto?.prepared?.jpeg;
    final glass = config.containsKey(GlassLook.keys.strip) && !_dockGlassAsOnTv ? _dockGlass.current : null;
    final clockGlass = config[ClockGlass.key] == ClockGlass.file && !_clockGlassAsOnTv ? _clockGlass.current : null;
    // The TV's own theme goes back as it came: its glass while the look is its own, its fonts, its config.json byte
    // for byte when nothing in it changed.
    final t = theme, tv = theme.fromTv;
    final keptGlass = {
      if (_dockGlassAsOnTv) ...{GlassLook.stripFile, GlassLook.rimFile},
      if (_clockGlassAsOnTv) ClockGlass.file,
    };
    final goneFonts = tv ? FontKeys.ownFilesFor(t.config).difference(FontKeys.ownFilesFor(config)) : const <String>{};
    final scene = tv && jpeg != null ? ThemePicture.layers(t.config).values.toSet() : const <String>{};
    final original = tv ? t.original : null;
    final same = original != null && canonicalJson(jsonDecode(utf8.decode(original))) == canonicalJson(config);
    return ThemePack(theme.manifest, {
      for (final e in theme.files.entries)
        if ((jpeg == null || (e.key != 'wallpaper.png' && !e.key.startsWith('wallpapers/'))) &&
            (saver == null || e.key != SaverKeys.photoFile) &&
            (!_glassFiles.contains(e.key) || keptGlass.contains(e.key)) &&
            !goneFonts.contains(e.key) &&
            !scene.contains(e.key))
          e.key: e.value,
      if (glass != null) ...{GlassLook.stripFile: glass.strip, GlassLook.rimFile: glass.rim},
      ClockGlass.file: ?clockGlass,
      'config.json': same ? original : _encode(config),
      'wallpaper.jpg': ?jpeg,
      SaverKeys.photoFile: ?saver,
      for (final f in FontKeys.appFilesFor(config))
        if (!tv || !t.files.containsKey(f)) f: ?_fontBytes[f],
      for (final f in FontKeys.ownFilesFor(config))
        if (OwnFonts.bytesOf(f) case final b?) f: Uint8List.fromList(b),
      ...watch.files,
    }, fromTv: tv);
  }

  /// The glass pictures: only those made for the look as it is now go, never the theme's own for another look.
  static const _glassFiles = {GlassLook.stripFile, GlassLook.rimFile, ClockGlass.file};

  String _key() =>
      _keyOf(theme.manifest.id, _mine, watch.config, photo: photo, saver: _sentSaverPhoto, cutOuts: watch.cutOutMarks);

  static String _keyOf(
    String themeId,
    Map<String, Object> mine,
    Map<String, Object> watch, {
    ThemePhoto? photo,
    ThemePhoto? saver,
    Map<String, String> cutOuts = const {},
  }) =>
      '$themeId:${canonicalJson(mine)}:${_watchJson[watch] ??= canonicalJson(watch)}'
      '${photo == null ? '' : ':photo ${_photoMark(photo)}'}${saver == null ? '' : ':saver ${_photoMark(saver)}'}'
      '${cutOuts.isEmpty ? '' : ':cut-outs ${canonicalJson(cutOuts)}'}';

  /// The lists' JSON, made once for each config they make.
  static final _watchJson = Expando<String>();

  static String _photoMark(ThemePhoto p) => '${p.id} ${p.crop}';

  /// Whether the TV shows something other than what's on screen here: the theme, or the TV's 12 or 24-hour setting.
  bool get unsent => _key() != _onTv || timeUnsent;

  void _changedLocally() {
    _rev++;
    if (send != SendState.sending) {
      send = SendState.idle;
      sendMessage = null;
    }
    notifyListeners();
  }

  /// Puts the theme as edited on the TV. When the TV has something else by now than what was last read from it,
  /// nothing is written and [changedOnTv] says what; [anyway] puts it on over that.
  Future<void> putOnTv({bool anyway = false}) async {
    if (send == SendState.sending || tvLoad == TvLoad.reading || tvLoad == TvLoad.opening || _refreshing) return;
    if (_base == null && tvLoad != TvLoad.ready && setup.canReadTvTheme && !await loadFromTv()) {
      send = SendState.failed;
      sendMessage = loadProblem;
      notifyListeners();
      return;
    }
    send = SendState.sending;
    sendMessage = null;
    changedOnTv = null;
    notifyListeners();
    // A photo goes as the picture made for its crop: made now if the crop has only just settled.
    final p = photo;
    for (final (slot, ph) in [(PhotoSlot.wallpaper, p), (PhotoSlot.screensaver, _sentSaverPhoto)]) {
      if (ph == null || ph.ready) continue;
      ph.moving = false;
      await _prepare(ph, _slotKey(theme.manifest.id, slot));
      if (!ph.ready) {
        send = SendState.failed;
        sendMessage = ph.problem ?? 'The photo couldn\'t be prepared for the TV.';
        notifyListeners();
        return;
      }
    }
    await watch.settled();
    try {
      await loadFonts();
    } catch (e) {
      setup.log.add('editor: a font couldn\'t be read: $e');
      send = SendState.failed;
      sendMessage = 'A font couldn\'t be read. Choose it again on the Fonts page.';
      notifyListeners();
      return;
    }
    // A cut-out moved while the fonts were read is made again.
    if (watch.cutOutsMissing) await watch.settled();
    // Last, so nothing is awaited between them and the draft: the glass made for the wallpaper and look as they are.
    await glassReady();
    if (glassMissing) {
      setup.log.add('editor: not sent, the glass pictures for this look couldn\'t be made');
      send = SendState.failed;
      sendMessage = 'The glass couldn\'t be made for this wallpaper. Try Put on TV again.';
      notifyListeners();
      return;
    }
    if (watch.cutOutsMissing) {
      setup.log.add('editor: not sent, a cut-out isn\'t made for the TV');
      send = SendState.failed;
      sendMessage = 'A cut-out couldn\'t be made for the TV. Try Put on TV again.';
      notifyListeners();
      return;
    }
    final cutOuts = watch.cutOutMarks;
    final key = _key();
    final sent = _sentConfig(), before = _onTvConfig;
    final changed = before == null
        ? 'the whole theme'
        : [
            for (final k in {...before.keys, ...sent.keys})
              if (jsonEncode(before[k]) != jsonEncode(sent[k])) k,
          ].join(', ');
    setup.log.add('editor: config.json changes: ${changed.isEmpty ? 'none' : changed}');
    if (p?.prepared case final pp?) {
      setup.log.add(
        'editor: wallpaper.jpg is a photo, 1920 x 1080, ${pp.jpeg.length ~/ 1024} KB at quality ${pp.quality}',
      );
    }
    for (final f in FontKeys.ownFilesFor(sent)) {
      // Its size only: the file's name and the font's never go to the log.
      setup.log.add('editor: $f is a font of the person\'s own, ${(OwnFonts.bytesOf(f)?.length ?? 0) ~/ 1024} KB');
    }
    if (_sentSaverPhoto?.prepared case final sp?) {
      setup.log.add(
        'editor: ${SaverKeys.photoFile} is a photo, 1920 x 1080, ${sp.jpeg.length ~/ 1024} KB at quality ${sp.quality}',
      );
    }
    final use24h = timeUnsent ? _use24h : null;
    final sentPack = draft();
    if (use24h != null) setup.log.add('editor: the TV\'s clock to ${use24h ? 24 : 12}-hour time');
    final base = _base;
    final r = await setup.putThemeOnTv(
      sentPack,
      use24h: use24h,
      keepOwnFontsIn: fontPlacesToKeep,
      expect: anyway || base == null ? null : TvTheme.mark(base.sums),
    );
    if (r.changed) {
      await _seeWhatChanged(base!);
      return;
    }
    final error = r.error;
    if (error == null) {
      // The TV's own list of titles taken off there: they are off this one, or on it again on purpose.
      if (r.sums?.containsKey(TvTheme.removedFile) ?? false) await setup.clearTvWatchlistRemovals();
      _onTv = key;
      _onTvTheme = theme.manifest.id;
      _onTvPhotos = {
        if (p != null) PhotoSlot.wallpaper: _photoMark(p),
        if (_sentSaverPhoto case final sp?) PhotoSlot.screensaver: _photoMark(sp),
      };
      final now = _onTvConfig = r.keptFonts.isEmpty
          ? sent
          : {
              ...sent,
              FontKeys.fonts: {if (sent[FontKeys.fonts] case final Map f) ...f, ...r.keptFonts},
            };
      if (r.sums case final sums?) {
        _base = TvTheme(
          package: setup.env.launcher.package,
          sums: {...sums}..remove(TvTheme.removedFile),
          configBytes: _encode(now),
        );
        // The next launch opens on it: its config as the TV has it, and the files this device may keep.
        for (final e in sentPack.sums.entries) {
          if (sums[e.key] == e.value && e.key != 'config.json' && !TvThemeReader.personal(e.key)) {
            setup.fileCache.write(e.value, sentPack.files[e.key]!);
          }
        }
        setup.rememberTheme(_base!);
      } else {
        setup.themeReplaced();
      }
      if (setup.tvId case final id?) watch.sentTo(id, now, cutOuts: cutOuts);
    }
    send = error == null ? SendState.sent : SendState.failed;
    sendMessage = error ?? keptFontsLine(r.keptFonts.keys);
    notifyListeners();
  }

  /// Put on TV wrote nothing: reads what the TV has now, to say what changed.
  Future<void> _seeWhatChanged(TvTheme base) async {
    var words = const <String>[];
    try {
      words = (await setup.lookAtTvTheme())?.changesSince(base) ?? const [];
    } catch (_) {}
    setup.log.add('editor: not sent, changed on the TV: ${words.join(', ')}');
    changedOnTv = words;
    send = SendState.idle;
    if (!_disposed) notifyListeners();
  }

  /// The font places the person hasn't chosen a font for in this theme since the app started: where a font of their
  /// own already on the TV is kept by Put on TV.
  Set<String> get fontPlacesToKeep => {
    for (final p in FontPlace.values)
      if (!(_fontsChosen[theme.manifest.id]?.contains(p) ?? false)) p.key,
  };

  /// The font places chosen here (a font, an own font's weight, or Remove), per theme.
  final Map<String, Set<FontPlace>> _fontsChosen = {};

  void _choseFont(FontPlace p) => _fontsChosen.putIfAbsent(theme.manifest.id, () => {}).add(p);

  /// The one line Put on TV says when it kept an own font already on the TV, or null when it kept none.
  static String? keptFontsLine(Iterable<String> placeKeys) {
    final names = [
      for (final p in FontPlace.values)
        if (placeKeys.contains(p.key))
          switch (p) {
            FontPlace.clock => 'the clock',
            FontPlace.line => 'the date and weather',
            FontPlace.labels => 'app names',
            FontPlace.taglines => 'the line above the dock',
          },
    ];
    if (names.isEmpty) return null;
    final where = names.length == 1
        ? names.single
        : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
    return 'On your TV now. Your own font already on the TV stays for $where.';
  }

  // ---- Clock ----

  /// The clock as edited.
  ClockLook get clockLook => _derived.clock;

  ClockLook get _baseClock => ClockLook.fromConfig(theme.config);

  void _setInt(String key, int value, int base, String what) {
    setup.log.mark('clock: $what $value');
    _setValue<int>(key, value, base, same: (a, b) => a == b);
  }

  /// Whether the TV has inputs for the launcher's Inputs pill to list, with the theme as edited (the launcher hides the
  /// pill when there are none). True when no TV has been read, as on a look around without one.
  bool get tvHasInputs => setup.profile?.info.hasInputs(config) ?? true;

  /// Where the big clock may go, for the clock and the theme as edited: worked out again only when something changes.
  ClockRoom get clockRoom {
    final r = _room, inputs = tvHasInputs, apps = this.apps;
    if (r != null && r.rev == _rev && identical(r.theme, theme) && r.inputs == inputs && identical(r.apps, apps)) {
      return r.room;
    }
    final room = ClockRoom.of(config, inputs: inputs, appNames: apps.map((a) => a.name));
    return (_room = (rev: _rev, theme: theme, inputs: inputs, apps: apps, room: room)).room;
  }

  ({int rev, ThemePack theme, bool inputs, List<MiniApp> apps, ClockRoom room})? _room;

  /// The biggest size the Size slider may reach where the clock is now, or null when nothing would be clear there.
  int? get clockSizeLimit => clockRoom.largestSize(clockLook.top);

  /// The highest place the Position slider may reach at the clock's size.
  int get clockTopLimit => clockRoom.clearTop(clockLook.size);

  /// The lowest place the Position slider may reach at the clock's size: above the line over the dock.
  int get clockBottomLimit => clockRoom.clearBottom(clockLook.size);

  /// The big clock (or its date line) reaches the top bar or the line above the dock: only ever a theme's own place,
  /// or something that made the line or the name longer (the weather, a font, the TV's apps).
  bool get clockNotClear => clockLook.big && !clockRoom.clear(clockLook.size, clockLook.top);

  /// Where [moveClockClear] would put the clock.
  ({int size, int top}) get clockClearPlace => clockRoom.nearestClear(clockLook.size, clockLook.top);

  void setClockSize(int v) {
    final limit = clockSizeLimit;
    _setInt(ClockKeys.size, limit == null ? v : math.min(v, limit), _baseClock.size, 'size');
  }

  void setClockTop(int v) =>
      _setInt(ClockKeys.top, math.min(math.max(v, clockTopLimit), clockBottomLimit), _baseClock.top, 'top');

  /// Whether the mini TV marks the top bar's room: on the Clock page with the big clock, and on the Weather page when
  /// the weather's longer line reaches the bar.
  bool get miniTvClockLimit =>
      clockLook.big && (page == EditorPage.clock || (page == EditorPage.weather && clockNotClear));

  /// Moves the big clock just far enough to clear the top bar and the line above the dock, keeping its size when some
  /// place is clear at that size, else making it as small as it has to be.
  void moveClockClear() {
    if (!clockNotClear) return;
    final to = clockClearPlace;
    if (to.size != clockLook.size) _setInt(ClockKeys.size, to.size, _baseClock.size, 'size, to fit');
    _setInt(ClockKeys.top, to.top, _baseClock.top, 'top, clear');
  }

  void setClockOpacity(int v) => _setInt(ClockKeys.opacity, v, _baseClock.opacity, 'opacity');

  /// Whether the big clock's digits are glass (big_clock_glass): the wallpaper seen through them, blurred.
  bool get clockGlass => ClockGlass.wanted(config);

  /// Glass digits on or off: big_clock_glass names the picture this app makes (glass_maker.dart), or is empty.
  void setClockGlass(bool on) {
    setup.log.mark('clock: glass digits ${on ? 'on' : 'off'}');
    _put(ClockGlass.key, on ? ClockGlass.file : '', theme.config[ClockGlass.key] ?? '');
    _changedLocally();
  }

  /// The big clock in the middle, or the small one at the top left. The clock's font stays the one shown, and a date
  /// line font chosen stays too: where the two clocks' defaults differ, fonts says it.
  void setBigClock(bool big) {
    // The clock keeps the font it shows; the date line keeps one only when it was chosen, else each clock's own
    // line (Outfit beside the small clock, Inter over the big one) shows.
    final clockFont = fontLook.shown(FontPlace.clock), lineFont = fontLook[FontPlace.line];
    setup.log.mark('clock: ${big ? 'big, in the middle' : 'small, top left'}');
    _put(ClockKeys.big, big, _baseClock.big);
    _putFont(FontPlace.clock, clockFont, big: big);
    if (lineFont != null) _putFont(FontPlace.line, lineFont, big: big);
    _changedLocally();
    // The launcher's own place (16 %) puts the date line level with the top bar: start where it's clear.
    if (big && clockNotClear) moveClockClear();
  }

  /// The greeting and the date beside the small clock (clock_only off).
  void setGreetingAndDate(bool shown) {
    setup.log.mark('clock: greeting and date ${shown ? 'on' : 'off'}');
    _setValue<bool>(ClockKeys.clockOnly, !shown, _baseClock.clockOnly, same: (a, b) => a == b);
  }

  /// The clock's font, as the Fonts page sets it.
  void setClockFont(TvFont font) => setPlaceFont(FontPlace.clock, PlaceFont(font));

  /// Sets [key] to [value] in the overrides, or drops it when that's what the theme has; no notification.
  void _put(String key, Object value, Object base) {
    if (jsonEncode(value) == jsonEncode(base)) {
      _mine.remove(key);
    } else {
      _mine[key] = value;
    }
  }

  Object? _themeFontEntry(FontPlace place) {
    final f = theme.config[FontKeys.fonts];
    return f is Map ? f[place.key] : null;
  }

  /// The theme's own font for [place], to go back to; null when it names none of its own.
  PlaceFont? themeFontIn(FontPlace place) {
    final f = FontKeys.pickOf(theme.config[FontKeys.fonts], place);
    return f?.font == TvFont.theme ? f : null;
  }

  /// fonts with its [place] for [font] on the [big] or small clock, its other places as they are. The theme's own
  /// font keeps the theme's entry.
  void _putFont(FontPlace place, PlaceFont font, {required bool big}) {
    final current = config[FontKeys.fonts];
    final enc = font.font == TvFont.theme ? _themeFontEntry(place) : FontKeys.encode(font, place, big: big);
    final next = <String, Object?>{
      if (current is Map)
        for (final e in current.entries)
          if (e.key is String && e.key != place.key) e.key as String: e.value,
      place.key: ?enc,
    };
    final base = theme.config[FontKeys.fonts];
    if (next.isEmpty && base == null) {
      _mine.remove(FontKeys.fonts);
    } else {
      _put(FontKeys.fonts, next, base ?? const <String, Object?>{});
    }
  }

  /// 12 or 24-hour time as chosen here; null leaves the TV's own setting as it is.
  bool? _use24h;

  /// The TV's clocks in 24-hour time, as chosen here or as the TV has it; null when neither says (the TV then goes by
  /// its language, which the mini TV takes from this device).
  bool? get use24h => _use24h ?? (setup.demo ? null : setup.tvUses24h);

  void setUse24h(bool v) {
    setup.log.mark('clock: ${v ? 24 : 12}-hour time');
    _use24h = v;
    _changedLocally();
  }

  /// Whether the 12 or 24-hour choice differs from what the TV has.
  bool get timeUnsent => !setup.demo && _use24h != null && _use24h != setup.tvUses24h;

  // ---- Fonts ----

  /// Every place's font as edited.
  FontLook get fontLook => _derived.fonts;

  /// Sets [place] to [font]. A free font or an own one the theme already has; the theme's own font only where the theme has it.
  void setPlaceFont(FontPlace place, PlaceFont font) {
    if (font.font == TvFont.theme && themeFontIn(place) != font) return;
    if (font.font == TvFont.clockDigits && place != FontPlace.clock) return;
    if (font.font == TvFont.own && !ownFonts.contains(font.file)) return;
    // Only the kind goes to the log: never an own font's name.
    setup.log.mark('fonts: ${place.key} ${font.font.name}');
    _choseFont(place);
    fontProblem = null;
    _putFont(place, font, big: clockLook.big);
    _changedLocally();
  }

  /// The person's own fonts read for each theme, by their path in it, in the order they were added.
  final Map<String, List<String>> _own = {};

  /// The edited theme's own fonts.
  List<String> get ownFonts => [
    ..._own[theme.manifest.id] ?? const <String>[],
    // A font this app sent earlier that the theme's config still names (only ever from this session).
    for (final f in FontKeys.ownFilesFor(config))
      if (!(_own[theme.manifest.id]?.contains(f) ?? false) && OwnFonts.bytesOf(f) != null) f,
  ];

  /// Reading a font of the person's own: true while it's checked and loaded, for which place, and what was wrong with
  /// the last one, said under that place.
  bool openingFont = false;
  FontPlace? fontPlace;
  String? fontProblem;

  /// Shows [message] under [place], as when the picker itself failed.
  void showFontProblem(String? message, FontPlace place) {
    fontProblem = message;
    fontPlace = place;
    notifyListeners();
  }

  /// Checks [bytes] as a font (core/font_file.dart: what's in the file, never its name), loads it for the mini TV and
  /// uses it for [place]. Refused, the page says why and nothing changes.
  Future<void> addOwnFont(Uint8List bytes, FontPlace place) async {
    if (openingFont) return;
    openingFont = true;
    fontPlace = place;
    fontProblem = null;
    notifyListeners();
    final FontFileInfo info;
    try {
      info = FontFile.inspect(bytes);
    } on FontProblem catch (e) {
      setup.log.add('fonts: own font refused (${bytes.length ~/ 1024} KB): ${e.message}');
      openingFont = false;
      fontProblem = e.message;
      if (!_disposed) notifyListeners();
      return;
    }
    try {
      if (OwnFonts.bytesOf(info.path) == null) {
        await (FontLoader(OwnFonts.familyOf(info.path))..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        OwnFonts.remember(info, Uint8List.fromList(bytes));
      }
    } catch (e) {
      setup.log.add('fonts: own font not loaded: $e');
      openingFont = false;
      fontProblem = 'This font couldn\'t be opened. Choose another .ttf or .otf file.';
      if (!_disposed) notifyListeners();
      return;
    }
    openingFont = false;
    if (_disposed) return;
    // Sizes and kinds only: the file's name and the font's family never go to the log.
    setup.log.add(
      'fonts: own font added, ${info.bytes ~/ 1024} KB, ${info.openType ? 'OpenType' : 'TrueType'}, '
      '${info.glyphs} glyphs${info.weight == null ? '' : ', variable weight'}',
    );
    final list = _own.putIfAbsent(theme.manifest.id, () => []);
    if (!list.contains(info.path)) list.add(info.path);
    setPlaceFont(place, OwnFonts.pick(info.path));
  }

  /// The weight [place]'s own variable font is drawn at, always written (OwnFonts.pick).
  void setOwnWeight(FontPlace place, double weight) {
    final f = fontLook[place];
    if (f == null || f.font != TvFont.own) return;
    final w = OwnFonts.infoOf(f.file!)?.weight;
    if (w == null) return;
    final v = weight.clamp(w.min, w.max).roundToDouble();
    setup.log.mark('fonts: ${place.key} weight ${v.round()}');
    _choseFont(place);
    _putFont(
      place,
      PlaceFont(TvFont.own, file: f.file, axes: {...f.axes, 'wght': v}),
      big: clockLook.big,
    );
    _changedLocally();
  }

  /// Roboto Flex Tall's width or weight for [place]: always at the clock's optical size, sent as a file with its axes.
  void setFlexAxes(FontPlace place, {double? width, double? weight}) {
    final f = fontLook[place];
    if (f == null || !f.flexAxes) return;
    final axes = RobotoFlexAxes.of(width ?? f.axes['wdth'] ?? 100, weight ?? f.axes['wght'] ?? 400);
    setup.log.mark('fonts: ${place.key} Roboto Flex width ${axes['wdth']!.round()} weight ${axes['wght']!.round()}');
    _choseFont(place);
    _putFont(place, PlaceFont(TvFont.robotoFlex, axes: axes), big: clockLook.big);
    _changedLocally();
  }

  /// Takes [path] out of the theme: every place that used it goes back to the launcher's own font.
  void removeOwnFont(String path) {
    setup.log.mark('fonts: own font removed');
    for (final p in FontPlace.values) {
      if (fontLook[p]?.file == path) {
        _putFont(p, FontKeys.fallback(p, big: clockLook.big), big: clockLook.big);
        _choseFont(p);
      }
    }
    _own[theme.manifest.id]?.remove(path);
    _changedLocally();
  }

  // ---- Screensaver ----

  /// The screensaver as edited.
  SaverLook get saverLook => _derived.saver;

  SaverLook get _themeSaver => SaverLook.fromConfig(theme.config);

  /// The screensaver on or off: on, it starts after the theme's own wait, else 5 minutes.
  void setSaverOn(bool on) {
    setup.log.mark('screensaver: ${on ? 'on' : 'off'}');
    final themeMinutes = _themeSaver.minutes;
    _setValue<int>(
      SaverKeys.minutes,
      on ? (themeMinutes > 0 ? themeMinutes : SaverKeys.minutesWhenOn) : 0,
      themeMinutes,
      same: (a, b) => a == b,
    );
  }

  void setSaverMinutes(int minutes) {
    setup.log.mark('screensaver: after $minutes min');
    _setValue<int>(
      SaverKeys.minutes,
      minutes.clamp(1, SaverKeys.minutesMax),
      _themeSaver.minutes,
      same: (a, b) => a == b,
    );
  }

  /// What the screensaver shows. The photo needs one: [SaverShows.photo] without one does nothing (the page opens the
  /// picker, and the photo sets it once opened).
  void setSaverShows(SaverShows shows) {
    switch (shows) {
      case SaverShows.clock:
        // With the big clock on Home, a clock screensaver would draw a second clock over it: the launcher leaves the
        // big clock out of the fade (fadingViews). clock_weather is the clock too; it stays as the theme has it.
        if (saverClockBlocked) return;
        if (!saverLook.showsClock) _setSaverMode('clock');
      case SaverShows.wallpaper:
        _setSaverMode('wallpaper');
      case SaverShows.photo:
        if (photoIn(PhotoSlot.screensaver) != null) _setSaverMode('slideshow');
    }
  }

  /// The Home clock is big, so the screensaver's clock isn't offered: the big clock stays on screen behind it.
  bool get saverClockBlocked => clockLook.big;

  /// Both clocks at once (a theme with both, or the big clock chosen after the screensaver's clock): the launcher
  /// would draw the screensaver's clock over the big one.
  bool get doubleClock => clockLook.big && saverLook.on && saverLook.showsClock;

  /// The way out of [doubleClock]: the screensaver shows the wallpaper.
  void useWallpaperSaver() => _setSaverMode('wallpaper');

  void _setSaverMode(String mode) {
    setup.log.mark('screensaver: shows $mode');
    _setValue<String>(SaverKeys.shows, mode, _themeSaver.mode, same: (a, b) => a == b);
  }

  void setSaverDim(int percent) {
    setup.log.mark('screensaver: dim $percent%');
    _setValue<int>(SaverKeys.dim, percent.clamp(0, SaverKeys.dimMax), _themeSaver.dim, same: (a, b) => a == b);
  }

  /// Bumped when the wake animation changes, so the mini TV wakes once to show it.
  int wakeShown = 0;

  void setWakeAnimation(bool on) {
    setup.log.mark('screensaver: wake animation ${on ? 'on' : 'off'}');
    wakeShown++;
    _setValue<bool>(SaverKeys.wake, on, _themeSaver.wake, same: (a, b) => a == b);
  }

  /// The remote button that can show the screensaver on this TV, or null where none is known.
  ({String name, int scancode})? get idleButton => setup.demo ? null : setup.profile?.idleButton;

  /// A few quick presses of [idleButton] show the screensaver (idle_key with its scancode).
  void setIdleKey(bool on) {
    final b = idleButton;
    if (on && b == null) return;
    setup.log.mark('screensaver: from the remote ${on ? 'on' : 'off'}');
    _put(SaverKeys.idleKey, on, _themeSaver.idleKey);
    if (on) {
      _put(SaverKeys.scancodes, [b!.scancode], theme.config[SaverKeys.scancodes] ?? const <int>[]);
    } else {
      _mine.remove(SaverKeys.scancodes);
    }
    _changedLocally();
  }

  void setIdlePresses(int n) {
    setup.log.mark('screensaver: $n presses');
    _setValue<int>(SaverKeys.presses, n, _themeSaver.presses, same: (a, b) => a == b);
  }

  /// What Preview on TV last said went wrong, if it did.
  String? previewProblem;

  /// Shows the TV's screensaver for a few seconds, after the playback check.
  Future<void> previewOnTv() async {
    previewProblem = null;
    notifyListeners();
    setup.log.mark('screensaver: preview on the TV');
    previewProblem = await setup.previewScreensaver();
    if (!_disposed) notifyListeners();
  }

  /// How warm the mini TV is drawn, on the Night light page: as warm as Night light gets, and whether as a tint.
  ({int warmth, bool tint})? get miniTvNight =>
      page == EditorPage.night && !monitorOpen ? (warmth: night.settings.warmth, tint: night.tint) : null;

  /// Whether the mini TV shows the screensaver: on the Screensaver page, while there is one to show.
  bool get miniTvIdle => page == EditorPage.screensaver && (saverLook.on || saverLook.idleKey);

  /// The screensaver's photo while it's being cropped, drawn straight from the photo.
  ({ui.Image image, ui.Rect src, bool live})? get miniTvSaverPhoto {
    if (saverLook.mode != 'slideshow') return null;
    final p = photoIn(PhotoSlot.screensaver);
    if (p == null) return null;
    return (image: p.source.image, src: p.crop.rectIn(p.source.size), live: p.moving);
  }

  // ---- Weather ----

  /// The weather as edited.
  WeatherLook get weatherLook => WeatherLook.fromConfig(config);

  WeatherLook get _themeWeather => WeatherLook.fromConfig(theme.config);

  /// Where places are looked up: Open-Meteo, as the launcher does. Tests put their own here.
  static PlaceSearch placeSearch = OpenMeteoPlaces().search;

  /// The last place chosen here, per theme, so turning the weather off and on again keeps it.
  final Map<String, String> _lastCity = {};

  /// The weather on Home: on uses the place chosen before (here, or the theme's own); false when there is none yet,
  /// and the page asks for one.
  bool setWeatherOn(bool on) {
    if (!on) {
      setup.log.add('weather: off');
      _setValue<String>(WeatherKeys.city, '', _themeWeather.city, same: (a, b) => a == b);
      return true;
    }
    final city = _lastCity[theme.manifest.id] ?? _themeWeather.city;
    if (city.isEmpty) return false;
    setup.log.add('weather: on');
    _setValue<String>(WeatherKeys.city, city, _themeWeather.city, same: (a, b) => a == b);
    return true;
  }

  /// What the place search shows: what was typed, what was found, and whether it's still looking.
  String placeQuery = '';
  List<WeatherPlace> places = const [];
  bool searching = false;

  /// A place being checked against the launcher's lookup.
  WeatherPlace? checking;

  /// Why the search or the check didn't work, in words.
  String? placeProblem;
  Timer? _searchTimer;
  int _searchId = 0;

  /// Looks [query] up a moment after typing stops. Two letters at least.
  void searchPlaces(String query) {
    placeQuery = query;
    placeProblem = null;
    _searchTimer?.cancel();
    final q = query.trim();
    final id = ++_searchId;
    if (q.length < 2) {
      places = const [];
      searching = false;
      notifyListeners();
      return;
    }
    searching = true;
    notifyListeners();
    _searchTimer = Timer(const Duration(milliseconds: 400), () async {
      List<WeatherPlace> found = const [];
      String? problem;
      try {
        found = await placeSearch(q);
        if (found.isEmpty) problem = 'No place called "$q" was found. Try the city\'s name in English.';
      } on PlaceSearchFailed catch (e) {
        problem = e.message;
      } catch (e) {
        problem = 'The search didn\'t work. Try again in a moment.';
      }
      if (_disposed || id != _searchId) return;
      // Neither what was typed nor what was found goes to the log: a place says where someone lives.
      setup.log.add('weather: search ${problem == null ? 'found ${found.length}' : 'found nothing usable'}');
      places = found;
      searching = false;
      placeProblem = problem;
      notifyListeners();
    });
  }

  /// Uses [place]: written as the name that leads the launcher to it, checked with the launcher's own lookup.
  Future<void> choosePlace(WeatherPlace place) async {
    checking = place;
    placeProblem = null;
    notifyListeners();
    String? city;
    String? problem;
    try {
      city = await cityFor(place, placeSearch);
      if (city == null) {
        problem =
            'The TV would find another ${place.name} first, so this one can\'t be used. Choose a bigger place nearby.';
      }
    } on PlaceSearchFailed catch (e) {
      problem = e.message;
    } catch (_) {
      problem = 'The place couldn\'t be checked. Try again in a moment.';
    }
    if (_disposed) return;
    checking = null;
    placeProblem = problem;
    if (city != null) {
      setup.log.add('weather: a place chosen (${city.split(',').length} parts)');
      _lastCity[theme.manifest.id] = city;
      placeQuery = '';
      places = const [];
      _setValue<String>(WeatherKeys.city, city, _themeWeather.city, same: (a, b) => a == b);
    } else {
      notifyListeners();
    }
  }

  /// The weather under the screensaver's clock too (screensaver "clock_weather"), while it shows the clock.
  void setSaverWeather(bool on) {
    if (!saverLook.showsClock || saverClockBlocked) return;
    _setSaverMode(on ? WeatherKeys.saverMode : 'clock');
  }
}
