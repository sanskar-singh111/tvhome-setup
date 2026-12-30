// A watchlist and mood deck read from a TV ("Start from this TV"), and what the app does with them.
//
// Everything stays as the TV has it: each title's own picture (TV Studio's cut-outs too), its place, its link, and
// every key this app doesn't know. Written back unchanged, it is the same config word for word. Titles added here are
// posters, as always: they go on pages after TV Studio's cut-outs, or in with pages that have posters already (this
// app's own, where a Mac may have cut a character out too).
// Moving or removing a title lays out only the pages that changed, each figure keeping its size and row. A title whose
// character was cut out here (WatchTitle.cutOut) keeps the TV's place, link and other keys and gets the new picture.
import 'dart:math' as math;
import 'dart:typed_data';

import 'tmdb.dart';
import 'tv_theme.dart';
import 'watchlist.dart';

typedef RawMap = Map<String, Object?>;

/// A mood card as the TV has it, with the titles on it (their keys, in order).
class TvMood {
  TvMood(this.raw, List<String> titles, {this.shown = true}) : titles = [...titles];
  final RawMap raw;
  final List<String> titles;

  /// Off: the card isn't sent, and stays here to be turned on again.
  bool shown;

  String get name => '${raw['name'] ?? ''}';
  String get color => raw['color'] is String ? raw['color'] as String : '#B8C0CC';

  RawMap toRaw() => {...raw, 'titles': titles};

  Map<String, Object?> toJson() => {'raw': raw, 'titles': titles, 'shown': shown};
  static TvMood? fromJson(Object? j) => j is Map && j['raw'] is Map
      ? TvMood(Map<String, Object?>.from(j['raw'] as Map), TvLists.strings(j['titles']), shown: j['shown'] != false)
      : null;
}

/// The lists as read: the lineup's items and the deck's titles, as written on the TV, and each picture's MD5.
class TvLists {
  TvLists({required this.items, required this.deck, required this.moods, required this.files});

  /// watchlist_items as read, removed ones too: where each one stood.
  final List<RawMap> items;
  final List<RawMap> deck;
  final List<TvMood> moods;

  /// The pictures the lists name, by path, with their MD5.
  final Map<String, String> files;

  late final Map<String, RawMap> _byKey = {for (final i in items.reversed) keyOf(i): i};
  RawMap? item(String key) => _byKey[key];
  RawMap? deckTitle(String key) => deck.where((d) => keyOf(d) == key).firstOrNull;

  /// How the launcher names an item: its key, else by its title (WatchlistRemovals).
  static String keyOf(RawMap raw) {
    final k = raw['key'];
    return k is String && k.trim().isNotEmpty ? k.trim() : 'title:${raw['title'] ?? ''}';
  }

  /// A title that stands as a poster, as this app makes them: laid out with the others by this app's rule.
  static bool isPoster(RawMap raw) => raw['image'] == WatchlistKeys.posterFile(keyOf(raw));

  static List<RawMap> maps(Object? v) => [
    if (v is List)
      for (final m in v)
        if (m is Map) Map<String, Object?>.from(m),
  ];
  static List<String> strings(Object? v) => [
    if (v is List)
      for (final s in v)
        if (s is String) s,
  ];

  Map<String, Object?> toJson() => {
    'items': items,
    'deck': deck,
    'moods': [for (final m in moods) m.toJson()],
    'files': files,
  };

  static TvLists? fromJson(Object? j) => j is! Map
      ? null
      : TvLists(
          items: maps(j['items']),
          deck: maps(j['deck']),
          moods: [
            if (j['moods'] is List)
              for (final m in j['moods'] as List) ?TvMood.fromJson(m),
          ],
          files: {
            if (j['files'] is Map)
              for (final e in (j['files'] as Map).entries)
                if (e.key is String && e.value is String) e.key as String: e.value as String,
          },
        );

