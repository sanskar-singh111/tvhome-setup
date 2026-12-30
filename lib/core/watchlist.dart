// The watchlist and the mood cards, as launcher 2.9 reads them (Config.java watchlistItems and moodDeck, Watchlist,
// MoodDeck, WatchlistRemovals; config.xml for the defaults). Ported from TV Studio's Watchlist and Moods. Each
// title stands in the lineup as its poster, or as a character cut out of its pictures on a Mac (cut_out.dart).
//
// What the launcher reads, all from the theme's config.json and its watchlist/ folder:
//   watchlist (false), watchlist_heading, watchlist_items: [{title, image, glow, scene, color, page, row, x, bottom,
//     height, head, package, uri, component, flags, extras, app, key}], at most 140, up to 7 a page (this app puts 6);
//   watchlist_remove (false), watchlist_remove_hold (1 to 30 s, 5): hold OK to take a title off on the TV, which
//     lists it in watchlist_removed.json for this app to take off the list;
//   mood_deck (false, needs the watchlist), mood_deck_heading, mood_deck_titles: [{key, title, poster, backdrop,
//     package, uri, component, flags, extras, app, year}] (at most 200; one without a poster or link is skipped),
//     mood_deck_moods: [{name, color, titles: [key]}] (at most 12; one with no titles is hidden);
//   mood_posters (false), mood_posters_heading, mood_watched (false), mood_surprise_reel (true);
//   keep_watching (false), keep_watching_heading ("Keep watching"): Android TV's Watch Next row, no TMDB at all.
//
// Plain Dart, no Flutter.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'cut_out.dart';
import 'tmdb.dart';
import 'watchlist_tv.dart';

/// A streaming app the TV may have, and how its TV app opens a search for a title. From TV Studio (helper/tmdb.py,
/// APPS), each tested on a TV: the component that takes a link, TMDB's provider ids for it, and Netflix's start
/// (a fresh task with source 30, or a running Netflix ignores the link).
class StreamingApp {
  const StreamingApp({
    required this.package,
    required this.name,
    required this.providers,
    required this.match,
    required this.component,
    required this.search,
    this.flags = 0,
    this.extras = const {},
  });

  final String package, name, component;
  final Set<int> providers;
  final String match;
  final String Function(String title) search;
  final int flags;
  final Map<String, String> extras;

  static String _q(String t) => Uri.encodeQueryComponent(t);

  static final all = [
    StreamingApp(
      package: 'com.netflix.ninja',
      name: 'Netflix',
      providers: const {8, 175, 1796},
      match: r'netflix',
      component: 'com.netflix.ninja/.MainActivity',
      search: (t) => 'https://www.netflix.com/search?q=${_q(t)}',
      flags: 0x10808000,
      extras: const {'source': '30'},
    ),
    StreamingApp(
      package: 'com.amazon.amazonvideo.livingroom',
      name: 'Prime Video',
      providers: const {9, 10, 119, 2100},
      match: r'amazon|prime video',
      component: 'com.amazon.amazonvideo.livingroom/com.amazon.ignition.IgnitionActivity',
      search: (t) => 'https://app.primevideo.com/search?phrase=${_q(t)}',
    ),
    StreamingApp(
      package: 'in.startv.hotstar',
      name: 'JioHotstar',
      providers: const {122, 220, 2336},
      match: r'hotstar|jiocinema',
      component: 'in.startv.hotstar/com.hotstar.MainActivity',
      search: (t) => 'https://www.hotstar.com/in/explore?search_query=${_q(t)}',
    ),
    StreamingApp(
      package: 'com.apple.atve.androidtv.appletv',
      name: 'Apple TV',
      providers: const {2, 350},
      match: r'apple tv',
      component: 'com.apple.atve.androidtv.appletv/.MainActivity',
      search: (t) => 'https://tv.apple.com/in/search?term=${_q(t)}',
    ),
    StreamingApp(
      package: 'com.sonyliv',
      name: 'SonyLIV',
      providers: const {237},
      match: r'sony ?liv',
      component: 'com.sonyliv/.ui.splash.SplashActivity',
      search: (t) => 'https://www.sonyliv.com/search?searchTerm=${_q(t)}',
    ),
    StreamingApp(
      package: 'com.google.android.youtube.tv',
      name: 'YouTube',
      providers: const {188, 192, 235},
      match: r'youtube',
      component: 'com.google.android.youtube.tv/com.google.android.apps.youtube.tv.activity.ShellActivity',
      search: (t) => 'https://www.youtube.com/results?search_query=${_q(t)}',
    ),
  ];

