// Where the launcher puts things on its Home screen, worked out the way the launcher does it: in whole pixels on a
// 1920 x 1080 screen at density 2 (960 x 540 dp, the TV and tv-preview alike), with the same integer rounding.
//
// Sources, all in cleanyourtv/launcher: activity_main.xml (paddings, the header, the grid's frame), item_app.xml (a
// tile and its name), AppAdapter.tileWidthPx / tileHeightPx / itemHeightPx / cornerRadius, MainActivity's grid
// layout listener (how low the dock sits) and onTileFocused / showHero (the glass and the line above the dock),
// DockDecoration (the band behind the dock), and RecyclerView's GridLayoutManager (how a row is split into cells).
//
// Everything returned is in dp, the mini TV's drawing units.
import 'dart:math' as math;
import 'dart:ui';

import 'home_look.dart';

class HomeLayout {
  HomeLayout._({
    required this.columns,
    required this.cards,
    required this.names,
    required this.band,
    required this.bandRadius,
    required this.heroTop,
    required this.heroLeft,
    required this.cardRadius,
    required this.gridTop,
  });

  static const screen = Size(960, 540);
  static const density = 2.0;
  static const _w = 1920, _h = 1080;

  final int columns;

  /// Each tile's card, unzoomed: the dock row first (columns of them), then the rows below, as far as the screen goes.
  final List<Rect> cards;

  /// Where each card's name sits under it before its slide (item_app.xml; shown with always_show_names, or on focus
  /// in a plain grid).
  final List<Rect> names;

  /// The band behind the dock (DockDecoration), or null without one.
  final Rect? band;
  final double bandRadius;

  /// The top of the line above the dock for a given text height, and where it starts.
  final double Function(double lineHeight) heroTop;
  final double heroLeft;

  final double cardRadius;

  /// The grid's top edge: the band and the tiles are clipped there (the grid's wrapper clips).
  final double gridTop;

  /// The header: padding, then the greeting line (12sp) and the clock row (52sp, no font padding). Outfit's line is
  /// 1.26 em (ascent 1.0, descent 0.26), so 30 px and 131 px.
  static const headerTopPx = 52, greetingLinePx = 30, clockRowPx = 131;
  static const headerBottomPx = headerTopPx + greetingLinePx + clockRowPx;

  static int _round(double v) => v.round();

  /// RecyclerView's GridLayoutManager.calculateItemBorders: the remainder is spread one pixel at a time.
  static List<int> spanBorders(int spans, int total) {
    final b = List<int>.filled(spans + 1, 0);
    final size = total ~/ spans, rem = total % spans;
    var consumed = 0, extra = 0;
    for (var i = 1; i <= spans; i++) {
      var item = size;
      extra += rem;
      if (extra > 0 && spans - extra < rem) {
        item += 1;
        extra -= spans;
      }
      consumed += item;
      b[i] = consumed;
    }
    return b;
  }

  /// AppAdapter.tileWidthPx(inner, columns): the design size (180 dp) unless the cell is too narrow for the zoom.
  static int tileWidthPx(int inner, int columns) {
    final design = _round(180 * density);
    if (inner <= 0 || columns <= 0) return design;
    final cell = inner ~/ columns;
    final fit = ((cell - 12 * density) / 1.10).toInt();
    return math.max(_round(80 * density), math.min(design, fit));
  }

  /// The same, also fitting rows_below_dock rows under the dock into the grid's height.
  static int tileWidthFitPx(int inner, int gridH, int columns, int rows, bool dockTitle, bool dockRow) {
    final w = tileWidthPx(inner, columns);
    if (gridH <= 0 || rows <= 0) return w;
    final reserved = (dockRow ? 18 + 30 + (dockTitle ? 104 : 0) : 12 + 16) * density;
    final perItem = (gridH - reserved) / (rows + 1);
    final tileH = perItem - (dockRow ? 45 : 32) * density;
    final byHeight = _round(tileH * 180 / 101);
    return math.max(math.max(_round(80 * density), _round(w * 0.85)), math.min(w, byHeight));
  }

  static int tileHeightPx(int w) => _round(w * 101 / 180);

  /// AppAdapter.cornerRadius: 16 dp at the design width, smaller with the tile.
  static double cornerRadiusDp(double cardWidthDp) => 16 * math.min(1, cardWidthDp / 180);

