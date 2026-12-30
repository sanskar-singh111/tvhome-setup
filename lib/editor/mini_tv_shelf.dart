// The mini TV on the Watchlist and Moods pages: the launcher's watchlist (WatchlistView) and mood deck (MoodDeckView)
// as launcher 2.9 draws them, from the config being edited and the pictures made for the TV, in the TV's own units
// (960 x 540 dp, density 2) scaled to fit, in the same frame as the Home screen's mini TV.
//
// The watchlist: the selected title's scene behind (cover), its page's posters where watchlist_items puts them (back
// row first, then the front, the selected one last and 6 % bigger), grey and dimmed to 62 % unless selected, the
// shade over all (darker at the top for the heading, black at the bottom), the heading in capitals at 60, 54 dp, the
// selected title in 34 sp above it with its app's name over that, and a dot a page when there is more than one. A
// cut-out has its glow in its colour behind it while selected; one cut out here is drawn from its own picture, so moving
// it (here too, by dragging it) shows at once.
//
// The deck: the top card's backdrop, a soft glow in its colour, the heading centred at 8.8 % of the height, two cards
// peeking out behind (smaller, higher, darker), the top card with its first three posters fanned out, its name and
// "N titles", and the keys along the bottom. Each in Outfit Light and Medium, the launcher's label fonts.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';

import '../core/watchlist.dart';
import '../core/watchlist_tv.dart';
import 'editor_controller.dart';
import 'home_look.dart';
import 'mini_tv.dart';

/// What the shelf shows: the watchlist or the mood deck.
enum ShelfShows { watchlist, deck }

class MiniTvShelf extends StatefulWidget {
  const MiniTvShelf({
    super.key,
    required this.shows,
    required this.config,
    required this.pictures,
    this.picked,
    this.frame = true,
    this.figures = const {},
    this.onMove,
  });

  final ShelfShows shows;

  /// The theme's config as edited (watchlist_items, mood_deck_moods and the rest).
  final Map<String, Object?> config;

  /// The pictures the config names, by their path in the theme.
  final Map<String, Uint8List> pictures;

  /// The title open on the page, selected on the TV; null for the first.
  final String? picked;
  final bool frame;

  /// The cut-outs made here, by title: the whole figure, and how much of it from the top the TV gets.
  final Map<String, ({Uint8List png, double share})> figures;

  /// The selected cut-out dragged, by shares of the screen; null when it can't be moved here.
  final void Function(double dx, double dy)? onMove;

  /// What the mini TV shows on [page]-like states: the watchlist when it has titles, the deck when it has a card.
  static ShelfShows? of(Map<String, Object?> config, {required bool moods}) {
    if (config[WatchlistKeys.watchlist] != true) return null;
    final items = config[WatchlistKeys.items];
    if (items is! List || items.isEmpty) return null;
    if (!moods) return ShelfShows.watchlist;
    final deck = config[WatchlistKeys.deckMoods];
    return config[WatchlistKeys.deck] == true && deck is List && deck.isNotEmpty ? ShelfShows.deck : null;
  }

  @override
  State<MiniTvShelf> createState() => _MiniTvShelfState();
}

class _MiniTvShelfState extends State<MiniTvShelf> {
  /// Decoded pictures, by the bytes they came from; only those on screen are kept.
  final Map<Uint8List, ui.Image> _images = {};
  final Set<Uint8List> _decoding = {};

  @override
  void dispose() {
    for (final i in _images.values) {
      i.dispose();
    }
    super.dispose();
  }