  static StreamingApp? of(String? package) => all.where((a) => a.package == package).firstOrNull;

  static const youtube = 'com.google.android.youtube.tv';

  /// The app for one of TMDB's providers, by its id or else its name.
  static StreamingApp? forProvider(int id, String name) {
    for (final a in all) {
      if (a.providers.contains(id) || RegExp(a.match, caseSensitive: false).hasMatch(name)) return a;
    }
    return null;
  }

  /// The app to open a title in: the first of [providers] (best offers first) the TV has, else YouTube's search
  /// where the TV has YouTube, else the first streaming app the TV has; null when it has none. [onTv] null means the
  /// TV's apps aren't known (no TV): every app counts.
  static String? suggest(Providers providers, Set<String>? onTv) {
    bool has(String p) => onTv == null || onTv.contains(p);
    for (final p in providers) {
      final a = forProvider(p.id, p.name);
      if (a != null && has(a.package)) return a.package;
    }
    if (has(youtube)) return youtube;
    return all.where((a) => has(a.package)).firstOrNull?.package;
  }
}

/// One mood card: its name and colour, top card first. From TV Studio (Moods.swift).
typedef Mood = ({String name, String color});

abstract final class Moods {
  static const anything = 'Anything at all';
  static const all = <Mood>[
    (name: 'Horror', color: '#B3261E'),
    (name: 'Comedy', color: '#F2B84B'),
    (name: 'Sci-fi', color: '#3FB8C9'),
    (name: 'Action', color: '#F26B3A'),
    (name: 'Crime', color: '#5B7DB1'),
    (name: 'Drama', color: '#C77D9B'),
    (name: anything, color: '#B8C0CC'),
  ];

  /// The moods a title can be put in (every title is in "Anything at all").
  static List<String> get pickable => [
    for (final m in all)
      if (m.name != anything) m.name,
  ];

  static const heading = 'Don\'t have time to browse?';

  /// TMDB's movie genre ids and TV genre ids to moods (TV Studio's maps, by TMDB's ids for those names).
  static const movieGenres = {
    27: 'Horror',
    35: 'Comedy',
    878: 'Sci-fi',
    28: 'Action',
    80: 'Crime',
    53: 'Crime',
    18: 'Drama',
  };
  static const tvGenres = {10765: 'Sci-fi', 10759: 'Action', 80: 'Crime', 9648: 'Crime', 35: 'Comedy', 18: 'Drama'};

  /// The moods TMDB's genres put [t] in, in deck order.
  static List<String> automatic(TmdbTitle t) {
    final map = t.kind == 'tv' ? tvGenres : movieGenres;
    final found = {for (final g in t.genres) ?map[g]};
    return [
      for (final m in pickable)
        if (found.contains(m)) m,
    ];
  }

  /// Titles on one card at most (TV Studio's perCard).
  static const perCard = 20;
}

/// A title on the watchlist: TMDB's facts, the app it opens in, and its moods when chosen by hand.
class WatchTitle {
  const WatchTitle(this.tmdb, {this.app, this.moods, this.tvKey, this.cutOut});
  final TmdbTitle tmdb;

  /// The key the TV had this title under when it came from there (watchlist_tv.dart): its picture, place and link are
  /// the TV's own. Null for a title added here.
  final String? tvKey;

  /// The streaming app's package; null when the TV has none of them.
  final String? app;

  /// Chosen by hand; null means from its genres (Moods.automatic).
  final List<String>? moods;

  /// The character cut out for it on this Mac, instead of its poster (or of the picture the TV has).
  final CutOut? cutOut;

  String get key => tvKey ?? tmdb.key;

  List<String> get moodsShown {
    final own = moods;
    if (own == null) return Moods.automatic(tmdb);
    return [
      for (final m in Moods.pickable)
        if (own.contains(m)) m,
    ];
  }

