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
// The Clock page edits the launcher's clock keys (clock_look.dart): big_clock with its size, place and opacity,
// clock_only, and fonts.clock, which names a font the launcher bundles or one this app adds to the theme's fonts/ folder
// (Outfit for the big clock, the clock digits for the small one). 12 or 24-hour time is the TV's own setting, not the
// theme's: it's kept apart and set with Put on TV.
//
// The Screensaver page edits the idle fade's keys (idle_fade_minutes, screensaver, screensaver_dim, wake_animation,
// idle_key). Its photo goes through the Wallpaper page's pipeline (1920 x 1080, no EXIF) into screensaver/photo.jpg,
// sent only while the screensaver shows it.
//
// The big clock's size and place are kept clear of the launcher's top bar (clock_room.dart): the sliders stop where
// the clock or its date line would reach it, choosing the big clock puts it where it clears the bar, and a theme's own
// place that doesn't is shown with a way to move it.
//
// The Weather page edits weather_city (weather_look.dart): a place found by name with Open-Meteo's geocoding, as the
// launcher finds it (weather_places.dart), written only as the name the launcher needs. With the screensaver's big
// clock, the weather can show under it too (screensaver "clock_weather").
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui show Image, Rect, instantiateImageCodec;
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show ImageProvider, MemoryImage;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import '../core/theme_pack.dart';
import '../core/weather_places.dart';
import '../setup/setup_controller.dart';
import 'app_art_images.dart';
import 'app_colour.dart';
import 'clock_look.dart';
import 'clock_room.dart';
import 'home_look.dart';
import 'mini_apps.dart';
import 'wallpaper_photo.dart';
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
];

enum SendState { idle, sending, sent, failed }