  ui.Image? _image(Uint8List? bytes, Set<Uint8List> wanted) {
    if (bytes == null) return null;
    wanted.add(bytes);
    final have = _images[bytes];
    if (have != null || _decoding.contains(bytes)) return have;
    _decoding.add(bytes);
    _decode(bytes).then((img) {
      _decoding.remove(bytes);
      if (!mounted) {
        img.dispose();
        return;
      }
      setState(() => _images[bytes] = img);
    }, onError: (Object _) => _decoding.remove(bytes) ? null : null);
    return null;
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  void _drop(Set<Uint8List> wanted) {
    final gone = [
      for (final k in _images.keys)
        if (!wanted.contains(k)) k,
    ];
    for (final k in gone) {
      _images.remove(k)!.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final wanted = <Uint8List>{};
    final CustomPainter painter;
    final String label;
    switch (widget.shows) {
      case ShelfShows.watchlist:
        final w = _WatchlistScene.from(widget.config, widget.picked);
        painter = _WatchlistPainter(
          w,
          scene: _image(widget.pictures[w.selected?.scene], wanted),
          posters: {
            for (final i in w.onPage) i.key: _image(widget.figures[i.key]?.png ?? widget.pictures[i.image], wanted),
          },
          shares: {for (final e in widget.figures.entries) e.key: e.value.share},
        );
        label = 'Preview of your TV\'s watchlist with ${w.selected?.title ?? 'no title'} selected';
      case ShelfShows.deck:
        final d = _DeckScene.from(widget.config);
        painter = _DeckPainter(
          d,
          backdrop: _image(widget.pictures[d.backdrop], wanted),
          posters: {for (final k in d.fan) k: _image(widget.pictures[d.posterOf[k]], wanted)},
        );
        label = 'Preview of your TV\'s mood cards, ${d.moods.isEmpty ? 'none' : d.moods.first.name} on top';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _drop(wanted);
    });
    final screen = Semantics(
      image: true,
      label: label,
      child: ExcludeSemantics(
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: RepaintBoundary(
            child: CustomPaint(painter: painter, size: Size.infinite),
          ),
        ),
      ),
    );
    final move = widget.onMove;
    final shown = move == null || widget.shows != ShelfShows.watchlist
        ? screen
        : LayoutBuilder(
            builder: (context, box) => MouseRegion(
              cursor: SystemMouseCursors.move,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => move(d.delta.dx / box.maxWidth, d.delta.dy / (box.maxWidth * 9 / 16)),
                child: screen,
              ),
            ),
          );
    return widget.frame ? miniTvFramed(shown) : shown;
  }
}

// ---- the watchlist ------------------------------------------------------------------------------------------------

typedef _Item = ({
  String key,
  String title,
  String app,
  String image,
  String scene,
  int page,
  int row,
  double x,
  double bottom,
  double height,
  Color? glow,
});

class _WatchlistScene {
  _WatchlistScene(this.items, this.heading, this.selectedIndex);

  final List<_Item> items;
  final String heading;
  final int selectedIndex;

  _Item? get selected => selectedIndex < 0 ? null : items[selectedIndex];
  int get page => selected?.page ?? 0;

  /// The page's titles left to right (Watchlist.onPage).
  List<_Item> get onPage => [
    for (final i in items)
      if (i.page == page) i,
  ]..sort((a, b) => a.x.compareTo(b.x));

  /// Back row, then front, the selected one last (Watchlist.drawOrder).
  List<_Item> get drawOrder {
    final p = onPage;
    final out = [
      for (final i in p)
        if (i.row == 0) i,
      for (final i in p)
        if (i.row != 0) i,
    ];
    if (selected case final s? when out.remove(s)) out.add(s);
    return out;
  }

  int get pages => items.isEmpty ? 0 : items.map((i) => i.page).reduce(math.max) + 1;

  static _WatchlistScene from(Map<String, Object?> config, String? picked) {
    final raw = config[WatchlistKeys.items];
    final items = <_Item>[
      if (raw is List)
        for (final m in raw.whereType<Map>())
          (
            key: TvLists.keyOf(Map<String, Object?>.from(m)),
            title: '${m['title'] ?? ''}',
            app: '${m['app'] ?? ''}',
            image: '${m['image'] ?? ''}',
            scene: '${m['scene'] ?? ''}',
            page: (m['page'] as num?)?.toInt() ?? 0,
            row: (m['row'] as num?)?.toInt() ?? 1,
            x: (m['x'] as num?)?.toDouble() ?? 0.5,
            bottom: (m['bottom'] as num?)?.toDouble() ?? 0.9,
            height: (m['height'] as num?)?.toDouble() ?? 0.5,
            glow: m['glow'] is String ? HomeLook.parseColor(m['color']) ?? const Color(0xFFFFFFFF) : null,
          ),
    ];
    var sel = items.indexWhere((i) => i.key == picked);
    if (sel < 0 && items.isNotEmpty) {
      // Where Down into the watchlist lands: the leftmost title of the first page.
      final first = items.map((i) => i.page).reduce(math.min);
      final p = [
        for (var k = 0; k < items.length; k++)
          if (items[k].page == first) k,
      ]..sort((a, b) => items[a].x.compareTo(items[b].x));
      sel = p.first;
    }
    final heading = config[WatchlistKeys.heading];
    return _WatchlistScene(items, heading is String ? heading : '', sel);
  }
}