  WatchTitle copyWith({String? app, List<String>? moods, bool autoMoods = false}) => WatchTitle(
    tmdb,
    app: app ?? this.app,
    moods: autoMoods ? null : moods ?? this.moods,
    tvKey: tvKey,
    cutOut: cutOut,
  );

  /// The same title standing as [c], or as its poster (or the TV's picture) with null.
  WatchTitle withCutOut(CutOut? c) => WatchTitle(tmdb, app: app, moods: moods, tvKey: tvKey, cutOut: c);

  /// The same title with what TMDB says about it.
  WatchTitle withFacts(TmdbTitle facts) => WatchTitle(facts, app: app, moods: moods, tvKey: tvKey, cutOut: cutOut);

  Map<String, Object?> toJson() => {
    ...tmdb.toJson(),
    'app': ?app,
    'moods': ?moods,
    'tv': ?tvKey,
    'cut': ?cutOut?.toJson(),
  };

  static WatchTitle? fromJson(Object? j) {
    final t = TmdbTitle.fromJson(j);
    if (t == null || j is! Map) return null;
    return WatchTitle(
      t,
      app: j['app'] is String ? j['app'] as String : null,
      moods: j['moods'] is List
          ? [
              for (final m in j['moods'] as List)
                if (m is String) m,
            ]
          : null,
      tvKey: j['tv'] is String ? j['tv'] as String : null,
      cutOut: CutOut.fromJson(j['cut']),
    );
  }
}

/// The person's watchlist and its settings: the same on every theme, kept in this app's support folder
/// (watchlist.json: titles, their apps and moods, and the switches; never the TMDB key).
class WatchlistData {
  WatchlistData({
    List<WatchTitle>? titles,
    Map<String, Object>? settings,
    this.tv,
    List<WatchTitle>? aside,
    this.synced,
  }) : titles = titles ?? [],
       settings = settings ?? {},
       aside = aside ?? [];

  final List<WatchTitle> titles;

  /// The launcher's keys as set on the Watchlist and Moods pages (WatchlistKeys.settingKeys); unset keeps the
  /// launcher's default.
  final Map<String, Object> settings;

  /// The TV's own lists, when they came from one (Start from this TV); null when every title was added here.
  final TvLists? tv;

  /// Titles this device had that aren't on the TV the list came from: offered on the Watchlist page.
  final List<WatchTitle> aside;

  /// What the TV last had, as read or sent.
  SyncedLists? synced;

  static const maxTitles = 140;

  /// The lists in a TV's config, less the titles taken off on the TV.
  static WatchlistData fromTv(
    Map<String, Object?> config, {
    Map<String, String> sums = const {},
    Set<String> removed = const {},
  }) {
    final items = TvLists.maps(config[WatchlistKeys.items]);
    final deck = TvLists.maps(config[WatchlistKeys.deckTitles])..removeWhere((r) => removed.contains(TvLists.keyOf(r)));
    final moods = [
      for (final m in TvLists.maps(config[WatchlistKeys.deckMoods]))
        TvMood(m, [
          for (final k in TvLists.strings(m['titles']))
            if (!removed.contains(k)) k,
        ]),
    ];
    final settings = {for (final k in WatchlistKeys.settingKeys) k: ?config[k]};
    if (items.isEmpty && deck.isEmpty && moods.isEmpty) return WatchlistData(settings: settings);
    final tv = TvLists(
      items: items,
      deck: deck,
      moods: moods,
      files: {for (final p in WatchlistKeys.pathsIn(config)) p: ?sums[p]},
    );
    final byDeck = {for (final d in deck) TvLists.keyOf(d): d};
    final titles = <String, WatchTitle>{};
    for (final r in tv.inOrder) {
      final k = TvLists.keyOf(r);
      if (!removed.contains(k)) titles.putIfAbsent(k, () => TvLists.titleOf(r, deck: byDeck[k]));
    }
    return WatchlistData(titles: [...titles.values], settings: settings, tv: tv);
  }

  /// Takes [key] off the list and every mood card.
  void removeTitle(String key) {
    titles.removeWhere((t) => t.key == key);
    removeFromDeck(key);
  }