  factory HomeLayout.of(HomeLook look, {required int appCount}) {
    if (look.glass.iconDock) return HomeLayout._icons(look);
    final cols = look.columns;
    const rootPad = 56 * 2, gridPad = 10 * 2;
    const gridTop = headerBottomPx + 10 * 2; // the grid's frame: 10 dp under the header
    const gridLeft = rootPad;
    const gridW = _w - 2 * rootPad;
    const gridH = _h - gridTop;
    const inner = gridW - 2 * gridPad;
    final dockRow = look.dockRow;
    final tileW = tileWidthFitPx(inner, gridH, cols, look.rowsBelowDock, look.dockTitle, dockRow);
    final tileH = tileHeightPx(tileW);
    final itemH = tileH + _round((dockRow ? 45 : 32) * density);
    final itemPad = _round((dockRow ? 8 : 4) * density);

    // How far down the dock row sits (MainActivity's layout listener).
    int top;
    if (!dockRow) {
      top = (12 * density).toInt();
    } else {
      final dockRowH = itemH + (18 * density).toInt();
      top = math.max(0, gridH - dockRowH - itemH * look.rowsBelowDock - (30 * density).toInt());
      if (look.dockTitle && look.rowsBelowDock > 0) top = math.max(top, (104 * density).toInt());
    }

    final borders = spanBorders(cols, inner);
    final cards = <Rect>[], names = <Rect>[];
    final nameShown = look.alwaysShowNames;
    void place(int c, int itemTop) {
      final cellL = gridLeft + gridPad + borders[c], cellW = borders[c + 1] - borders[c];
      final l = cellL + (cellW - tileW) ~/ 2, t = itemTop + itemPad;
      cards.add(Rect.fromLTWH(l / density, t / density, tileW / density, tileH / density));
      final nt = t + tileH + _round((dockRow ? 7 : 4) * density);
      names.add(Rect.fromLTWH(l / density, nt / density, tileW / density, dockRow ? 22 : 20));
    }

    // The dock row always has all its slots (a free one keeps its place in the band); the other apps follow in rows
    // under it, as far down as the screen goes.
    var itemTop = gridTop + top;
    if (dockRow) {
      itemTop += (6 * density).toInt(); // DockDecoration's offset above the dock
      for (var c = 0; c < cols; c++) {
        place(c, itemTop);
      }
      itemTop += itemH + (12 * density).toInt();
    }
    final rest = math.max(0, appCount - (dockRow ? cols : 0));
    for (var i = 0; i < rest; i++) {
      if (i > 0 && i % cols == 0) itemTop += itemH;
      if (itemTop >= _h) break;
      place(i % cols, itemTop);
    }

    Rect? band;
    if (dockRow) {
      final dock = cards.take(cols);
      var r = dock.reduce((a, b) => a.expandToInclude(b));
      // In the grid's own coordinates the band can't reach past the grid's sides.
      final leftInGrid = r.left - gridLeft / density, rightRoom = gridW / density - (r.right - gridLeft / density);
      final side = math.max(0.0, math.min(22.0, math.min(leftInGrid, rightRoom) - 1));
      r = Rect.fromLTRB(r.left - side, r.top - 14, r.right + side, r.bottom + 14 + (nameShown ? 22 : 0));
      band = r;
    }
    final dockTop = cards.isEmpty ? 0.0 : cards.first.top;
    return HomeLayout._(
      columns: cols,
      cards: cards,
      names: names,
      band: band,
      bandRadius: 26,
      heroTop: (lineH) => dockTop - 14 - 26 - lineH,
      heroLeft: 68,
      cardRadius: cornerRadiusDp(tileW / density),
      gridTop: gridTop / density,
    );
  }

  /// icon_dock: the dock row's tiles, the apps then Settings and More apps, where GlassLook says the launcher puts them
  /// (core/glass.dart). The rest of the TV's apps are in rows below the screen, as with rows_below_dock 0; nothing
  /// here draws them. No band (the glass dock is drawn by itself) and no names under the icons (bindIconTile).
  factory HomeLayout._icons(HomeLook look) {
    final g = look.glass;
    final icon = g.iconPx / density, pitch = g.pitchPx / density;
    final left = g.iconLeftPx / density, top = g.iconTopPx / density;
    final cards = [for (var i = 0; i < g.tiles; i++) Rect.fromLTWH(left + i * pitch, top, icon, icon)];
    return HomeLayout._(
      columns: g.tiles,
      cards: cards,
      names: [for (final c in cards) Rect.fromLTWH(c.left, c.bottom + 7, c.width, 22)],
      band: null,
      bandRadius: 0,
      heroTop: (lineH) => top - 14 - 26 - lineH,
      heroLeft: 68,
      cardRadius: icon * 0.23,
      gridTop: (headerBottomPx + 10 * 2) / density,
    );
  }

  /// The pills' bottom edge: aligned with the header's bottom, 6 dp up.
  static double get pillsBottom => headerBottomPx / density - 6;
}