/// The TV's width and height in dp.
const _tv = Size(960, 540);
const _grow = 0.06;

/// The launcher's grey: saturation [s] (0 grey, 1 colour), dimmed to 62 % at 0.
ColorFilter _figureFilter(double s) {
  const r = 0.213, g = 0.715, b = 0.072;
  final dim = 0.62 + 0.38 * s;
  List<double> row(double rr, double gg, double bb) => [rr * dim, gg * dim, bb * dim, 0, 0];
  return ColorFilter.matrix([
    ...row(r + (1 - r) * s, g - g * s, b - b * s),
    ...row(r - r * s, g + (1 - g) * s, b - b * s),
    ...row(r - r * s, g - g * s, b + (1 - b) * s),
    0,
    0,
    0,
    1,
    0,
  ]);
}

void _cover(Canvas c, ui.Image img, Size size, [double alpha = 1]) {
  final k = math.max(size.width / img.width, size.height / img.height);
  final dw = img.width * k, dh = img.height * k;
  c.drawImageRect(
    img,
    Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
    Rect.fromLTWH((size.width - dw) / 2, (size.height - dh) / 2, dw, dh),
    Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(0, 0, 0, alpha),
  );
}

/// [text] laid out in Outfit, its alphabetic baseline at [baseline]; [x] is its left, or its centre with [centre].
void _text(
  Canvas c,
  String text,
  TextStyle style, {
  required double x,
  required double baseline,
  bool centre = false,
  double? maxWidth,
}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth ?? double.infinity);
  final top = baseline - tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  tp.paint(c, Offset(centre ? x - tp.width / 2 : x, top));
  tp.dispose();
}

class _WatchlistPainter extends CustomPainter {
  _WatchlistPainter(this.w, {required this.scene, required this.posters, this.shares = const {}});
  final _WatchlistScene w;
  final ui.Image? scene;
  final Map<String, ui.Image?> posters;