  /// Takes [key] off every mood card, leaving the lineup as it is.
  void removeFromDeck(String key) {
    tv?.deck.removeWhere((r) => TvLists.keyOf(r) == key);
    for (final m in tv?.moods ?? const <TvMood>[]) {
      m.titles.remove(key);
    }
  }

  /// The mood cards [t] is on, "Anything at all" left out.
  List<String> moodsOf(WatchTitle t) {
    final lists = tv;
    if (lists == null || (t.tvKey == null && lists.deckTitle(t.key) == null)) return t.moodsShown;
    return [
      for (final m in lists.moods)
        if (m.name != Moods.anything && m.titles.contains(t.key)) m.name,
    ];
  }

  /// Whether [t] can go on mood cards: they show its poster, so a cut-out from the TV without one can't.
  bool canHaveMoods(WatchTitle t) {
    final lists = tv;
    if (lists == null || t.tvKey == null || lists.deckTitle(t.key) != null) return true;
    final item = lists.item(t.key);
    return item != null && TvLayout.deckFromItem(item, t) != null;
  }

  /// Importing a TMDB watchlist into [have]: the titles not on it yet, in [incoming]'s order, as many as fit under
  /// [maxTitles]. The list's own titles keep their places (the person may have ordered them); new ones go at the end.
  static ({List<TmdbTitle> add, int already, int noRoom}) importPlan(List<WatchTitle> have, List<TmdbTitle> incoming) {
    final seen = {for (final t in have) t.key};
    final add = <TmdbTitle>[];
    var already = 0, noRoom = 0;
    for (final t in incoming) {
      if (seen.contains(t.key)) {
        if (have.any((h) => h.key == t.key)) already++;
        continue;
      }
      seen.add(t.key);
      if (have.length + add.length >= maxTitles) {
        noRoom++;
      } else {
        add.add(t);
      }
    }
    return (add: add, already: already, noRoom: noRoom);
  }

  /// TMDB keeps films and shows apart, each oldest first; they come in turn, one of each, then the rest of the
  /// longer one (as TV Studio reads it).
  static List<TmdbTitle> interleave(List<TmdbTitle> movies, List<TmdbTitle> shows) => [
    for (var i = 0; i < movies.length || i < shows.length; i++) ...[
      if (i < movies.length) movies[i],
      if (i < shows.length) shows[i],
    ],
  ];

  Map<String, Object?> toJson() => {
    'titles': [for (final t in titles) t.toJson()],
    'settings': settings,
    'tv': ?tv?.toJson(),
    if (aside.isNotEmpty) 'aside': [for (final t in aside) t.toJson()],
    'synced': ?synced?.toJson(),
  };

  static WatchlistData fromJson(Object? j) {
    if (j is! Map) return WatchlistData();
    final titles = <WatchTitle>[];
    final seen = <String>{};
    if (j['titles'] is List) {
      for (final t in j['titles'] as List) {
        final w = WatchTitle.fromJson(t);
        if (w != null && seen.add(w.key) && titles.length < maxTitles) titles.add(w);
      }
    }
    final settings = <String, Object>{};
    if (j['settings'] is Map) {
      for (final e in (j['settings'] as Map).entries) {
        if (e.key is String && WatchlistKeys.settingKeys.contains(e.key) && e.value != null) {
          settings[e.key as String] = e.value as Object;
        }
      }
    }
    return WatchlistData(
      titles: titles,
      settings: settings,
      tv: TvLists.fromJson(j['tv']),
      aside: [
        if (j['aside'] is List)
          for (final t in j['aside'] as List) ?WatchTitle.fromJson(t),
      ],
      synced: SyncedLists.fromJson(j['synced']),
    );
  }

  /// Read from [file]; empty when there is none or it doesn't parse.
  static WatchlistData load(File file) {
    try {
      return fromJson(jsonDecode(file.readAsStringSync()));
    } catch (_) {
      return WatchlistData();
    }
  }

  /// Written to a temporary file and renamed over [file], so a cut never leaves half a list.
  void save(File file) {
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.new');
    tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(toJson()), flush: true);
    tmp.renameSync(file.path);
  }
}

/// The two pictures a title sends: its poster (the lineup's figure and the mood card's poster) and its scene
/// (the darkened black-and-white backdrop behind both).
typedef TitlePictures = ({Uint8List poster, Uint8List? scene});