  static int pageOf(RawMap r) => r['page'] is num ? (r['page'] as num).toInt() : 0;
  static double xOf(RawMap r) => r['x'] is num ? (r['x'] as num).toDouble() : 0.5;

  /// The items as they stand on the TV: page by page, left to right.
  List<RawMap> get inOrder {
    final at = [for (final (i, r) in items.indexed) (i, r)];
    at.sort((a, b) {
      final p = pageOf(a.$2).compareTo(pageOf(b.$2));
      if (p != 0) return p;
      final x = xOf(a.$2).compareTo(xOf(b.$2));
      return x != 0 ? x : a.$1.compareTo(b.$1);
    });
    return [for (final (_, r) in at) r];
  }

  /// A title for the list from what the TV says about it.
  static WatchTitle titleOf(RawMap raw, {RawMap? deck}) {
    final key = keyOf(raw);
    final m = RegExp(r'^(movie|tv)-(\d{1,15})$').firstMatch(key);
    final year = deck?['year'] ?? raw['year'];
    return WatchTitle(
      TmdbTitle(
        kind: m?[1] ?? 'movie',
        id: m == null ? 0 : int.parse(m[2]!),
        title: '${raw['title'] ?? ''}',
        year: year is String ? year : '',
      ),
      tvKey: key,
      app: appOf(raw),
    );
  }

  static String? appOf(RawMap? raw) {
    final p = raw?['package'];
    return p is String && p.trim().isNotEmpty ? p.trim() : null;
  }
}

/// Making the TV's config from lists that came from a TV.
abstract final class TvLayout {
  static const _link = ['package', 'uri', 'component', 'flags', 'extras', 'app'];

  /// The most titles the launcher shows on one page.
  static const pageMax = 7;

  /// [raw] with its link as it is, or [t]'s app's when another was chosen here.
  static RawMap linked(RawMap raw, WatchTitle? t) {
    if (t == null || t.app == null || t.app == TvLists.appOf(raw)) return raw;
    final link = WatchlistKeys.linkJson(t);
    if (link.isEmpty) return raw;
    return {
      for (final e in raw.entries)
        if (!_link.contains(e.key)) e.key: e.value,
      ...link,
    };
  }

  static Map<String, Object> config(
    WatchlistData d,
    TvLists tv,
    Map<String, TitlePictures> pictures,
    bool Function(String path) has,
  ) {
    final s = d.settings;
    final out = <String, Object>{
      for (final k in WatchlistKeys.configKeys)
        if (WatchlistKeys.settingKeys.contains(k)) k: ?s[k],
    };
    // A picture the TV had but this device doesn't is left out with its title; one the TV never had stays as it was.
    bool ready(RawMap r, String field) {
      final f = r[field];
      return f is! String || !tv.files.containsKey(f) || has(f);
    }

    final titles = [
      for (final t in d.titles)
        if (t.tvKey == null
            ? pictures.containsKey(t.key)
            : tv.item(t.key) != null && (t.cutOut != null || ready(tv.item(t.key)!, 'image')))
          t,
    ].take(WatchlistData.maxTitles).toList();
    final items = _items(titles, tv, pictures);
    if (items.isNotEmpty) out[WatchlistKeys.items] = items;

    final byKey = {for (final t in d.titles) t.key: t};
    final deck = [
      for (final r in tv.deck)
        if (ready(r, 'poster')) linked(r, byKey[TvLists.keyOf(r)]),
    ];
    final moods = [
      for (final m in tv.moods)
        if (m.shown) TvMood(m.raw, m.titles),
    ];
    // Titles added here go on the cards their genres (or the moods chosen here) put them in. When the TV had no cards
    // at all, the posters it had come too, now that there are some.
    if (s[WatchlistKeys.deck] == true) {
      final there = {for (final r in tv.deck) TvLists.keyOf(r)};
      final hidden = {
        for (final m in tv.moods)
          if (!m.shown) m.name,
      };
      final wanted = s[WatchlistKeys.moodsShown] is List
          ? (s[WatchlistKeys.moodsShown] as List).whereType<String>().toSet()
          : null;
      for (final t in titles) {
        if (there.contains(t.key) || deck.length >= 200) continue;
        if (t.tvKey != null && (tv.moods.isNotEmpty || !TvLists.isPoster(tv.item(t.key)!))) continue;
        final entry = t.tvKey == null ? WatchlistKeys.deckEntry(t, pictures[t.key]!) : deckFromItem(tv.item(t.key)!, t);
        if (entry == null) continue;
        var on = false;
        for (final m in Moods.all) {
          if (m.name != Moods.anything && !t.moodsShown.contains(m.name)) continue;
          var card = moods.where((c) => c.name == m.name).firstOrNull;
          if (card == null) {
            if (hidden.contains(m.name) || (wanted != null && !wanted.contains(m.name)) || moods.length >= 12) continue;
            card = TvMood({'name': m.name, 'color': m.color}, const []);
            final last = moods.indexWhere((c) => c.name == Moods.anything);
            m.name == Moods.anything || last < 0 ? moods.add(card) : moods.insert(last, card);
          }
          card.titles.add(t.key);
          on = true;
        }
        if (on) deck.add(entry);
      }
    }
    if (deck.isNotEmpty) out[WatchlistKeys.deckTitles] = deck;
    final cards = [
      for (final m in moods)
        if (m.titles.isNotEmpty || TvLists.strings(m.raw['titles']).isEmpty) m.toRaw(),
    ];
    if (cards.isNotEmpty) out[WatchlistKeys.deckMoods] = cards;
    return out;
  }