  /// How much of each figure cut out here is on the screen, from its top.
  final Map<String, double> shares;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / _tv.width, size.height / _tv.height);
    const s = _tv;
    final all = Offset.zero & s;
    canvas.drawRect(all, Paint()..color = const Color(0xFF000000));
    if (scene case final img?) _cover(canvas, img, s);

    double rowsOf(_Item i, ui.Image img) => img.height * (shares[i.key] ?? 1);
    Rect figure(_Item i, {bool grown = false}) {
      final img = posters[i.key];
      final dh = i.height * s.height * (grown ? 1 + _grow : 1);
      final dw = img == null ? dh * 0.5 : img.width * dh / rowsOf(i, img);
      final cx = i.x * s.width, bottom = i.bottom * s.height;
      return Rect.fromLTRB(cx - dw / 2, bottom - dh, cx + dw / 2, bottom);
    }

    final sel = w.selected;
    for (final i in w.drawOrder) {
      final img = posters[i.key];
      if (img == null) continue;
      final on = i == sel;
      final src = Rect.fromLTWH(0, 0, img.width.toDouble(), rowsOf(i, img)), dst = figure(i, grown: on);
      if (on && i.glow != null) {
        // The launcher's glow is the figure's outline blurred by 9 pixels at a quarter of its size (KEY-glow.png), so
        // by 36 of the TV's 1080 rows, in the title's colour at 90 %.
        final sigma = 18.0 * (1 + _grow);
        canvas.saveLayer(
          dst.inflate(sigma * 3),
          Paint()
            ..color = const Color.fromARGB(230, 0, 0, 0)
            ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal),
        );
        canvas.drawImageRect(img, src, dst, Paint()..colorFilter = ColorFilter.mode(i.glow!, BlendMode.srcIn));
        canvas.restore();
      }
      canvas.drawImageRect(
        img,
        src,
        dst,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..colorFilter = _figureFilter(on ? 1 : 0),
      );
    }

    canvas.drawRect(
      all,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, s.height),
          const [Color(0xB3000000), Color(0x00000000), Color(0x00000000), Color(0xE6000000), Color(0xFF000000)],
          const [0, 0.22, 0.62, 0.9, 1],
        ),
    );

    // A dot a page when there is more than one.
    final pages = {for (final i in w.items) i.page}.toList()..sort();
    if (pages.length > 1) {
      const r = 3.5, gap = 14.0;
      final x0 = s.width / 2 - (pages.length - 1) * gap / 2, y = s.height - 30;
      for (var k = 0; k < pages.length; k++) {
        final on = pages[k] == w.page;
        canvas.drawCircle(
          Offset(x0 + k * gap, y),
          on ? r * 1.15 : r,
          Paint()..color = Color(on ? 0xF2FFFFFF : 0x59FFFFFF),
        );
      }
    }

    if (w.heading.isNotEmpty) {
      _text(canvas, w.heading.toUpperCase(), outfit(12, 500, const Color(0x8CFFFFFF), em: 0.22), x: 60, baseline: 54);
    }

    if (sel != null) {
      final r = figure(sel);
      final top = r.bottom - r.height * (1 + _grow);
      const margin = 60.0;
      final style = outfit(34, 300, const Color(0xFFFFFFFF)).copyWith(
        shadows: const [Shadow(color: Color(0xCC000000), blurRadius: 12, offset: Offset(0, 2))],
      );
      final tp = TextPainter(
        text: TextSpan(text: sel.title, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: s.width - 2 * margin);
      final tw = tp.width;
      tp.dispose();
      final cx = r.center.dx.clamp(margin + tw / 2, s.width - margin - tw / 2);
      final baseline = math.max(110.0, top - 18);
      _text(canvas, sel.title, style, x: cx, baseline: baseline, centre: true, maxWidth: s.width - 2 * margin);
      if (sel.app.isNotEmpty) {
        _text(
          canvas,
          sel.app.toUpperCase(),
          outfit(13, 500, const Color(0xB3FFFFFF), em: 0.16),
          x: cx,
          baseline: baseline - 34 - 6 - 4,
          centre: true,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WatchlistPainter old) =>
      old.scene != scene ||
      !_sameImages(old.posters, posters) ||
      !_sameItems(old.w, w) ||
      !mapEquals(old.shares, shares);
}

bool _sameImages(Map<String, ui.Image?> a, Map<String, ui.Image?> b) =>
    a.length == b.length && a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);

bool _sameItems(_WatchlistScene a, _WatchlistScene b) =>
    a.heading == b.heading &&
    a.selectedIndex == b.selectedIndex &&
    a.items.length == b.items.length &&
    [for (var i = 0; i < a.items.length; i++) a.items[i] == b.items[i]].every((x) => x);

// ---- the mood deck ------------------------------------------------------------------------------------------------

typedef _Mood = ({String name, Color color, List<String> titles});

class _DeckScene {
  _DeckScene(this.moods, this.heading, this.posters, this.posterOf, this.backdrop);
  final List<_Mood> moods;
  final String heading;
  final bool posters;

  /// Each title's poster, and the top card's backdrop, by their path in the theme.
  final Map<String, String> posterOf;
  final String? backdrop;

  /// The top card's first three titles (MoodDeck.fan).
  List<String> get fan => moods.isEmpty ? const [] : moods.first.titles.take(3).toList();

  static _DeckScene from(Map<String, Object?> config) {
    final raw = config[WatchlistKeys.deckMoods];
    final titles = config[WatchlistKeys.deckTitles];
    Map<String, String> paths(String field) => {
      if (titles is List)
        for (final t in titles.whereType<Map>())
          if (t[field] case final String p) '${t['key']}': p,
    };
    final backdrops = paths('backdrop');
    final moods = <_Mood>[
      if (raw is List)
        for (final m in raw.whereType<Map>())
          if (m['titles'] case final List t when t.isNotEmpty)
            (
              name: '${m['name'] ?? ''}',
              color: HomeLook.parseColor(m['color']) ?? const Color(0xFFB8C0CC),
              titles: [for (final k in t) '$k'],
            ),
    ];
    final heading = config[WatchlistKeys.deckHeading];
    return _DeckScene(
      moods,
      heading is String ? heading : '',
      config[WatchlistKeys.posters] == true,
      // The launcher picks one of the top card's backdrops at random; the preview takes the first.
      paths('poster'),
      moods.isEmpty ? null : moods.first.titles.map((k) => backdrops[k]).nonNulls.firstOrNull,
    );
  }
}

const _nearBlack = Color(0xFF0C0C0E);

class _DeckPainter extends CustomPainter {
  _DeckPainter(this.d, {required this.backdrop, required this.posters});
  final _DeckScene d;
  final ui.Image? backdrop;
  final Map<String, ui.Image?> posters;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / _tv.width, size.height / _tv.height);
    const s = _tv;
    final w = s.width, h = s.height;
    canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF000000));
    if (d.moods.isEmpty) return canvas.restore();
    final ch = 0.58 * h, cw = 0.44 * h, cx = w / 2, cy = 0.17 * h + ch / 2;
    final ph = 0.30 * h, pw = ph * 2 / 3, radius = 0.028 * h;
    if (backdrop case final img?) _cover(canvas, img, s);

    final glow = d.moods.first.color;
    canvas.drawRect(
      Offset.zero & s,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(cx, cy - 0.02 * h),
          0.62 * h,
          [glow.withAlpha(0x2E), glow.withAlpha(0x0C), glow.withAlpha(0)],
          const [0, 0.4, 1],
        ),
    );

    if (d.heading.isNotEmpty) {
      _text(
        canvas,
        d.heading,
        outfit(0.036 * h, 300, const Color(0xD9FFFFFF)),
        x: w / 2,
        baseline: 0.088 * h,
        centre: true,
      );
    }

    void poster(String? key, Rect r) {
      final rr = RRect.fromRectAndRadius(r, Radius.circular(0.012 * h));
      final img = key == null ? null : posters[key];
      if (img == null) {
        canvas.drawRRect(rr, Paint()..color = const Color(0x1AFFFFFF));
        return;
      }
      canvas.save();
      canvas.clipRRect(rr);
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        r,
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
    }

    void tilted(String key, double x, double y, double degrees, double scale) {
      canvas.save();
      canvas.translate(x, y);
      if (degrees != 0) canvas.rotate(degrees * math.pi / 180);
      final hw = pw * scale / 2, hh = ph * scale / 2;
      poster(key, Rect.fromLTRB(-hw, -hh, hw, hh));
      canvas.restore();
    }

    void card(int index, int level) {
      final m = d.moods[index];
      final sc = 1 - 0.08 * level, y = -0.048 * h * level;
      canvas.save();
      canvas.translate(cx, cy + y);
      canvas.scale(sc, sc);
      final rect = Rect.fromLTRB(-cw / 2, -ch / 2, cw / 2, ch / 2);
      final rr = RRect.fromRectAndRadius(rect, Radius.circular(radius));
      final mid = Color.lerp(m.color, _nearBlack, 0.62)!;
      canvas.drawRRect(
        rr,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, -ch / 2),
            Offset(0, ch / 2),
            [m.color, mid, _nearBlack],
            const [0, 0.42, 0.92],
          ),
      );
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, 0.0012 * h)
          ..color = const Color(0x1FFFFFFF),
      );
      if (level == 0) {
        final fan = d.fan;
        final fy = -ch / 2 + 0.05 * h + ph / 2, off = 0.115 * h;
        if (fan.length >= 3) tilted(fan[2], off, fy + 0.018 * h, 10, 0.88);
        if (fan.length >= 2) {
          tilted(fan[1], fan.length >= 3 ? -off : -off * 0.6, fy + 0.018 * h, fan.length >= 3 ? -10 : -8, 0.88);
        }
        if (fan.isNotEmpty) tilted(fan[0], fan.length == 2 ? off * 0.35 : 0, fy, fan.length == 2 ? 4 : 0, 1);
        final nameY = -ch / 2 + 0.45 * h;
        final room = cw - 0.07 * h;
        var size = 0.058 * h;
        final probe = TextPainter(
          text: TextSpan(text: m.name, style: outfit(size, 500, const Color(0xFFFFFFFF))),
          textDirection: TextDirection.ltr,
        )..layout();
        if (probe.width > room) size = math.max(size * 2 / 3, size * room / probe.width);
        probe.dispose();
        _text(
          canvas,
          m.name,
          outfit(size, 500, const Color(0xFFFFFFFF)),
          x: 0,
          baseline: nameY,
          centre: true,
          maxWidth: room,
        );
        final n = m.titles.length;
        _text(
          canvas,
          '$n ${n == 1 ? 'title' : 'titles'}',
          outfit(0.024 * h, 300, const Color(0xB3FFFFFF)),
          x: 0,
          baseline: nameY + 0.055 * h,
          centre: true,
        );
      }
      final dim = math.min(0.62, 0.34 * level);
      if (dim > 0) canvas.drawRRect(rr, Paint()..color = Color.fromRGBO(0, 0, 0, dim));
      canvas.restore();
    }

    final n = d.moods.length;
    final behind = math.max(0, math.min(2, n - 1));
    for (var k = behind; k >= 1; k--) {
      card(k % n, k);
    }
    card(0, 0);

    final keys = d.posters
        ? (n > 1 ? '◀ Nope   Open ▶ or OK' : 'Open ▶ or OK')
        : (n > 1 ? '◀ Nope   Spin ▶ or OK' : 'Spin ▶ or OK');
    _text(
      canvas,
      keys,
      outfit(
        0.021 * h,
        500,
        const Color(0x80FFFFFF),
        em: 0.12,
      ).copyWith(fontFamilyFallback: const ['Inter', 'RobotoFlex']),
      x: w / 2,
      baseline: 0.962 * h,
      centre: true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DeckPainter old) =>
      old.backdrop != backdrop ||
      !_sameImages(old.posters, posters) ||
      old.d.heading != d.heading ||
      old.d.posters != d.posters ||
      old.d.moods.length != d.moods.length ||
      [
        for (var i = 0; i < d.moods.length; i++)
          old.d.moods[i].name == d.moods[i].name && old.d.moods[i].titles.join() == d.moods[i].titles.join(),
      ].contains(false);
}