/// A cut-out's files as sent: the figure at its size on the TV, its glow, and its scene.
typedef CutOutFiles = ({Uint8List image, Uint8List glow, Uint8List? scene});

abstract final class WatchlistKeys {
  static const watchlist = 'watchlist',
      heading = 'watchlist_heading',
      items = 'watchlist_items',
      remove = 'watchlist_remove',
      removeHold = 'watchlist_remove_hold',
      deck = 'mood_deck',
      deckHeading = 'mood_deck_heading',
      deckTitles = 'mood_deck_titles',
      deckMoods = 'mood_deck_moods',
      posters = 'mood_posters',
      postersHeading = 'mood_posters_heading',
      watched = 'mood_watched',
      surpriseReel = 'mood_surprise_reel',
      keepWatching = 'keep_watching',
      keepWatchingHeading = 'keep_watching_heading',
          // The TV Studio figures' own movement in the lineup; kept as the TV has it.
          effects =
          'watchlist_effects',
          // Which moods have a card, by name; this app's own setting, never sent.
          moodsShown =
          'moods_shown';

  /// What the pages set (WatchlistData.settings); the lists are made from the titles.
  static const settingKeys = {
    watchlist,
    heading,
    remove,
    removeHold,
    deck,
    deckHeading,
    posters,
    postersHeading,
    watched,
    surpriseReel,
    keepWatching,
    keepWatchingHeading,
    effects,
    moodsShown,
  };

  /// Every key this app may write, for the theme check.
  static const configKeys = {
    watchlist,
    heading,
    items,
    remove,
    removeHold,
    deck,
    deckHeading,
    deckTitles,
    deckMoods,
    posters,
    postersHeading,
    watched,
    surpriseReel,
    keepWatching,
    keepWatchingHeading,
    effects,
  };

  /// Every picture [config]'s lists name.
  static Set<String> pathsIn(Map<String, Object?> config) => {
    for (final (list, fields) in const [
      (items, ['image', 'glow', 'scene']),
      (deckTitles, ['poster', 'backdrop']),
    ])
      for (final m in TvLists.maps(config[list]))
        for (final f in fields)
          if (m[f] case final String p when p.trim().isNotEmpty) p,
  };

  /// [config] less the titles [removed]: in the lineup, on the mood cards and off each card.
  static Map<String, Object?> without(Map<String, Object?> config, Set<String> removed) {
    List<RawMap> less(String k) => TvLists.maps(config[k])..removeWhere((r) => removed.contains(TvLists.keyOf(r)));
    return {
      ...config,
      for (final k in const [items, deckTitles])
        if (config[k] is List) k: less(k),
      if (config[deckMoods] is List)
        deckMoods: [
          for (final m in TvLists.maps(config[deckMoods]))
            {
              ...m,
              'titles': [
                for (final t in TvLists.strings(m['titles']))
                  if (!removed.contains(t)) t,
              ],
            },
        ],
    };
  }

  /// Where a title's pictures go in the theme.
  static String posterFile(String key) => 'watchlist/$key.jpg';
  static String sceneFile(String key) => 'watchlist/$key-scene.jpg';

  /// Titles on one page of the lineup (the launcher takes up to 7): six posters fit across without hiding each other.
  static const perPage = 6;

  /// The lineup for posters, as shares of the screen: rows alternate front and back (front first), evenly across
  /// 12 % to 88 % of the width like TV Studio's, the front row a little bigger and lower. The launcher fades the
  /// bottom tenth to black and darkens the top for the heading, so the posters stand between.
  static const front = (bottom: 0.78, height: 0.44), back = (bottom: 0.70, height: 0.37);

  static List<({int row, double x, double bottom, double height})> slots(int n) {
    if (n <= 0) return const [];
    if (n == 1) return [(row: 1, x: 0.5, bottom: front.bottom, height: front.height)];
    return [
      for (var i = 0; i < n; i++)
        i.isEven
            ? (row: 1, x: 0.12 + 0.76 * (i + 0.5) / n, bottom: front.bottom, height: front.height)
            : (row: 0, x: 0.12 + 0.76 * (i + 0.5) / n, bottom: back.bottom, height: back.height),
    ];
  }

