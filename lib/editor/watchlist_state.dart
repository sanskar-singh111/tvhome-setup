// The Watchlist and Moods pages' state: the person's TMDB key, their watchlist, search, and the settings, the same on
// every theme. The editor lays watchlistConfig over each theme's config (editor_controller.dart), so the mini TV shows
// it and Put on TV sends it with the posters and scenes.
//
// The key: read from and written to the OS's secret store (Keychain, Credential Manager, Android Keystore) under
// "tmdb-key", shown only masked, sent only to TMDB from this device. Never to the TV (the launcher has no use for it),
// never to the log, never to a file. Without a key the watchlist and the mood cards are off.
//
// The list and settings are kept in the support folder (watchlist.json), the pictures made for the TV beside it
// (watchlist-pictures/), so they survive a restart; the posters TMDB serves are fetched once per title.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../core/secrets/secret_store.dart';
import '../core/setup_log.dart';
import '../core/tmdb.dart';
import '../core/watchlist.dart';

/// Where the key stands, for the page.
enum KeyState { loading, none, saved, checking, works }

class WatchlistState extends ChangeNotifier {
  WatchlistState({required this.secrets, required this.folder, required this.log, this.appsOnTv}) {
    data = WatchlistData.load(_file);
    _loadPictures();
    _loadKey();
  }

  final SecretStore? secrets;
  final Directory folder;
  final SetupLog log;

  /// The TV's apps (packages), for the app a title opens in; null without a TV.
  Set<String>? Function()? appsOnTv;

  /// How TMDB is reached and pictures are made; tests put their own here (no network, placeholder pictures).
  static TmdbClient client = TmdbClient();
  static Future<TitlePictures> Function(TmdbClient client, TmdbTitle t) makePictures = _fromTmdb;
  static String region = regionOf(Platform.localeName);

  static const secretName = 'tmdb-key';

  File get _file => File('${folder.path}/watchlist.json');
  Directory get _pictureDir => Directory('${folder.path}/watchlist-pictures');

  late WatchlistData data;