  /// A mood card title made from a lineup title that stands as a poster; null without an app to open it.
  static RawMap? deckFromItem(RawMap item, WatchTitle t) {
    final r = linked(item, t);
    if (!TvLists.isPoster(item) || r['uri'] is! String || (r['uri'] as String).isEmpty) return null;
    return {
      'key': t.key,
      'title': item['title'],
      'poster': item['image'],
      'backdrop': ?item['scene'],
      if (t.tmdb.year.isNotEmpty) 'year': t.tmdb.year,
      for (final k in _link) k: ?r[k],
    };
  }

  static List<RawMap> _items(List<WatchTitle> titles, TvLists tv, Map<String, TitlePictures> pictures) {
    final was = [for (final r in tv.inOrder) TvLists.keyOf(r)];
    final now = [
      for (final t in titles)
        if (t.tvKey != null) t.key,
    ];
    final byKey = {for (final t in titles) t.key: t};
    // A title cut out here stands at its place's own x, in the row the TV has it in: a figure's x on the TV has its
    // face's place and any move in it.
    RawMap dressed(RawMap raw, WatchTitle? t, List<RawMap> page) {
      final r = linked(raw, t), cut = t?.cutOut;
      if (cut == null) return r;
      final row = r['row'] is num ? (r['row'] as num).toInt() : 1;
      final i = page.indexWhere((p) => TvLists.keyOf(p) == t!.key);
      return {...r, ...cut.item(t!.key, row: row, x: WatchlistKeys.slots(page.length)[i].x)};
    }

    // Nothing moved, added or taken off: the TV's own list, word for word.
    final before = <int, List<RawMap>>{};
    for (final r in tv.inOrder) {
      (before[TvLists.pageOf(r)] ??= []).add(r);
    }
    if (now.length == titles.length && _same(was, now)) {
      return [for (final r in tv.items) dressed(r, byKey[TvLists.keyOf(r)], before[TvLists.pageOf(r)]!)];
    }

    RawMap? rawOf(WatchTitle t) => t.tvKey == null ? null : tv.item(t.key);
    RawMap placed(WatchTitle t, int page, {required int row, required double x, num? bottom, num? height}) {
      final raw = rawOf(t);
      if (raw == null) {
        return WatchlistKeys.itemEntry(
          t,
          pictures[t.key]!,
          page: page,
          slot: (row: row, x: x, bottom: (bottom ?? 0.78).toDouble(), height: (height ?? 0.44).toDouble()),
        );
      }
      return {
        ...linked(raw, t),
        'page': page,
        'row': row,
        'x': WatchlistKeys.round(x),
        'bottom': ?bottom,
        'height': ?height,
        ...?t.cutOut?.item(t.key, row: row, x: x),
      };
    }

    // The pages up to the last of TV Studio's cut-outs keep their figures; what comes after is laid out as this app
    // does. A page with a poster on it is this app's own: a cut-out there was made in TV Setup on a Mac.
    final lastCutOut = titles.lastIndexWhere((t) {
      final raw = rawOf(t);
      return raw != null && !TvLists.isPoster(raw) && !before[TvLists.pageOf(raw)]!.any(TvLists.isPoster);
    });
    final head = titles.sublist(0, lastCutOut + 1), tail = titles.sublist(lastCutOut + 1);
    final headKeys = {
      for (final t in head)
        if (t.tvKey != null) t.key,
    };
    final quotas = [
      for (final p in before.keys.toList()..sort())
        (page: p, n: before[p]!.where((r) => headKeys.contains(TvLists.keyOf(r))).length),
    ].where((q) => q.n > 0).toList();
    final pages = <({int? from, List<WatchTitle> titles})>[];
    var q = -1, left = 0;
    for (final t in head) {
      if (t.tvKey != null) {
        if (left == 0 && q + 1 < quotas.length) {
          q++;
          left = quotas[q].n;
          pages.add((from: quotas[q].page, titles: []));
        }
        left--;
      }
      if (pages.isEmpty || pages.last.titles.length >= pageMax) pages.add((from: null, titles: []));
      pages.last.titles.add(t);
    }
    final out = <RawMap>[];
    for (final (p, page) in pages.indexed) {
      final n = page.titles.length;
      final old = page.from == null ? const <RawMap>[] : before[page.from]!;
      final slots = WatchlistKeys.slots(n);
      final untouched = _same([for (final r in old) TvLists.keyOf(r)], [for (final t in page.titles) t.key]);
      for (final (i, t) in page.titles.indexed) {
        final raw = rawOf(t);
        if (raw != null && untouched) {
          final r = dressed(raw, t, old);
          out.add(TvLists.pageOf(r) == p ? r : {...r, 'page': p});
          continue;
        }
        out.add(
          placed(
            t,
            p,
            row: raw?['row'] is num ? (raw!['row'] as num).toInt() : slots[i].row,
            x: old.length == n && t.cutOut == null ? TvLists.xOf(old[i]) : slots[i].x,
            bottom: raw == null ? slots[i].bottom : raw['bottom'] as num?,
            height: raw == null ? slots[i].height : raw['height'] as num?,
          ),
        );
      }
    }
    const per = WatchlistKeys.perPage;
    for (var p = 0; p * per < tail.length; p++) {
      final page = tail.sublist(p * per, math.min((p + 1) * per, tail.length));
      final slots = WatchlistKeys.slots(page.length);
      for (final (i, t) in page.indexed) {
        final a = slots[i], raw = rawOf(t);
        if (raw == null || TvLists.isPoster(raw) || t.cutOut != null) {
          out.add(placed(t, pages.length + p, row: a.row, x: a.x, bottom: a.bottom, height: a.height));
          continue;
        }
        // A cut-out from a Mac keeps its size and row, and stands as far from its place's middle as it did.
        final old = before[TvLists.pageOf(raw)]!;
        final off = TvLists.xOf(raw) - WatchlistKeys.slots(old.length)[old.indexOf(raw)].x;
        out.add(
          placed(
            t,
            pages.length + p,
            row: raw['row'] is num ? (raw['row'] as num).toInt() : 1,
            x: (((a.x + off).clamp(0.03, 0.97)) * 1000).round() / 1000,
            bottom: raw['bottom'] as num?,
            height: raw['height'] as num?,
          ),
        );
      }
    }
    return out;
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);
}

