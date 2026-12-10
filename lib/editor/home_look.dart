// How the launcher reads a theme's config.json for its Home screen, for the mini TV. Same keys, same defaults
// (launcher res/values/config.xml), same rules as Config.java: a value of the wrong type, or a number outside the
// launcher's range, is ignored and the default stays (it isn't clamped), and background_color is always opaque.
import 'dart:ui' show Color;

import '../core/glass.dart';

class HomeLook {
  const HomeLook({
    this.background = const Color(0xFF000000),
    this.wallpaper = true,
    this.wallpaperDim = 0,
    this.columns = 5,
    this.rowsBelowDock = 0,
    this.dockOpacity = 100,
    this.dockRow = true,
    this.dockTitle = true,
    this.dockGlass = false,
    this.dockTaglines = const {},
    this.taglineCentered = false,
    this.ambientGlow = true,
    this.appGlow = false,
    this.glowStrength = -1,
    this.glowSize = 100,
    this.focusOvershoot = true,
    this.alwaysShowNames = false,
    this.showInputsPill = true,
    this.showNetworkPill = true,
    this.reorderButton = false,
    this.iconOnlyButtons = false,
    this.greetingName = '',
    this.animations = true,
    this.advancedEffects = false,
    this.glass = const GlassLook(),
  });

  final Color background;
  final bool wallpaper;

  /// wallpaper_dim: percent of black laid over the wallpaper as it's decoded (WallpaperPlayer), 0 to 90.
  final int wallpaperDim;
  final int columns, rowsBelowDock, dockOpacity;
  final bool dockRow, dockTitle, dockGlass;

  /// dock_taglines: package to its lines. The line above the dock is the focused app's first line, else its name.
  final Map<String, List<String>> dockTaglines;
  final bool taglineCentered;
  final bool ambientGlow, appGlow;

  /// glow_strength (-1 is the launcher's own strength) and glow_size in percent.
  final int glowStrength, glowSize;
  final bool focusOvershoot, alwaysShowNames;
  final bool showInputsPill, showNetworkPill, reorderButton, iconOnlyButtons;
  final String greetingName;
  final bool animations, advancedEffects;

  /// The glass dock (icon_dock and its panel) and top_buttons, read as the launcher reads them (core/glass.dart).
  final GlassLook glass;

  /// The buttons at the top right (top_buttons).
  bool get topButtons => glass.topButtons;

  /// The launcher's own focus zoom (AppAdapter.focusScale).
  double get focusScale => !animations ? 1 : (advancedEffects ? 1.12 : 1.10);

  /// [inputs]: whether the TV has anything for the Inputs pill to list (DeviceInfo.hasInputs); the launcher hides the
  /// pill when it hasn't, whatever the theme says.
  factory HomeLook.fromConfig(Map<String, Object?> c, {bool inputs = true}) {
    const d = HomeLook();
    bool b(String k, bool fallback) => c[k] is bool ? c[k] as bool : fallback;
    int i(String k, int fallback, int min, int max) {
      final v = c[k];
      if (v is! num) return fallback;
      final n = v.toInt();
      return n < min || n > max ? fallback : n;
    }

    String s(String k, String fallback) => c[k] is String ? (c[k] as String).trim() : fallback;
    return HomeLook(
      background: parseColor(c['background_color']) ?? d.background,
      wallpaper: b('wallpaper', true),
      wallpaperDim: i('wallpaper_dim', d.wallpaperDim, 0, 90),
      columns: i('columns', d.columns, 1, 8),
      rowsBelowDock: i('rows_below_dock', d.rowsBelowDock, 0, 3),
      dockOpacity: i('dock_opacity', d.dockOpacity, 30, 100),
      dockRow: b('dock_row', d.dockRow),
      dockTitle: b('dock_title', d.dockTitle),
      dockGlass: b('dock_glass', d.dockGlass),
      dockTaglines: _lines(c['dock_taglines']),
      taglineCentered: s('tagline_align', 'left') == 'center',
      ambientGlow: b('ambient_glow', d.ambientGlow),
      appGlow: b('app_glow', d.appGlow),
      glowStrength: i('glow_strength', d.glowStrength, 0, 100),
      glowSize: i('glow_size', d.glowSize, 50, 200),
      focusOvershoot: b('focus_overshoot', d.focusOvershoot),
      alwaysShowNames: b('always_show_names', d.alwaysShowNames),
      showInputsPill: inputs && b('show_inputs_pill', d.showInputsPill),
      showNetworkPill: b('show_network_pill', d.showNetworkPill),
      reorderButton: b('reorder_button', d.reorderButton),
      iconOnlyButtons: b('icon_only_buttons', d.iconOnlyButtons),
      greetingName: s('greeting_name', d.greetingName),
      animations: b('animations', d.animations),
      advancedEffects: b('advanced_effects', d.advancedEffects),
      glass: GlassLook.fromConfig(c),
    );
  }

  /// Android's Color.parseColor for the forms a theme uses (#RRGGBB, #AARRGGBB), made opaque as Config.color does.
  static Color? parseColor(Object? v) {
    if (v is! String) return null;
    final h = v.trim();
    if (!RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(h)) return null;
    return Color(int.parse(h.substring(h.length - 6), radix: 16) | 0xFF000000);
  }

  /// dock_taglines: {"package": ["line", ...]}, {"package": "line"}, or a list of "package=line".
  static Map<String, List<String>> _lines(Object? v) {
    if (v is List) {
      final out = <String, List<String>>{};
      for (final e in v.whereType<String>()) {
        final eq = e.indexOf('=');
        if (eq <= 0) continue;
        final pkg = e.substring(0, eq).trim(), line = e.substring(eq + 1).trim();
        if (pkg.isNotEmpty && line.isNotEmpty) out.putIfAbsent(pkg, () => []).add(line);
      }
      return out;
    }
    if (v is! Map) return const {};
    return {
      for (final e in v.entries)
        if (e.key is String && (e.key as String).trim().isNotEmpty)
          (e.key as String).trim(): switch (e.value) {
            final String s when s.trim().isNotEmpty => [s.trim()],
            final List<Object?> l => [
              for (final x in l)
                if (x is String && x.trim().isNotEmpty) x.trim(),
            ],
            _ => const <String>[],
          },
    }..removeWhere((_, l) => l.isEmpty);
  }

  /// The glow's strength as the launcher scales it (Screensaver.glowFactor): -1 is 1, 50 is 1.
  double get glowFactor => glowStrength < 0 ? 1 : glowStrength / 50;
}