/// The editor's pages: the theme and its Adjust controls, the dock's apps, the wallpaper, the clock and the screensaver.
enum EditorPage { theme, dock, wallpaper, clock, screensaver, weather }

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
  EditorController(this.setup) {
    // What setup just put on the TV counts as already there; a TV that kept its own theme has none of ours.
    _onTv = setup.keepingTheme ? null : _key();
    _onTvConfig = setup.keepingTheme ? null : _sentConfig();
    setup.addListener(_syncArt);
    _syncArt();
  }

  /// The TV's app pictures for the mini TV, decoded off the UI thread. None in demo mode: the launcher's own dock
  /// apps are shown as letter tiles there.
  final art = AppArtImages();

  void _syncArt() {
    final bytes = setup.demo ? const <String, Uint8List>{} : setup.appArt;
    art.update(bytes).then((changed) {
      if (changed) setup.log.mark('editor: ${art.images.length} app pictures shown');
    });
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    setup.removeListener(_syncArt);
    art.dispose();
    _prepareTimer?.cancel();
    _searchTimer?.cancel();
    // The editor fades out with its last frame still showing the photo: let go of it once that's over.
    for (final p in _photos.values) {
      _releaseLater(p.source);
    }
    _photos.clear();
    photoShown.dispose();
    super.dispose();
  }

  final SetupController setup;
  final Map<String, Map<String, Object>> _overrides = {};
  String? _onTv;

  SendState send = SendState.idle;
  String? sendMessage;

  /// The config.json the TV has from here (or from setup), to say what Put on TV changes.
  Map<String, Object?>? _onTvConfig;

  EditorPage page = EditorPage.theme;

  void showPage(EditorPage p) {
    if (p == page) return;
    page = p;
    notifyListeners();
  }

  /// Back from the Dock or Wallpaper page goes to the Theme page, the editor's top level. False when already there.
  bool backAPage() {
    if (page == EditorPage.theme) return false;
    showPage(EditorPage.theme);
    return true;
  }

  ThemePack get theme => setup.selectedTheme;
  Map<String, Object> get _mine => _overrides.putIfAbsent(theme.manifest.id, () => {});

  Object _raw(Adjustment a) => _mine[a.key] ?? theme.config[a.key] ?? a.fallback;

  /// What the control shows.
  Object valueOf(Adjustment a) {
    final v = _raw(a);
    return a.inverted && v is bool ? !v : v;
  }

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
    );
  }

  /// Any theme's config.json with the changes made to it here.
  Map<String, Object?> configOf(ThemePack t) => {...t.config, ...?_overrides[t.manifest.id]};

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

  /// The pixels behind the clock in the wallpaper shown: the photo's, or the theme's own (measured once, off a
  /// small decode). Null until known.
  Uint8List? get clockSamples {
    final p = photo;
    if (p != null) return p.prepared?.clock;
    final t = theme, id = t.manifest.id;
    final known = _themeClock[id];
    if (known != null || !_measuring.add(id)) return known;
    final bytes = t.files['wallpaper.jpg'] ?? t.files['wallpaper.png'];
    if (bytes == null) return _themeClock[id] = Uint8List(0);
    () async {
      try {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 960);
        final frame = await codec.getNextFrame();
        codec.dispose();
        _themeClock[id] = await clockSamplesOf(frame.image);
        frame.image.dispose();
      } catch (_) {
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
  Map<String, Object?> _sentConfig() => {
    ...theme.config,
    ..._mine,
    if (_photos.containsKey(theme.manifest.id)) 'wallpaper': true,
  };

  /// The screensaver's photo when it's to be sent: the screensaver shows the slideshow and there is one.
  ThemePhoto? get _sentSaverPhoto => saverLook.mode == 'slideshow' ? photoIn(PhotoSlot.screensaver) : null;

  /// The fonts this app adds to the theme's fonts/ folder, read from its assets once.
  static final Map<String, Uint8List> _fontBytes = {};

  /// Where fonts are read from; tests may put their own bundle here.
  static AssetBundle fontAssets = rootBundle;

  /// Reads the font files the edited theme needs, so [draft] has them; Put on TV waits for this.
  Future<void> loadFonts() => _loadFonts(_sentConfig());

  /// Reads the font files [config] needs into [_fontBytes].
  static Future<void> _loadFonts(Map<String, Object?> config) async {
    for (final f in ClockKeys.filesFor(config)) {
      if (_fontBytes.containsKey(f)) continue;
      final data = await fontAssets.load(ClockFont.files[f]!);
      _fontBytes[f] = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
  }

  /// The theme as edited: its files, with config.json carrying the changes, wallpaper.jpg the photo when there is
  /// one (prepared for its crop; Put on TV waits for that), screensaver/photo.jpg the screensaver's, and the clock's
  /// font from this app when the config names one.
  ThemePack draft() {
    final config = _sentConfig();
    final jpeg = photo?.prepared?.jpeg;
    final saver = _sentSaverPhoto?.prepared?.jpeg;
    return ThemePack(theme.manifest, {
      for (final e in theme.files.entries)
        if ((jpeg == null || e.key != 'wallpaper.png') && (saver == null || e.key != SaverKeys.photoFile))
          e.key: e.value,
      'config.json': Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(config))),
      'wallpaper.jpg': ?jpeg,
      SaverKeys.photoFile: ?saver,
      for (final f in ClockKeys.filesFor(config)) f: ?_fontBytes[f],
    });
  }

  String _key() {
    final p = photo, sp = _sentSaverPhoto;
    return '${theme.manifest.id}:${jsonEncode(Map.fromEntries([..._mine.entries]..sort((a, b) => a.key.compareTo(b.key))))}'
        '${p == null ? '' : ':photo ${p.id} ${p.crop}'}${sp == null ? '' : ':saver ${sp.id} ${sp.crop}'}';
  }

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

  Future<void> putOnTv() async {
    if (send == SendState.sending) return;
    send = SendState.sending;
    sendMessage = null;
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
    try {
      await loadFonts();
    } catch (e) {
      setup.log.add('editor: the clock\'s font couldn\'t be read: $e');
      send = SendState.failed;
      sendMessage = 'The clock\'s font couldn\'t be read. Choose another font.';
      notifyListeners();
      return;
    }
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
    if (_sentSaverPhoto?.prepared case final sp?) {
      setup.log.add(
        'editor: ${SaverKeys.photoFile} is a photo, 1920 x 1080, ${sp.jpeg.length ~/ 1024} KB at quality ${sp.quality}',
      );
    }
    final use24h = timeUnsent ? _use24h : null;
    if (use24h != null) setup.log.add('editor: the TV\'s clock to ${use24h ? 24 : 12}-hour time');
    final error = await setup.putThemeOnTv(draft(), use24h: use24h);
    send = error == null ? SendState.sent : SendState.failed;
    sendMessage = error;
    if (error == null) {
      _onTv = key;
      _onTvConfig = sent;
    }
    notifyListeners();
  }

  // ---- Clock ----

  /// The clock as edited.
  ClockLook get clockLook => _derived.clock;

  ClockLook get _baseClock => ClockLook.fromConfig(theme.config);

  void _setInt(String key, int value, int base, String what) {
    setup.log.mark('clock: $what $value');
    _setValue<int>(key, value, base, same: (a, b) => a == b);
  }

  /// Where the big clock may go, for the clock and the theme as edited: worked out again only when something changes.
  ClockRoom get clockRoom {
    final r = _room;
    if (r != null && r.rev == _rev && identical(r.theme, theme)) return r.room;
    return (_room = (rev: _rev, theme: theme, room: ClockRoom.of(config))).room;
  }

  ({int rev, ThemePack theme, ClockRoom room})? _room;

  /// The biggest size the Size slider may reach where the clock is now, or null when nothing would be clear there.
  int? get clockSizeLimit => clockRoom.largestSize(clockLook.top);

  /// The highest place the Position slider may reach at the clock's size.
  int get clockTopLimit => clockRoom.clearTop(clockLook.size);

  /// The big clock (or its date line) reaches the top bar: only ever a theme's own place, or the weather made the
  /// line longer.
  bool get clockReachesTopBar => clockLook.big && !clockRoom.clear(clockLook.size, clockLook.top);

  void setClockSize(int v) {
    final limit = clockSizeLimit;
    _setInt(ClockKeys.size, limit == null ? v : math.min(v, limit), _baseClock.size, 'size');
  }

  void setClockTop(int v) => _setInt(ClockKeys.top, math.max(v, clockTopLimit), _baseClock.top, 'top');

  /// Whether the mini TV marks the top bar's room: on the Clock page with the big clock, and on the Weather page when
  /// the weather's longer line reaches the bar.
  bool get miniTvClockLimit =>
      clockLook.big && (page == EditorPage.clock || (page == EditorPage.weather && clockReachesTopBar));

  /// Moves the big clock down just far enough to clear the top bar, keeping its size.
  void moveClockClear() {
    if (!clockReachesTopBar) return;
    _setInt(ClockKeys.top, clockTopLimit, _baseClock.top, 'top, clear of the top bar');
  }

  void setClockOpacity(int v) => _setInt(ClockKeys.opacity, v, _baseClock.opacity, 'opacity');

  /// The big clock in the middle, or the small one at the top left. The font stays the one shown: where the two
  /// clocks' defaults differ, fonts.clock says it.
  void setBigClock(bool big) {
    final font = clockLook.font;
    setup.log.mark('clock: ${big ? 'big, in the middle' : 'small, top left'}');
    _put(ClockKeys.big, big, _baseClock.big);
    _putFont(font, big: big);
    _changedLocally();
    // The launcher's own place (16 %) puts the date line level with the top bar: start where it's clear.
    if (big && clockReachesTopBar) moveClockClear();
  }

  /// The greeting and the date beside the small clock (clock_only off).
  void setGreetingAndDate(bool shown) {
    setup.log.mark('clock: greeting and date ${shown ? 'on' : 'off'}');
    _setValue<bool>(ClockKeys.clockOnly, !shown, _baseClock.clockOnly, same: (a, b) => a == b);
  }

  void setClockFont(ClockFont font) {
    if (font == ClockFont.theme) return;
    setup.log.mark('clock: font ${font.name}');
    _putFont(font, big: clockLook.big);
    _changedLocally();
  }

  /// Sets [key] to [value] in the overrides, or drops it when that's what the theme has; no notification.
  void _put(String key, Object value, Object base) {
    if (jsonEncode(value) == jsonEncode(base)) {
      _mine.remove(key);
    } else {
      _mine[key] = value;
    }
  }

  /// fonts with its clock place for [font] on the [big] or small clock, its other places as they are.
  void _putFont(ClockFont font, {required bool big}) {
    final current = config[ClockKeys.fonts];
    final enc = font == ClockFont.theme
        ? (current is Map ? current[ClockKeys.clockPlace] : null)
        : ClockKeys.encode(font, big: big);
    final next = <String, Object?>{
      if (current is Map)
        for (final e in current.entries)
          if (e.key is String && e.key != ClockKeys.clockPlace) e.key as String: e.value,
      ClockKeys.clockPlace: ?enc,
    };
    final base = theme.config[ClockKeys.fonts];
    if (next.isEmpty && base == null) {
      _mine.remove(ClockKeys.fonts);
    } else {
      _put(ClockKeys.fonts, next, base ?? const <String, Object?>{});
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