  /// Bumped on every change, so the config is made once per change.
  int rev = 0;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _searchTimer?.cancel();
    super.dispose();
  }

  void _changed({bool save = true}) {
    rev++;
    if (save) {
      try {
        data.save(_file);
      } catch (e) {
        log.add('watchlist: the list couldn\'t be saved: ${e.runtimeType}');
      }
    }
    if (!_disposed) notifyListeners();
  }

  // ---- the key ----

  TmdbKey? _key;
  KeyState keyState = KeyState.loading;

  /// What went wrong with the key or TMDB last, in words.
  String? keyProblem;

  /// True when the key could only be kept for this session (no secret store here, or it failed).
  bool keyInMemoryOnly = false;

  bool get hasKey => _key != null;
  String? get maskedKey => _key?.masked;
  String? get keyKind => _key?.kind;

  /// The watchlist and the moods work only with a key.
  bool get on => hasKey;

  Future<void> _loadKey() async {
    try {
      final v = await secrets?.read(secretName);
      _key = v == null ? null : TmdbKey.parse(v);
    } catch (e) {
      log.add('watchlist: the secret store couldn\'t be read: ${e.runtimeType}');
    }
    keyState = _key == null ? KeyState.none : KeyState.saved;
    if (_key != null) log.add('watchlist: a TMDB ${_key!.kind} is saved');
    rev++;
    if (!_disposed) notifyListeners();
    if (_key != null) unawaited(_fetchMissingPictures());
  }

  /// Saves [text] as the key, if it looks like one, then checks it. Returns what's wrong with it, or null.
  Future<String?> saveKey(String text) async {
    final k = TmdbKey.parse(text);
    if (k == null) {
      return 'That doesn\'t look like a TMDB key. Copy the API key (32 letters and digits) or the API Read Access '
          'Token from your TMDB account.';
    }
    keyInMemoryOnly = false;
    try {
      final s = secrets;
      if (s == null) {
        keyInMemoryOnly = true;
      } else {
        await s.write(secretName, k.value);
      }
    } catch (e) {
      keyInMemoryOnly = true;
      log.add('watchlist: the key couldn\'t go into ${secrets?.label}: ${e.runtimeType}');
    }
    _key = k;
    keyState = KeyState.saved;
    log.add('watchlist: TMDB ${k.kind} saved${keyInMemoryOnly ? ' for this session only' : ' in ${secrets!.label}'}');
    rev++;
    notifyListeners();
    await checkKey();
    unawaited(_fetchMissingPictures());
    return null;
  }

  Future<void> removeKey() async {
    try {
      await secrets?.delete(secretName);
    } catch (e) {
      log.add('watchlist: the key couldn\'t be removed from the secret store: ${e.runtimeType}');
    }
    _key = null;
    keyState = KeyState.none;
    keyProblem = null;
    results = const [];
    log.add('watchlist: TMDB key removed');
    _changed(save: false);
  }

  /// Check key: one call to TMDB that tells a wrong key from TMDB not being reachable.
  Future<void> checkKey() async {
    final k = _key;
    if (k == null) return;
    keyState = KeyState.checking;
    keyProblem = null;
    notifyListeners();
    try {
      await client.check(k);
      keyState = KeyState.works;
      log.add('watchlist: the key works (TMDB at ${client.host})');
    } on TmdbProblem catch (p) {
      keyState = KeyState.saved;
      keyProblem = p.message;
      log.add('watchlist: check key: ${p.kind.name}');
    }
    if (!_disposed) notifyListeners();
  }

  // ---- search ----

  String query = '';
  List<TmdbTitle> results = const [];
  bool searching = false;
  String? searchProblem;
  Timer? _searchTimer;
  int _searchRun = 0;

  /// Searches TMDB for [q] after a short pause; only the words typed are sent.
  void search(String q, {Duration pause = const Duration(milliseconds: 450)}) {
    query = q;
    _searchTimer?.cancel();
    final words = q.trim();
    if (words.length < 2 || _key == null) {
      results = const [];
      searching = false;
      searchProblem = null;
      notifyListeners();
      return;
    }
    searching = true;
    notifyListeners();
    _searchTimer = Timer(pause, () => _runSearch(words));
  }

  Future<void> _runSearch(String words) async {
    final run = ++_searchRun;
    try {
      final found = await client.search(_key!, words);
      if (run != _searchRun || _disposed) return;
      results = found.take(12).toList();
      searchProblem = found.isEmpty ? 'Nothing on TMDB by that name.' : null;
    } on TmdbProblem catch (p) {
      if (run != _searchRun || _disposed) return;
      results = const [];
      searchProblem = p.message;
      // The kind only: never the words searched.
      log.add('watchlist: search: ${p.kind.name}');
    }
    searching = false;
    notifyListeners();
  }

  // ---- the list ----

  List<WatchTitle> get titles => data.titles;
  bool contains(String key) => data.titles.any((t) => t.key == key);

  /// The pictures made for each title, by key.
  final Map<String, TitlePictures> pictures = {};

  /// Titles whose pictures are being fetched, and those that couldn't be.
  final Set<String> fetching = {}, failed = {};

  /// Adding [t]: at the end of the list, its app from where it streams, its pictures fetched.
  Future<void> add(TmdbTitle t) async {
    if (contains(t.key) || data.titles.length >= WatchlistData.maxTitles || _key == null) return;
    data.titles.add(WatchTitle(t));
    log.mark('watchlist: added a ${t.kind}, ${data.titles.length} in all');
    _changed();
    await Future.wait([_suggestApp(t), _fetchPictures(t)]);
  }

  Future<void> _suggestApp(TmdbTitle t) async {
    Providers found = const [];
    try {
      found = await client.providers(_key!, t, region);
    } on TmdbProblem catch (p) {
      log.add('watchlist: where it streams: ${p.kind.name}');
    }
    final i = data.titles.indexWhere((x) => x.key == t.key);
    if (i < 0 || data.titles[i].app != null) return;
    final app = StreamingApp.suggest(found, appsOnTv?.call());
    if (app == null) return;
    data.titles[i] = data.titles[i].copyWith(app: app);
    _changed();
  }

  void remove(String key) {
    data.titles.removeWhere((t) => t.key == key);
    pictures.remove(key);
    if (picked == key) picked = null;
    for (final f in [_posterFile(key), _sceneFile(key)]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    log.mark('watchlist: removed one, ${data.titles.length} left');
    _changed();
  }

  /// Moves the title at [from] to place [to] (as onReorderItem gives it: where it ends up).
  void move(int from, int to) {
    final n = data.titles.length;
    if (from < 0 || from >= n || to < 0 || to >= n || from == to) return;
    data.titles.insert(to, data.titles.removeAt(from));
    log.mark('watchlist: moved');
    _changed();
  }

  /// The title open on the page; the mini TV shows it selected. Not saved.
  String? picked;

  void pick(String? key) {
    picked = key;
    notifyListeners();
  }

  void setApp(String key, String package) {
    final i = data.titles.indexWhere((t) => t.key == key);
    if (i < 0 || StreamingApp.of(package) == null) return;
    data.titles[i] = data.titles[i].copyWith(app: package);
    _changed();
  }

  /// Puts [key] in [mood] or takes it out; the first change keeps its genres' moods as the start.
  void toggleMood(String key, String mood) {
    final i = data.titles.indexWhere((t) => t.key == key);
    if (i < 0 || !Moods.pickable.contains(mood)) return;
    final now = [...data.titles[i].moodsShown];
    now.contains(mood) ? now.remove(mood) : now.add(mood);
    data.titles[i] = data.titles[i].copyWith(moods: now);
    _changed();
  }

  void moodsFromGenres(String key) {
    final i = data.titles.indexWhere((t) => t.key == key);
    if (i < 0) return;
    data.titles[i] = data.titles[i].copyWith(autoMoods: true);
    _changed();
  }

  /// Takes the titles removed on the TV off the list; returns how many were.
  int dropRemoved(Set<String> keys) {
    final before = data.titles.length;
    for (final k in keys) {
      if (contains(k)) remove(k);
    }
    return before - data.titles.length;
  }

  // ---- settings ----

  T setting<T>(String key, T fallback) => data.settings[key] is T ? data.settings[key] as T : fallback;

  void set(String key, Object? value) {
    if (!WatchlistKeys.settingKeys.contains(key)) return;
    if (value == null || (value is String && value.isEmpty)) {
      data.settings.remove(key);
    } else {
      data.settings[key] = value;
    }
    log.mark('watchlist: $key');
    _changed();
  }

  /// The moods with a card; all of them unless some were turned off.
  Set<String> get moodsShown {
    final v = data.settings[WatchlistKeys.moodsShown];
    return v is List ? v.whereType<String>().toSet() : {for (final m in Moods.all) m.name};
  }

  void showMood(String mood, bool show) {
    final now = moodsShown;
    show ? now.add(mood) : now.remove(mood);
    set(WatchlistKeys.moodsShown, [
      for (final m in Moods.all)
        if (now.contains(m.name)) m.name,
    ]);
  }

  // ---- what goes to the TV ----

  ({int rev, bool on, Map<String, Object> config})? _made;

  /// The config keys for the TV: the watchlist and the deck with a key, else only Keep watching.
  Map<String, Object> get config {
    final m = _made;
    if (m != null && m.rev == rev && m.on == on) return m.config;
    final c = on
        ? WatchlistKeys.config(data, pictures)
        : WatchlistKeys.config(
            WatchlistData(
              settings: {
                for (final k in const [WatchlistKeys.keepWatching, WatchlistKeys.keepWatchingHeading])
                  k: ?data.settings[k],
              },
            ),
            const {},
          );
    return (_made = (rev: rev, on: on, config: c)).config;
  }

  /// The posters and scenes [config] names.
  Map<String, Uint8List> get files => WatchlistKeys.files(config, pictures);

  /// Waits for pictures still being fetched, so Put on TV sends every title that can have them.
  Future<void> settled() async {
    while (_inFlight.isNotEmpty) {
      await Future.wait(List.of(_inFlight));
    }
  }

  // ---- pictures ----

  final Set<Future<void>> _inFlight = {};

  File _posterFile(String key) => File('${_pictureDir.path}/$key-poster.jpg');
  File _sceneFile(String key) => File('${_pictureDir.path}/$key-scene.jpg');

  void _loadPictures() {
    for (final t in data.titles) {
      final p = _posterFile(t.key), s = _sceneFile(t.key);
      try {
        if (p.existsSync()) {
          pictures[t.key] = (poster: p.readAsBytesSync(), scene: s.existsSync() ? s.readAsBytesSync() : null);
        }
      } catch (_) {}
    }
  }

  Future<void> _fetchMissingPictures() async {
    for (final t in List.of(data.titles)) {
      if (!pictures.containsKey(t.key) && !fetching.contains(t.key)) await _fetchPictures(t.tmdb);
    }
  }

  /// Fetches more pictures for the titles that have none yet (after TMDB couldn't be reached).
  Future<void> retryPictures() async {
    failed.clear();
    notifyListeners();
    await _fetchMissingPictures();
  }

  Future<void> _fetchPictures(TmdbTitle t) {
    final f = _fetch(t);
    _inFlight.add(f);
    return f.whenComplete(() => _inFlight.remove(f));
  }

  Future<void> _fetch(TmdbTitle t) async {
    fetching.add(t.key);
    failed.remove(t.key);
    notifyListeners();
    try {
      final p = await makePictures(client, t);
      if (!contains(t.key)) return;
      pictures[t.key] = p;
      try {
        _pictureDir.createSync(recursive: true);
        _posterFile(t.key).writeAsBytesSync(p.poster, flush: true);
        if (p.scene case final s?) _sceneFile(t.key).writeAsBytesSync(s, flush: true);
      } catch (_) {}
      log.add(
        'watchlist: pictures made, poster ${p.poster.length ~/ 1024} KB'
        '${p.scene == null ? ', no scene' : ', scene ${p.scene!.length ~/ 1024} KB'}',
      );
    } on TmdbProblem catch (p) {
      failed.add(t.key);
      log.add('watchlist: pictures: ${p.kind.name}');
    } catch (e) {
      failed.add(t.key);
      log.add('watchlist: pictures couldn\'t be made: ${e.runtimeType}');
    } finally {
      fetching.remove(t.key);
      _changed(save: false);
    }
  }

  /// TMDB's poster (w342) and backdrop (w1280), made into the TV's pictures off the UI thread.
  static Future<TitlePictures> _fromTmdb(TmdbClient client, TmdbTitle t) async {
    final posterPath = t.posterPath;
    if (posterPath == null) throw TmdbProblem.odd;
    final poster = await client.picture(posterPath, 'w342');
    final backdropPath = t.backdropPath;
    final backdrop = backdropPath == null ? null : await client.picture(backdropPath, 'w1280');
    return Isolate.run(() {
      return (poster: WatchPictures.poster(poster), scene: backdrop == null ? null : WatchPictures.scene(backdrop));
    });
  }
}