/// The Home screen's mini TV, with the watchlist or the mood deck over it on their pages when the TV would show them.
/// The Home screen stays underneath, so coming back to it draws at once.
class MiniTvWithShelf extends StatelessWidget {
  const MiniTvWithShelf({super.key, required this.e, required this.tv});
  final EditorController e;
  final Widget tv;

  @override
  Widget build(BuildContext context) {
    final config = e.config;
    final shows = switch (e.page) {
      EditorPage.watchlist => MiniTvShelf.of(config, moods: false),
      EditorPage.moods => MiniTvShelf.of(config, moods: true),
      _ => null,
    };
    final w = e.watch, picked = w.titles.where((t) => t.key == w.picked).firstOrNull;
    final move = picked?.cutOut == null
        ? null
        : (double dx, double dy) {
            final cut = w.titles.where((t) => t.key == picked!.key).firstOrNull?.cutOut;
            if (cut != null) w.adjustCutOut(picked!.key, dx: cut.dx + dx, dy: cut.dy + dy);
          };
    return Stack(
      children: [
        ExcludeSemantics(excluding: shows != null, child: tv),
        if (shows != null)
          Positioned.fill(
            child: MiniTvShelf(
              shows: shows,
              config: config,
              pictures: w.files,
              picked: w.picked,
              figures: w.liveFigures,
              onMove: move,
            ),
          ),
      ],
    );
  }
}