  static double round(double v) => (v * 10000).round() / 10000;

  /// How OK on the TV opens [t]: its app's search for the title, with the app's start. Null without an app.
  static ({String package, String uri, String component, int flags, Map<String, String> extras, String app})? linkOf(
    WatchTitle t,
  ) {
    final a = StreamingApp.of(t.app);
    if (a == null) return null;
    return (
      package: a.package,
      uri: a.search(t.tmdb.title),
      component: a.component,
      flags: a.flags,
      extras: a.extras,
      app: a.name,
    );
  }

  /// The link's keys as watchlist_items and mood_deck_titles have them; empty without an app.
  static Map<String, Object> linkJson(WatchTitle t) {
    final link = linkOf(t);
    if (link == null) return const {};
    return {
      'package': link.package,
      'uri': link.uri,
      'component': link.component,
      if (link.flags != 0) 'flags': '0x${link.flags.toRadixString(16).toUpperCase()}',
      if (link.extras.isNotEmpty) 'extras': link.extras,
      'app': link.app,
    };
  }

  /// [t]'s place in the lineup, as a poster or the character cut out for it.
  static Map<String, Object> itemEntry(
    WatchTitle t,
    TitlePictures p, {
    required int page,
    required ({int row, double x, double bottom, double height}) slot,
  }) => {
    'key': t.key,
    'title': t.tmdb.title,
    'image': posterFile(t.key),
    if (p.scene != null) 'scene': sceneFile(t.key),
    'page': page,
    'row': slot.row,
    'x': round(slot.x),
    'bottom': slot.bottom,
    'height': slot.height,
    ...linkJson(t),
    ...?t.cutOut?.item(t.key, row: slot.row, x: slot.x),
  };

  /// [t] on the mood cards; null without an app to open it.
  static Map<String, Object>? deckEntry(WatchTitle t, TitlePictures p) => linkOf(t) == null
      ? null
      : {
          'key': t.key,
          'title': t.tmdb.title,
          'poster': posterFile(t.key),
          if (p.scene != null) 'backdrop': sceneFile(t.key),
          if (t.tmdb.year.isNotEmpty) 'year': t.tmdb.year,
          ...linkJson(t),
        };

  /// The config keys for [d]: the settings, then watchlist_items and the deck made from the titles that have their
  /// pictures in [pictures] (a title whose pictures aren't ready is left out, as the launcher would skip it). With
  /// the watchlist off, nothing but keep_watching is written.
  /// Lists that came from a TV go back as they came, with what was changed here (watchlist_tv.dart); [has] says
  /// whether this device has a picture of theirs.
  static Map<String, Object> config(
    WatchlistData d,
    Map<String, TitlePictures> pictures, {
    bool Function(String path)? has,
  }) {
    if (d.tv case final tv?) return TvLayout.config(d, tv, pictures, has ?? (_) => true);
    final s = d.settings;
    final out = <String, Object>{
      for (final k in const [keepWatching, keepWatchingHeading]) k: ?s[k],
    };
    if (s[watchlist] != true) return out;
    final ready = [
      for (final t in d.titles.take(WatchlistData.maxTitles))
        if (pictures.containsKey(t.key)) t,
    ];
    if (ready.isEmpty) return out;
    out[watchlist] = true;
    for (final k in const [heading, remove, removeHold]) {
      if (s[k] case final v?) out[k] = v;
    }
    final lineup = <Map<String, Object>>[];
    for (var p = 0; p * perPage < ready.length; p++) {
      final page = ready.skip(p * perPage).take(perPage).toList();
      final at = slots(page.length);
      for (var i = 0; i < page.length; i++) {
        lineup.add(itemEntry(page[i], pictures[page[i].key]!, page: p, slot: at[i]));
      }
    }
    out[items] = lineup;
    if (s[deck] != true) return out;
    // The deck: titles that can be opened (a link), each mood with its titles in the watchlist's order.
    final openable = [
      for (final t in ready)
        if (linkOf(t) != null) t,
    ].take(200).toList();
    final shown = s[moodsShown] is List ? (s[moodsShown] as List).whereType<String>().toSet() : null;
    final moods = <Map<String, Object>>[];
    for (final m in Moods.all) {
      if (shown != null && !shown.contains(m.name)) continue;
      final keys = [
        for (final t in openable)
          if (m.name == Moods.anything || t.moodsShown.contains(m.name)) t.key,
      ].take(Moods.perCard).toList();
      if (keys.isNotEmpty) moods.add({'name': m.name, 'color': m.color, 'titles': keys});
    }
    if (moods.isEmpty) return out;
    final used = {for (final m in moods) ...(m['titles'] as List).cast<String>()};
    out[deck] = true;
    for (final k in const [deckHeading, posters, postersHeading, watched, surpriseReel]) {
      if (s[k] case final v?) out[k] = v;
    }
    out[deckTitles] = [
      for (final t in openable)
        if (used.contains(t.key)) deckEntry(t, pictures[t.key]!)!,
    ];
    out[deckMoods] = moods;
    return out;
  }

