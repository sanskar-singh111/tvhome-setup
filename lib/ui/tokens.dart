// Colours, radii, spacing and type for the whole app. Every value the design rules name lives here, so a screen never
// writes its own colour or size.
import 'package:flutter/widgets.dart';

abstract final class Palette {
  static const white = Color(0xFFFFFFFF);

  /// Text on the solid white primary button.
  static const ink = Color(0xFF0E121B);

  /// Laid over a bright wallpaper, at 0 to 22% (WallpaperTone decides how much).
  static const wallpaperDim = Color(0xFF000000);

  /// A field's example of what to type: faint on purpose, the one place text is less than full white, so an empty
  /// field never looks filled in.
  static const fieldHint = Color(0x73FFFFFF);

  /// Glass fill, rgba(16, 20, 30, a) with a between 0.38 and 0.46.
  static const glassTint = Color(0xFF10141E);
  static const glassOpacityMin = 0.38;
  static const glassOpacity = 0.42;
  static const glassOpacityMax = 0.46;

  /// Glass over a dark wallpaper: a lighter tint, rgba(40, 46, 60, 0.40), so the edge and the blur still show.
  static const glassOnDark = Color(0x66282E3C);

  /// Glass over the Night Wave's blurred copy: navy, rgba(10, 18, 40, 0.55), so cards read as blue glass.
  static const glassOnWave = Color(0x8C0A1228);

  /// The small dark glass the TV's status badge and the round three-dots button share, and its solid stand-in when the
  /// OS asks for reduced transparency.
  static const chip = Color(0x8C2C2E36);
  static const chipSolid = Color(0xFF34363F);

  /// The badge's dot: connected, on its way (or waiting for Allow), not connected.
  static const dotOn = Color(0xFF34C759);
  static const dotWaiting = Color(0xFFFFB020);
  static const dotOff = Color(0xFF9A9CA3);

  /// Used instead of glass when the OS asks for reduced transparency.
  static const glassSolid = Color(0xFF1B2130);

  /// Glass edge (white 17%, inside the 16 to 18% range) and its inner top highlight (white 20%).
  static const glassBorder = Color(0x2BFFFFFF);
  static const glassHighlight = Color(0x33FFFFFF);

  /// A card inside a glass panel. It is darker than the panel and has no blur of its own, so glass never sits on glass.
  static const cardFill = Color(0x2E000000);
  static const cardFillSelected = Color(0x1FFFFFFF);
  static const cardBorder = Color(0x24FFFFFF);
  static const cardBorderSelected = Color(0xE6FFFFFF);

  /// Secondary button outline, white at 38%.
  static const outline = Color(0x61FFFFFF);
  static const outlineHover = Color(0x99FFFFFF);

  /// A disabled control is its normal self at this opacity: never a grey fill of its own.
  static const disabledOpacity = 0.4;

  /// A switch's track when it's off.
  static const switchTrack = Color(0x33FFFFFF);

  /// A switch's track when it's on: Night Wave's edge blue, so On and Off differ in colour, not just in where the
  /// knob sits.
  static const switchOn = Color(0xFF4C86FF);

  /// A meter's fill when it's nearly full: above 80 % and above 90 %. Bright enough to stand out on glass, which
  /// [danger] (a fill behind white text) isn't.
  static const meterAmber = Color(0xFFFFB020);
  static const meterRed = Color(0xFFFF5247);

  /// Undo everything's confirm button.
  static const danger = Color(0xFFB3261E);
  static const dangerHover = Color(0xFFC4352C);

  /// Behind a dialog, on top of the blurred page.
  static const scrim = Color(0x73000000);

  /// The dotted path: a dot still to come, and the focus ring.
  static const pathTodo = Color(0x59FFFFFF);
  static const focusRing = Color(0xFFFFFFFF);

  /// The solid panel's fill expressed as glass, for code that wants both.
  static Color glass(double opacity) => glassTint.withValues(alpha: opacity.clamp(glassOpacityMin, glassOpacityMax));
}

abstract final class Radii {
  static const panel = 24.0; // 22 to 26
  static const card = 16.0; // 14 to 18
  static const button = 12.0;
  static const field = 12.0;
}

abstract final class Space {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const xxxl = 48.0;
}

abstract final class Sizes {
  static const minTap = 44.0;

  /// The TV's status badge.
  static const badge = 36.0;

  static const sidebar = 210.0;
  static const adjustPanel = 300.0;
  static const stepCard = 560.0;

  /// The phone's step bar: its height with the label, and the thickness of its line.
  static const stepBar = 44.0;
  static const stepBarLine = 3.0;
  static const blur = 20.0;
  static const saturation = 1.8;
  static const dialogBlur = 14.0;
}

/// Inter is a variable font, so every weight is also set on the wght axis; FontWeight alone doesn't move it everywhere.
abstract final class Type {
  static const family = 'Inter';

  static TextStyle _inter(
    double size,
    int weight, {
    double tracking = 0,
    double height = 1.4,
    Color color = Palette.white,
  }) => TextStyle(
    fontFamily: family,
    fontSize: size,
    fontWeight: FontWeight.values[(weight ~/ 100) - 1],
    fontVariations: [FontVariation.weight(weight.toDouble())],
    letterSpacing: tracking * size,
    height: height,
    color: color,
    decoration: TextDecoration.none,
  );

  /// Big titles: 36 to 44 px, 600, -0.02em.
  static final display = _inter(44, 600, tracking: -0.02, height: 1.1);
  static final title = _inter(36, 600, tracking: -0.02, height: 1.15);

  /// A title on a phone, where 36 px would wrap most titles.
  static final titleCompact = _inter(28, 600, tracking: -0.02, height: 1.2);

  /// Headings inside a panel, and labels on cards.
  static final heading = _inter(20, 600, tracking: -0.01, height: 1.25);
  static final label = _inter(15, 600, height: 1.3);

  /// Body: 14 to 15 px.
  static final body = _inter(15, 400, height: 1.5);
  static final bodySmall = _inter(14, 400, height: 1.45);
  static final mono = _inter(14, 500, height: 1.4).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  static final button = _inter(15, 600, height: 1.0);
}