/// What this device last knew a TV's lists to be: as read, or as sent. The changes made here since are what differs
/// from it, so they can be kept when the TV's lists have changed too.
class SyncedLists {
  const SyncedLists(this.tv, this.config, {this.cutOuts = const {}});
  final String tv;
  final Map<String, Object?> config;

  /// The cut-outs made here that the TV has: each title's CutOut.mark as sent.
  final Map<String, String> cutOuts;

  Map<String, Object?> toJson() => {'tv': tv, 'config': config, if (cutOuts.isNotEmpty) 'cuts': cutOuts};
  static SyncedLists? fromJson(Object? j) => j is Map && j['tv'] is String && j['config'] is Map
      ? SyncedLists(
          j['tv'] as String,
          Map<String, Object?>.from(j['config'] as Map),
          cutOuts: {
            if (j['cuts'] is Map)
              for (final e in (j['cuts'] as Map).entries)
                if (e.key is String && e.value is String) e.key as String: e.value as String,
          },
        )
      : null;
}

abstract final class WatchlistMerge {
  static final _any = (poster: Uint8List(0), scene: Uint8List(0));

  /// [local] (this device's list) brought together with what the TV [tvId] has now ([config], less the titles taken
  /// off there, [removed]; [sums] its files' MD5s):
  ///  - the TV has no lists: this device's stay, to be sent;
  ///  - this device last read or sent the TV's lists: the TV's now, with what was changed here since;
  ///  - it never did: the TV's, and titles only this device has are put aside, offered on the Watchlist page.
  static WatchlistData merge(
    WatchlistData local,
    Map<String, Object?> config, {
    required String tvId,
    Map<String, String> sums = const {},
    Set<String> removed = const {},
  }) {
    final theirs = WatchlistData.fromTv(config, sums: sums, removed: removed);
    final known = local.synced?.tv == tvId ? local.synced : null;
    WatchlistData done(WatchlistData d, {Map<String, String> cutOuts = const {}}) =>
        d..synced = SyncedLists(tvId, config, cutOuts: cutOuts);

    if (theirs.tv == null) {
      return done(
        WatchlistData(
          titles: local.titles,
          settings: _settings(local.settings, theirs.settings, known?.config ?? const {}),
          tv: local.tv,
          aside: local.aside,
        ),
      );
    }
    if (known != null && canonicalJson(known.config) == canonicalJson(config)) {
      for (final k in removed) {
        local.removeTitle(k);
      }
      local.tv?.files.addAll(theirs.tv!.files);
      return done(local, cutOuts: known.cutOuts);
    }

    final here = {for (final t in local.titles) t.key: t};
    // What TMDB told this device about a title (its genres and pictures) stays known.
    for (final (i, t) in theirs.titles.indexed) {
      final mine = here[t.key];
      if (mine != null && mine.tmdb.genres.isNotEmpty) theirs.titles[i] = t.withFacts(mine.tmdb);
    }
    final have = {for (final t in theirs.titles) t.key};
    final only = [
      for (final t in local.titles)
        if (t.tvKey == null && !have.contains(t.key) && !removed.contains(t.key)) t,
    ];
    if (known == null) {
      final aside = {
        for (final t in [...local.aside, ...only]) t.key: t,
      }..removeWhere((k, _) => have.contains(k));
      return done(
        WatchlistData(titles: theirs.titles, settings: theirs.settings, tv: theirs.tv, aside: [...aside.values]),
      );
    }

    final base = WatchlistData.fromTv(known.config);
    final baseTitles = {for (final t in base.titles) t.key: t};
    final result = WatchlistData(
      titles: theirs.titles,
      settings: _settings(local.settings, theirs.settings, known.config),
      tv: theirs.tv,
      aside: local.aside,
    );
    for (final k in baseTitles.keys) {
      if (!here.containsKey(k)) result.removeTitle(k);
    }
    for (final (i, t) in result.titles.indexed) {
      final mine = here[t.key]?.app;
      if (mine != null && mine != baseTitles[t.key]?.app) result.titles[i] = t.copyWith(app: mine);
      // A character cut out or changed here since goes along; one the TV already has is the TV's now.
      final cut = here[t.key]?.cutOut;
      if (cut != null && cut.mark != known.cutOuts[t.key]) {
        result.titles[i] = result.titles[i].withCutOut(cut);
      }
    }
    _order(result.titles, [...here.keys], [...baseTitles.keys]);
    result.titles.addAll([
      for (final t in only)
        if (!baseTitles.containsKey(t.key)) t,
    ]);
    if (result.titles.length > WatchlistData.maxTitles) {
      result.titles.removeRange(WatchlistData.maxTitles, result.titles.length);
    }

    // The mood cards: each title put on a card or taken off it here, by the card's name.
    final sent = WatchlistKeys.config(local, {for (final k in here.keys) k: _any});
    final mineNow = _cards(sent[WatchlistKeys.deckMoods]);
    final was = _cards(known.config[WatchlistKeys.deckMoods]);
    final off = {
      for (final m in local.tv?.moods ?? const <TvMood>[])
        if (!m.shown) m.name,
    };
    final tv = result.tv!;
    final deckKeys = {for (final r in tv.deck) TvLists.keyOf(r)};
    for (final m in tv.moods) {
      if (off.contains(m.name)) {
        m.shown = false;
        continue;
      }
      final a = was[m.name], b = mineNow[m.name];
      if (a == null || b == null) continue;
      m.titles.removeWhere((k) => a.contains(k) && !b.contains(k));
      m.titles.addAll([
        for (final k in b)
          if (!a.contains(k) && deckKeys.contains(k) && !m.titles.contains(k)) k,
      ]);
    }
    if (sent[WatchlistKeys.deckTitles] case final mine?) {
      final kept = {for (final r in TvLists.maps(mine)) TvLists.keyOf(r)};
      for (final r in TvLists.maps(known.config[WatchlistKeys.deckTitles])) {
        final k = TvLists.keyOf(r);
        if (!kept.contains(k)) result.removeFromDeck(k);
      }
    }
    return done(result);
  }

