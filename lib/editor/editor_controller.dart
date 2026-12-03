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
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui show Image, Rect, instantiateImageCodec;
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show ImageProvider, MemoryImage;
import 'package:flutter/scheduler.dart';

import '../core/theme_pack.dart';
import '../setup/setup_controller.dart';
import 'app_art_images.dart';
import 'app_colour.dart';
import 'home_look.dart';
import 'mini_apps.dart';
import 'wallpaper_photo.dart';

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

/// The editor's pages: the theme and its Adjust controls, the dock's apps, and the wallpaper.
enum EditorPage { theme, dock, wallpaper }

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
    _dropPhoto(theme.manifest.id);
    _mine.clear();
    _typing.removeWhere((k, _) => k.startsWith('${theme.manifest.id}/'));
    _changedLocally();
  }

  bool get hasOverrides => _mine.isNotEmpty || _photos.containsKey(theme.manifest.id);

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

  final Map<String, ThemePhoto> _photos = {};
  int _photoCount = 0;

  /// The edited theme's photo, if it has one.
  ThemePhoto? get photo => _photos[theme.manifest.id];

  /// Bumped when a theme's prepared photo changes, for what shows it outside the editor's own pages (the backdrop).
  final photoShown = ValueNotifier<int>(0);

  /// Opening a photo: true while it's read, and what went wrong if it couldn't be.
  bool openingPhoto = false;
  String? photoProblem;

  void showPhotoProblem(String? message) {
    photoProblem = message;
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

  /// Opens [bytes] as a photo for the edited theme, its largest 16:9 part in the middle to start with.
  Future<void> usePhoto(Uint8List bytes) async {
    if (openingPhoto) return;
    final id = theme.manifest.id;
    openingPhoto = true;
    photoProblem = null;
    notifyListeners();
    final PhotoSource source;
    try {
      source = await openPhoto(bytes);
    } on PhotoProblem catch (e) {
      setup.log.add('wallpaper: photo not opened: ${e.message}');
      openingPhoto = false;
      photoProblem = e.message;
      if (!_disposed) notifyListeners();
      return;
    } catch (e) {
      setup.log.add('wallpaper: photo not opened: $e');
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
      'wallpaper: photo opened, ${source.width} x ${source.height}, ${source.fileBytes ~/ 1024} KB, '
      'kept at ${source.image.width} x ${source.image.height}',
    );
    _dropPhoto(id);
    final p = _photos[id] = ThemePhoto(++_photoCount, source)..crop = const PhotoCrop().clampedTo(source.size);
    _changedLocally();
    unawaited(_prepare(p, id));
  }

  /// Moves or zooms the crop. [moving] while a finger or the mouse is still on it: the TV's picture is made once it
  /// settles.
  void setCrop(PhotoCrop crop, {bool moving = false}) {
    final p = photo;
    if (p == null) return;
    final c = crop.clampedTo(p.source.size);
    if (c == p.crop && p.moving == moving) return;
    p.crop = c;
    p.moving = moving;
    _changedLocally();
    if (!moving) _schedulePrepare(p, theme.manifest.id);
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
        'wallpaper: prepared ${prepared.jpeg.length ~/ 1024} KB at quality ${prepared.quality} in '
        '${sw.elapsedMilliseconds} ms${prepared.soft ? ' (small crop, may look soft)' : ''}',
      );
    } catch (e) {
      setup.log.add('wallpaper: preparing failed: $e');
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

  /// The theme as edited: its files, with config.json carrying the changes and wallpaper.jpg the photo when there is
  /// one (prepared for its crop; Put on TV waits for that).
  ThemePack draft() {
    final config = _sentConfig();
    final jpeg = photo?.prepared?.jpeg;
    return ThemePack(theme.manifest, {
      for (final e in theme.files.entries)
        if (jpeg == null || e.key != 'wallpaper.png') e.key: e.value,
      'config.json': Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(config))),
      'wallpaper.jpg': ?jpeg,
    });
  }

  String _key() {
    final p = photo;
    return '${theme.manifest.id}:${jsonEncode(Map.fromEntries([..._mine.entries]..sort((a, b) => a.key.compareTo(b.key))))}'
        '${p == null ? '' : ':photo ${p.id} ${p.crop}'}';
  }

  /// Whether the TV shows something other than what's on screen here.
  bool get unsent => _key() != _onTv;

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
    if (p != null && !p.ready) {
      p.moving = false;
      await _prepare(p, theme.manifest.id);
      if (!p.ready) {
        send = SendState.failed;
        sendMessage = p.problem ?? 'The photo couldn\'t be prepared for the TV.';
        notifyListeners();
        return;
      }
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
    final error = await setup.putThemeOnTv(draft());
    send = error == null ? SendState.sent : SendState.failed;
    sendMessage = error;
    if (error == null) {
      _onTv = key;
      _onTvConfig = sent;
    }
    notifyListeners();
  }
}