  /// The theme files [config] names: posters and scenes made here ([pictures], by title), the cut-outs made here
  /// ([cutOuts]), and the TV's own ([onTv], by path).
  static Map<String, Uint8List> files(
    Map<String, Object?> config,
    Map<String, TitlePictures> pictures, {
    Map<String, Uint8List> onTv = const {},
    Map<String, CutOutFiles> cutOuts = const {},
  }) {
    final made = <String, Uint8List>{
      for (final e in pictures.entries) ...{posterFile(e.key): e.value.poster, sceneFile(e.key): ?e.value.scene},
      for (final e in cutOuts.entries) ...{
        CutOut.imageFile(e.key): e.value.image,
        CutOut.glowFile(e.key): e.value.glow,
        CutOut.sceneFile(e.key): ?e.value.scene,
      },
    };
    return {for (final p in pathsIn(config)) p: ?made[p] ?? onTv[p]};
  }

  /// The keys watchlist_removed.json lists (TV Studio's flow: titles taken off on the TV, by holding OK).
  static Set<String> removedKeys(String json) {
    try {
      final j = jsonDecode(json);
      final list = j is Map ? j['removed'] : null;
      if (list is! List) return const {};
      return {
        for (final o in list)
          if (o is Map && o['key'] is String && (o['key'] as String).trim().isNotEmpty) (o['key'] as String).trim(),
      };
    } catch (_) {
      return const {};
    }
  }
}

/// Pictures for the TV, made from TMDB's (off the UI thread: Isolate.run).
abstract final class WatchPictures {
  /// The poster as sent: 300 x 450 (2:3), drawn at about 340 to 480 pixels tall by the TV, a baseline JPEG.
  static const posterSize = (w: 300, h: 450);

  /// The scene: 1280 x 720, black and white and darkened, the edges darker still (TV Studio's Cutout.scene).
  static const sceneSize = (w: 1280, h: 720);

  static Uint8List poster(Uint8List source) {
    final src = img.decodeImage(source);
    if (src == null) throw const FormatException('not a picture');
    return img.encodeJpg(_cover(src, posterSize.w, posterSize.h), quality: 88);
  }

  static Uint8List scene(Uint8List source) {
    final src = img.decodeImage(source);
    if (src == null) throw const FormatException('not a picture');
    final s = _cover(src, sceneSize.w, sceneSize.h);
    final cx = s.width / 2, cy = s.height / 2;
    for (final p in s) {
      final grey = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      final dx = (p.x - cx) / cx, dy = (p.y - cy) / cy;
      final edge = (dx * dx + dy * dy).clamp(0.0, 1.0);
      final v = grey * 0.42 * (1 - 0.45 * edge);
      p
        ..r = v
        ..g = v
        ..b = v;
    }
    return img.encodeJpg(s, quality: 82);
  }

  /// [src] scaled to cover [w] x [h] and cropped in the middle.
  static img.Image _cover(img.Image src, int w, int h) {
    final scale = [w / src.width, h / src.height].reduce((a, b) => a > b ? a : b);
    final sw = (src.width * scale).ceil(), sh = (src.height * scale).ceil();
    final resized = img.copyResize(src, width: sw, height: sh, interpolation: img.Interpolation.average);
    return img.copyCrop(resized, x: (sw - w) ~/ 2, y: (sh - h) ~/ 2, width: w, height: h);
  }
}