  static Map<String, List<String>> _cards(Object? moods) => {
    for (final m in TvLists.maps(moods)) '${m['name']}': TvLists.strings(m['titles']),
  };

  /// The settings: this device's where it changed one since [base], else the TV's.
  static Map<String, Object> _settings(
    Map<String, Object> local,
    Map<String, Object> theirs,
    Map<String, Object?> base,
  ) => {
    for (final k in WatchlistKeys.settingKeys)
      k: ?(canonicalJson(local[k]) == canonicalJson(base[k]) ? theirs[k] : local[k]),
  };

  /// Puts [titles] in the order [mine] has them where it moved them since [base] and the TV didn't.
  static void _order(List<WatchTitle> titles, List<String> mine, List<String> base) {
    final now = {for (final t in titles) t.key};
    final common = now.intersection(mine.toSet()).intersection(base.toSet());
    List<String> only(Iterable<String> l) => [
      for (final k in l)
        if (common.contains(k)) k,
    ];
    final a = only(mine), b = only(base), c = only([for (final t in titles) t.key]);
    if (TvLayout._same(a, b) || !TvLayout._same(b, c)) return;
    final byKey = {for (final t in titles) t.key: t};
    var next = 0;
    for (var i = 0; i < titles.length; i++) {
      if (common.contains(titles[i].key)) titles[i] = byKey[a[next++]]!;
    }
  }
}
