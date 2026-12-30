// The Watchlist and Moods pages' state: the person's TMDB key, their watchlist, search, and the settings, the same on
// every theme. The editor lays watchlistConfig over each theme's config (editor_controller.dart), so the mini TV shows
// it and Put on TV sends it with the posters and scenes.
//
// The key: read from and written to the OS's secret store (Keychain, Credential Manager, Android Keystore) under
// "tmdb-key", shown only masked, sent only to TMDB from this device. Never to the TV (the launcher has no use for it),
// never to the log, never to a file. Without a key the watchlist and the mood cards are off.
//
// Import my TMDB watchlist: TMDB's own v4 sign-in. The app asks TMDB for a request token, the person approves it on
// themoviedb.org in their own browser (their password goes only to TMDB), and the app swaps it for their access
// token, which is kept in the secret store under "tmdb-user" next to the key. With it the app only reads their
// watchlist (films and shows); it never changes anything on TMDB. The token, the account id and the username never
// go to the log, a file or the screen. Sign out of TMDB forgets it here and ends it on TMDB too.
//
// The list and settings are kept in the support folder (watchlist.json), the pictures made for the TV beside it
// (watchlist-pictures/), so they survive a restart; the posters TMDB serves are fetched once per title.
//
// A title's character can be cut out of its TMDB pictures on a Mac (macOS 14 or newer; platform/cut_out.dart,
// core/cut_out.dart). The figure is kept beside the posters and made into the TV's files only when it's sent, at the
// size its place gives it; the mini TV draws the figure itself, so a move or a new size shows at once.
//
// A list that came from a TV (takeFromTv, core/watchlist_tv.dart) works without a key: its titles, cards and pictures
// are the TV's own. Only searching for new titles needs one.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/cut_out.dart';
import '../core/secrets/secret_store.dart';
import '../core/setup_log.dart';
import '../core/tmdb.dart';
import '../core/tv_theme.dart';
import '../core/watchlist.dart';
import '../core/watchlist_tv.dart';
import '../platform/cut_out.dart';
import '../platform/open_link.dart';

/// Where the key stands, for the page.
enum KeyState { loading, none, saved, checking, works }

/// Where the person's TMDB sign-in stands, for the page.
enum SignIn { loading, out, starting, waiting, finishing, signedIn }

/// Looking for a title's character: how far it is, then what was found (empty: no one) or what went wrong.
typedef CutOutSearch = ({String key, int done, int total, List<FoundCutOut>? found, Uint8List? scene, String? problem});

class WatchlistState extends ChangeNotifier {
  WatchlistState({required this.secrets, required this.folder, required this.log, this.appsOnTv}) {
    data = WatchlistData.load(_file);
    _loadPictures();
    _loadTvPictures();
    _loadKey();
    _loadUser();
    _askCutOuts();
  }

  final SecretStore? secrets;
  final Directory folder;
  final SetupLog log;

  /// The TV's apps (packages), for the app a title opens in; null without a TV.
  Set<String>? Function()? appsOnTv;

  /// How TMDB is reached and pictures are made; tests put their own here (no network, placeholder pictures).
  static TmdbClient client = TmdbClient();
  static Future<TitlePictures> Function(TmdbClient client, TmdbTitle t) makePictures = _fromTmdb;
  static CutOutMaker cutter = CutOutMaker();
  static String region = regionOf(Platform.localeName);

  /// Opens TMDB's approve page in the browser; tests put their own here.
  static Future<bool> Function(Uri url) openPage = openLink;

  /// How often the app asks TMDB whether the person has approved yet, while it waits.
  static Duration approvalPoll = const Duration(seconds: 4);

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
    _poll?.cancel();
    if (_adjusting?.isActive ?? false) {
      _adjusting!.cancel();
      _save();
    }
    super.dispose();
  }

  void _changed({bool save = true}) {
    rev++;
    if (save) _save();
    if (!_disposed) notifyListeners();
  }

  void _save() {
    try {
      data.save(_file);
    } catch (e) {
      log.add('watchlist: the list couldn\'t be saved: ${e.runtimeType}');
    }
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

  /// Titles are found and added with a key; a list that came from the TV is there without one.
  bool get on => hasKey || data.tv != null;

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

  // ---- the person's TMDB sign-in, and importing their watchlist ----

  TmdbUser? _user;
  SignIn signIn = SignIn.loading;

  /// What went wrong signing in or importing, in words; null when nothing did.
  String? signInProblem;

  /// The approve page, while the app waits for the person to approve it.
  Uri? approvePage;

  /// False when TMDB's website didn't answer on this network as the sign-in started (some ISPs block it).
  bool siteReachable = true;

  /// True when the sign-in could only be kept for this session (no secret store here, or it failed).
  bool userInMemoryOnly = false;

  bool importing = false;

  /// What the last import did, in words.
  String? imported;

  String? _requestToken;
  Timer? _poll;
  DateTime? _asked;

  bool get signedIn => _user != null;

  /// Signing in needs the app's API Read Access Token; a v3 API key can't ask TMDB for a sign-in.
  bool get keyCanSignIn => _key?.readToken ?? false;

  Future<void> _loadUser() async {
    try {
      _user = TmdbUser.fromSecret(await secrets?.read(TmdbClient.userSecret));
    } catch (e) {
      log.add('watchlist: the TMDB sign-in couldn\'t be read: ${e.runtimeType}');
    }
    // A sign-in started meanwhile is left as it is.
    if (signIn == SignIn.loading) signIn = _user == null ? SignIn.out : SignIn.signedIn;
    if (_user != null) log.add('watchlist: signed in to TMDB');
    if (!_disposed) notifyListeners();
  }

  /// Import my TMDB watchlist: signs in first if needed (opening TMDB's approve page), else imports at once.
  Future<void> importFromTmdb() async {
    if (_user != null) return _import();
    await startSignIn();
  }

  /// Step 1 and 2 of TMDB's sign-in: a request token, and its approve page opened in the browser. Then the app asks
  /// TMDB every few seconds whether it's approved, for up to 15 minutes (as long as TMDB keeps the token).
  Future<void> startSignIn() async {
    final k = _key;
    if (k == null || signIn == SignIn.starting || signIn == SignIn.finishing) return;
    signInProblem = null;
    imported = null;
    if (!k.readToken) {
      signInProblem = TmdbProblem.needsReadToken.message;
      notifyListeners();
      return;
    }
    signIn = SignIn.starting;
    notifyListeners();
    try {
      final reach = client.siteReachable();
      final token = await client.requestToken(k);
      siteReachable = await reach;
      _requestToken = token;
      approvePage = TmdbClient.approvePage(token);
      _asked = DateTime.now();
      signIn = SignIn.waiting;
      log.add('watchlist: TMDB sign-in started${siteReachable ? '' : ', themoviedb.org didn\'t answer here'}');
      if (!_disposed) notifyListeners();
      await openApprovePage();
      _poll?.cancel();
      _poll = Timer.periodic(approvalPoll, (_) => _checkApproved());
    } on TmdbProblem catch (p) {
      signIn = _user == null ? SignIn.out : SignIn.signedIn;
      signInProblem = p.message;
      log.add('watchlist: TMDB sign-in: ${p.kind.name}');
      if (!_disposed) notifyListeners();
    }
  }

  /// Opens the approve page (again). False when no browser could be asked.
  Future<bool> openApprovePage() async {
    final page = approvePage;
    if (page == null) return false;
    final ok = await openPage(page);
    if (!ok) log.add('watchlist: no browser opened TMDB\'s page');
    return ok;
  }

  Future<void> _checkApproved() async {
    if (signIn != SignIn.waiting) return;
    if (_asked != null && DateTime.now().difference(_asked!) > const Duration(minutes: 15)) {
      cancelSignIn(problem: TmdbProblem.linkExpired.message);
      return;
    }
    await finishSignIn(quiet: true);
  }

  /// Step 3: swaps the approved request token for the person's access token, keeps it, then imports. [quiet] is the
  /// periodic check: "not approved yet" is no news then.
  Future<void> finishSignIn({bool quiet = false}) async {
    final k = _key, token = _requestToken;
    if (k == null || token == null || signIn != SignIn.waiting) return;
    signIn = SignIn.finishing;
    if (!quiet) signInProblem = null;
    if (!_disposed) notifyListeners();
    final TmdbUser user;
    try {
      user = await client.accessToken(k, token);
    } on TmdbProblem catch (p) {
      if (_disposed || signIn != SignIn.finishing) return;
      if (p.kind == TmdbFailure.notApproved || (quiet && p.kind != TmdbFailure.linkExpired)) {
        signIn = SignIn.waiting;
        if (!quiet) signInProblem = p.message;
      } else {
        cancelSignIn(problem: p.message);
        log.add('watchlist: TMDB sign-in: ${p.kind.name}');
        return;
      }
      notifyListeners();
      return;
    }
    if (_disposed || signIn != SignIn.finishing) return;
    _poll?.cancel();
    _requestToken = null;
    approvePage = null;
    userInMemoryOnly = false;
    try {
      final s = secrets;
      if (s == null) {
        userInMemoryOnly = true;
      } else {
        await s.write(TmdbClient.userSecret, user.toSecret());
      }
    } catch (e) {
      userInMemoryOnly = true;
      log.add('watchlist: the TMDB sign-in couldn\'t go into ${secrets?.label}: ${e.runtimeType}');
    }
    _user = user;
    signIn = SignIn.signedIn;
    signInProblem = null;
    log.add(
      'watchlist: signed in to TMDB${userInMemoryOnly ? ' for this session only' : ' (kept in ${secrets!.label})'}',
    );
    notifyListeners();
    await _import();
  }

  /// Stops waiting for the approval.
  void cancelSignIn({String? problem}) {
    _poll?.cancel();
    _requestToken = null;
    approvePage = null;
    signIn = _user == null ? SignIn.out : SignIn.signedIn;
    signInProblem = problem;
    if (!_disposed) notifyListeners();
  }

  /// Reads the person's TMDB watchlist and adds what isn't on the list yet, at the end, in the order they added it on
  /// TMDB; the list's own titles keep their places. Read only: nothing on TMDB changes.
  Future<void> _import() async {
    final user = _user;
    if (user == null || importing) return;
    importing = true;
    signInProblem = null;
    imported = null;
    notifyListeners();
    try {
      final w = await client.watchlist(user);
      if (_disposed) return;
      final plan = WatchlistData.importPlan(data.titles, WatchlistData.interleave(w.movies, w.shows));
      for (final t in plan.add) {
        data.titles.add(WatchTitle(t));
      }
      final total = w.movies.length + w.shows.length;
      imported = total == 0
          ? 'Your TMDB watchlist is empty.'
          : [
              plan.add.isEmpty
                  ? 'Nothing new on your TMDB watchlist'
                  : 'Added ${_count(plan.add.length)} from your TMDB watchlist',
              if (plan.already > 0) '${_count(plan.already)} ${plan.already == 1 ? 'was' : 'were'} already here',
              if (plan.noRoom > 0) '${_count(plan.noRoom)} didn\'t fit (the TV takes ${WatchlistData.maxTitles})',
            ].join('; ');
      imported = '${imported!.replaceAll(RegExp(r'\.$'), '')}.';
      // Counts only: never a title, the account or the token.
      log.add(
        'watchlist: imported from TMDB: ${w.movies.length} films and ${w.shows.length} shows there, '
        '${plan.add.length} added, ${plan.already} already here, ${plan.noRoom} over the limit',
      );
      if (plan.add.isNotEmpty) {
        if (!data.settings.containsKey(WatchlistKeys.watchlist)) data.settings[WatchlistKeys.watchlist] = true;
        _changed();
        unawaited(_prepareImported(plan.add));
      }
    } on TmdbProblem catch (p) {
      if (_disposed) return;
      signInProblem = p.message;
      log.add('watchlist: TMDB import: ${p.kind.name}');
      if (p.kind == TmdbFailure.signedOut) await _forgetUser();
    } finally {
      importing = false;
      if (!_disposed) notifyListeners();
    }
  }

  static String _count(int n) => '$n ${n == 1 ? 'title' : 'titles'}';

  /// Each imported title's app and pictures, three titles at a time.
  Future<void> _prepareImported(List<TmdbTitle> added) async {
    var next = 0;
    Future<void> worker() async {
      while (next < added.length && !_disposed && _key != null) {
        final t = added[next++];
        if (!contains(t.key)) continue;
        await Future.wait([_suggestApp(t), _fetchPictures(t)]);
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
  }

  /// Sign out of TMDB: forgets the sign-in here and asks TMDB to end it.
  Future<void> signOut() async {
    final user = _user;
    cancelSignIn();
    await _forgetUser();
    imported = null;
    signInProblem = null;
    log.add('watchlist: signed out of TMDB');
    if (!_disposed) notifyListeners();
    if (user != null) unawaited(client.signOut(user, key: _key));
  }

  Future<void> _forgetUser() async {
    try {
      await secrets?.delete(TmdbClient.userSecret);
    } catch (e) {
      log.add('watchlist: the TMDB sign-in couldn\'t be removed from the secret store: ${e.runtimeType}');
    }
    _user = null;
    userInMemoryOnly = false;
    signIn = SignIn.out;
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

  // ---- lists that came from the TV ----

  /// The pictures the TV's own lists name, by their path in the theme, as they are on the TV.
  Map<String, Uint8List> tvPictures = {};

  /// Those kept on this device since the last time, so a list from a TV shows without it (looking around).
  Future<void> _loadTvPictures() async {
    final files = data.tv?.files;
    if (files == null || files.isEmpty) return;
    final got = await TvFileCache.inFolder(folder).read(files);
    if (_disposed) return;
    tvPictures = {...got, ...tvPictures};
    _changed(save: false);
  }

  /// Takes in the lists the TV [tvId] has now ([WatchlistMerge.merge]). Returns the config they make as they are on
  /// the TV, to tell what was changed here since. [formerId] is what the TV was filed under before 1.0.5.
  Map<String, Object> takeFromTv(TvTheme t, String tvId, {String? formerId}) {
    final before = data.titles.length;
    if (data.synced case final s? when s.tv == formerId) data.synced = SyncedLists(tvId, s.config, cutOuts: s.cutOuts);
    data = WatchlistMerge.merge(data, t.watchConfig, tvId: tvId, sums: t.sums, removed: t.removed);
    final named = {...?data.tv?.files.keys};
    tvPictures = {
      for (final e in tvPictures.entries)
        if (named.contains(e.key)) e.key: e.value,
      for (final e in t.files.entries)
        if (named.contains(e.key)) e.key: e.value,
    };
    if (picked != null && !contains(picked!)) picked = null;
    _dropFigures();
    log.add(
      'watchlist: the TV has ${WatchlistData.fromTv(t.watchConfig, removed: t.removed).titles.length} titles and '
      '${data.tv?.deck.length ?? 0} on its mood cards; ${data.titles.length} here now, $before before, '
      '${data.aside.length} put aside, ${t.removed.length} taken off on the TV',
    );
    _changed();
    unawaited(_fetchMissingPictures());
    final theirs = WatchlistData.fromTv(t.watchConfig, sums: t.sums, removed: t.removed);
    return on
        ? WatchlistKeys.config(theirs, const {}, has: t.files.containsKey)
        : WatchlistKeys.config(WatchlistData(settings: _alwaysOn(theirs.settings)), const {});
  }

  /// What the TV [tvId] has from here now, after Put on TV: [config], with [cutOuts] as they were when it was sent.
  void sentTo(String tvId, Map<String, Object?> config, {Map<String, String> cutOuts = const {}}) {
    data.synced = SyncedLists(tvId, {
      for (final e in config.entries)
        if (WatchlistKeys.configKeys.contains(e.key)) e.key: e.value,
    }, cutOuts: cutOuts);
    _changed();
  }

  /// Titles this device's list had that aren't on this TV: puts them on the list, or lets them go.
  void addAside() {
    final add = [
      for (final t in data.aside)
        if (!contains(t.key)) t,
    ].take(WatchlistData.maxTitles - data.titles.length).toList();
    data.titles.addAll(add);
    data.aside.clear();
    log.mark('watchlist: ${add.length} titles put aside are on the list again');
    _changed();
    unawaited(_fetchMissingPictures());
  }

  void dropAside() {
    log.mark('watchlist: ${data.aside.length} titles put aside let go');
    data.aside.clear();
    _dropFigures();
    _changed();
  }

  /// The picture for [key] in the lists here: its poster where it has one, else its figure on the TV.
  Uint8List? pictureOf(String key) {
    final tv = data.tv;
    if (tv != null) {
      // One cut out here again shows as it is now, not as the TV still has it.
      final again = tv.item(key) != null && !TvLists.isPoster(tv.item(key)!) ? figures[key]?.png : null;
      if (again != null && tv.deckTitle(key) == null) return again;
      for (final p in [tv.deckTitle(key)?['poster'], tv.item(key)?['image']]) {
        if (tvPictures[p] case final b? when titles.every((t) => t.key != key || t.tvKey != null)) return b;
      }
    }
    return pictures[key]?.poster;
  }

  /// The name of the app [t] opens in: one this app knows, else what the TV calls it; null without one.
  String? appNameOf(WatchTitle t) {
    final known = StreamingApp.of(t.app)?.name;
    if (known != null) return known;
    final raw = t.tvKey == null ? null : data.tv?.item(t.key);
    return raw != null && raw['app'] is String && (raw['app'] as String).isNotEmpty ? raw['app'] as String : null;
  }

  // ---- the mood cards ----

  /// The cards in order: the TV's own, then the ones this app makes that it has none of. [titles] are the keys on
  /// each, as the TV will show them.
  List<({String name, String color, List<String> titles, bool shown})> get cards {
    final made = {
      for (final m in TvLists.maps(config[WatchlistKeys.deckMoods])) '${m['name']}': TvLists.strings(m['titles']),
    };
    final tv = data.tv;
    if (tv == null) {
      final openable = [
        for (final t in titles)
          if (WatchlistKeys.linkOf(t) != null) t,
      ];
      return [
        for (final m in Moods.all)
          (
            name: m.name,
            color: m.color,
            titles: [
              for (final t in openable)
                if (m.name == Moods.anything || t.moodsShown.contains(m.name)) t.key,
            ].take(Moods.perCard).toList(),
            shown: moodsShown.contains(m.name),
          ),
      ];
    }
    final theirs = {for (final m in tv.moods) m.name};
    return [
      for (final m in tv.moods)
        (name: m.name, color: m.color, titles: m.shown ? made[m.name] ?? m.titles : m.titles, shown: m.shown),
      for (final m in Moods.all)
        if (!theirs.contains(m.name))
          (name: m.name, color: m.color, titles: made[m.name] ?? const [], shown: moodsShown.contains(m.name)),
    ];
  }

  /// What a title on a mood card is called.
  String nameOf(String key) =>
      titles.where((t) => t.key == key).firstOrNull?.tmdb.title ??
      '${data.tv?.deckTitle(key)?['title'] ?? data.tv?.item(key)?['title'] ?? ''}';

  /// Takes [key] off [mood]'s card; one of the TV's own that is on no card then isn't sent any more.
  void takeOffCard(String key, String mood) {
    final tv = data.tv;
    if (tv?.deckTitle(key) == null) {
      if (contains(key)) toggleMood(key, mood);
      return;
    }
    for (final m in tv!.moods) {
      if (m.name == mood) m.titles.remove(key);
    }
    if (!tv.moods.any((m) => m.titles.contains(key))) data.removeFromDeck(key);
    log.mark('moods: one taken off a card');
    _changed();
  }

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
    data.removeTitle(key);
    pictures.remove(key);
    _dropFigures();
    if (cutting?.key == key) cutting = null;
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
    if (cutting != null && cutting!.key != key) cutting = null;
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
    if (i < 0) return;
    final t = data.titles[i], tv = data.tv;
    if (tv != null && (t.tvKey != null || tv.deckTitle(key) != null)) {
      _toggleTvMood(tv, t, mood);
      return;
    }
    if (!Moods.pickable.contains(mood)) return;
    final now = [...data.titles[i].moodsShown];
    now.contains(mood) ? now.remove(mood) : now.add(mood);
    data.titles[i] = data.titles[i].copyWith(moods: now);
    _changed();
  }

  /// The same for a title whose cards are the TV's own: on or off that card, made from its poster when it wasn't on
  /// any yet.
  void _toggleTvMood(TvLists tv, WatchTitle t, String mood) {
    if (tv.deckTitle(t.key) == null) {
      final item = tv.item(t.key), made = item == null ? null : TvLayout.deckFromItem(item, t);
      if (made == null) return;
      tv.deck.add(made);
      tv.moods.where((m) => m.name == Moods.anything).firstOrNull?.titles.add(t.key);
    }
    var card = tv.moods.where((m) => m.name == mood).firstOrNull;
    if (card == null) {
      final color = Moods.all.where((m) => m.name == mood).firstOrNull?.color ?? '#B8C0CC';
      card = TvMood({'name': mood, 'color': color}, const []);
      final last = tv.moods.indexWhere((m) => m.name == Moods.anything);
      last < 0 ? tv.moods.add(card) : tv.moods.insert(last, card);
    }
    card.titles.contains(t.key) ? card.titles.remove(t.key) : card.titles.add(t.key);
    log.mark('moods: a card changed');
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
    if (data.tv?.moods.where((m) => m.name == mood).firstOrNull case final card?) {
      card.shown = show;
      _changed();
      return;
    }
    final now = moodsShown;
    show ? now.add(mood) : now.remove(mood);
    set(WatchlistKeys.moodsShown, [
      for (final m in Moods.all)
        if (now.contains(m.name)) m.name,
    ]);
  }

  // ---- what goes to the TV ----

  ({int rev, bool on, Map<String, Object> config, Map<String, Uint8List> files})? _made;

  static Map<String, Object> _alwaysOn(Map<String, Object> s) => {
    for (final k in const [WatchlistKeys.keepWatching, WatchlistKeys.keepWatchingHeading]) k: ?s[k],
  };

  /// The config keys for the TV: the watchlist and the deck with a key, else only Keep watching.
  Map<String, Object> get config => _current.config;

  /// The posters and scenes [config] names.
  Map<String, Uint8List> get files => _current.files;

  ({int rev, bool on, Map<String, Object> config, Map<String, Uint8List> files}) get _current {
    final m = _made;
    if (m != null && m.rev == rev && m.on == on) return m;
    // Pictures made here go for the titles added here; one that came from the TV keeps the TV's.
    final mine = {
      for (final t in data.titles)
        if (t.tvKey == null) t.key: ?pictures[t.key],
    };
    final c = on
        ? WatchlistKeys.config(data, mine, has: tvPictures.containsKey)
        : WatchlistKeys.config(WatchlistData(settings: _alwaysOn(data.settings)), const {});
    return _made = (
      rev: rev,
      on: on,
      config: c,
      files: {
        ...WatchlistKeys.files(c, mine, onTv: tvPictures, cutOuts: _cutFiles()),
        // A cut-out's scene is ready before its figure is made for the TV: the mini TV shows it at once.
        for (final r in TvLists.maps(c[WatchlistKeys.items]))
          if (r['scene'] == CutOut.sceneFile(TvLists.keyOf(r)))
            CutOut.sceneFile(TvLists.keyOf(r)): ?figures[TvLists.keyOf(r)]?.scene,
      },
    );
  }

  /// Waits for pictures still being fetched, so Put on TV sends every title that can have them, and makes the
  /// cut-outs' files for where they stand now.
  Future<void> settled() async {
    while (_inFlight.isNotEmpty) {
      await Future.wait(List.of(_inFlight));
    }
    await _renderCutOuts();
  }

  // ---- characters cut out here ----

  /// Whether this device can cut one out: a Mac with macOS 14 or newer. Null until it has answered.
  bool? canCutOut;

  Future<void> _askCutOuts() async {
    final can = await cutter.available();
    canCutOut = can;
    if (!_disposed) notifyListeners();
  }

  /// The figures cut out here, by title, and their scenes.
  final Map<String, ({Uint8List png, Uint8List? scene})> figures = {};

  /// Those made for the TV: at the size and cut of the place they were made for.
  final Map<String, ({String id, int pixels, int rows, CutOutFiles files})> _rendered = {};

  /// The search open on the page.
  CutOutSearch? cutting;
  int _cutRun = 0;

  WatchTitle? _title(String key) => data.titles.where((t) => t.key == key).firstOrNull;

  /// Whether [t]'s character can be looked for: TMDB has to know it.
  bool canFindCutOut(WatchTitle t) => (canCutOut ?? false) && t.tmdb.id > 0;

  /// Whether [t] stands as a cut-out: one made here, or the TV's own.
  bool isCutOut(WatchTitle t) {
    if (t.cutOut != null) return true;
    final raw = t.tvKey == null ? null : data.tv?.item(t.key);
    return raw != null && !TvLists.isPoster(raw);
  }

  /// Looks for [key]'s character in its pictures on TMDB. Nothing changes until one is chosen ([chooseCutOut]).
  Future<void> findCutOuts(String key) async {
    final t = _title(key), k = _key;
    if (t == null || k == null || !canFindCutOut(t)) return;
    if (cutting case final c? when c.key == key && c.found == null && c.problem == null) return;
    // Another title opened, or this search closed: what it finds is dropped.
    final run = ++_cutRun;
    bool over() => _disposed || run != _cutRun || cutting == null;
    void show({int done = 0, int total = 0, List<FoundCutOut>? found, Uint8List? scene, String? problem}) {
      cutting = (key: key, done: done, total: total, found: found, scene: scene, problem: problem);
      notifyListeners();
    }

    show();
    try {
      final from = await client.cutOutPictures(k, t.tmdb);
      if (over()) return;
      final got = List<Uint8List?>.filled(from.pictures.length, null);
      var next = 0;
      Future<void> worker() async {
        while (next < from.pictures.length && !over()) {
          final i = next++;
          try {
            got[i] = await client.picture(from.pictures[i].path, from.pictures[i].size);
          } on TmdbProblem catch (_) {} // the others will do
        }
      }

      Future<Uint8List?> one(String? path, String size) async {
        try {
          return path == null ? null : await client.picture(path, size);
        } on TmdbProblem {
          return null;
        }
      }

      final lead = one(from.lead, 'h632'), backdrop = one(from.scene ?? t.tmdb.backdropPath, 'w1280');
      await Future.wait([for (var i = 0; i < 6; i++) worker(), lead, backdrop]);
      if (over()) return;
      final pictures = [...got.nonNulls];
      if (pictures.isEmpty && from.pictures.isNotEmpty) throw TmdbProblem.unreachable;
      show(total: pictures.length);
      final found = pictures.isEmpty
          ? const <FoundCutOut>[]
          : await cutter.find(
              pictures,
              lead: await lead,
              progress: (done) {
                if (!over()) show(done: done, total: pictures.length);
              },
            );
      final behind = await backdrop;
      Uint8List? scene;
      if (found.isNotEmpty && behind != null) {
        try {
          scene = await cutter.scene(behind);
        } on CutOutFailed catch (e) {
          log.add('watchlist: no scene for a cut-out: ${e.code}');
        }
      }
      log.add('watchlist: cut-outs: ${found.length} found in ${pictures.length} pictures');
      if (over()) return;
      show(done: pictures.length, total: pictures.length, found: found, scene: scene);
    } on TmdbProblem catch (p) {
      log.add('watchlist: cut-outs: ${p.kind.name}');
      if (!over()) show(problem: p.message);
    } on CutOutFailed catch (e) {
      log.add('watchlist: cut-outs: this Mac couldn\'t make them: ${e.code}');
      if (!over()) show(problem: 'This Mac couldn\'t look at the pictures. Nothing changed; try again.');
    }
  }

  void closeCutOuts() {
    cutting = null;
    notifyListeners();
  }

  /// Which of the search's cut-outs [key] stands as now.
  bool isChosen(String key, FoundCutOut f) => identical(figures[key]?.png, f.png);

  /// [key] stands as the search's [index]th cut-out from now on, where TV Studio's rules put it.
  void chooseCutOut(String key, int index) {
    final c = cutting, found = c?.found;
    final i = data.titles.indexWhere((t) => t.key == key);
    if (c == null || c.key != key || found == null || index < 0 || index >= found.length || i < 0) return;
    final f = found[index];
    if (isChosen(key, f)) return;
    try {
      _pictureDir.createSync(recursive: true);
      _figureFile(key).writeAsBytesSync(f.png, flush: true);
      final s = _figureSceneFile(key);
      if (c.scene case final b?) {
        s.writeAsBytesSync(b, flush: true);
      } else if (s.existsSync()) {
        s.deleteSync();
      }
    } catch (e) {
      log.add('watchlist: a cut-out couldn\'t be kept: ${e.runtimeType}');
      cutting = (
        key: key,
        done: c.done,
        total: c.total,
        found: found,
        scene: c.scene,
        problem: 'The cut-out couldn\'t be saved on this Mac.',
      );
      notifyListeners();
      return;
    }
    figures[key] = (png: f.png, scene: c.scene);
    data.titles[i] = data.titles[i].withCutOut(
      CutOut(
        id: md5.convert(f.png).toString(),
        faceTop: f.faceTop,
        faceHeight: f.faceHeight,
        faceX: f.faceX,
        color: f.color,
        hasScene: c.scene != null,
      ),
    );
    log.mark('watchlist: a character cut out');
    _changed();
  }

  /// Moves [key]'s cut-out or changes its size; saved once it settles, as a drag does this many times a second.
  void adjustCutOut(String key, {double? dx, double? dy, int? size}) {
    final i = data.titles.indexWhere((t) => t.key == key), cut = i < 0 ? null : data.titles[i].cutOut;
    if (cut == null) return;
    double share(double v) => (v.clamp(-0.6, 0.6) * 1000).round() / 1000;
    data.titles[i] = data.titles[i].withCutOut(
      cut.adjust(dx: dx == null ? null : share(dx), dy: dy == null ? null : share(dy), size: size),
    );
    log.mark('watchlist: a cut-out moved');
    _adjusting?.cancel();
    _adjusting = Timer(const Duration(milliseconds: 400), _save);
    _changed(save: false);
  }

  Timer? _adjusting;

  /// Back to the poster, or to the picture the TV has.
  void dropCutOut(String key) {
    final i = data.titles.indexWhere((t) => t.key == key);
    if (i < 0 || data.titles[i].cutOut == null) return;
    data.titles[i] = data.titles[i].withCutOut(null);
    _dropFigures();
    log.mark('watchlist: a cut-out taken back');
    _changed();
  }

  /// The cut-outs' marks as they are now, and as the TV has them, so a new picture in the same place still counts as a
  /// change.
  Map<String, String> get cutOutMarks => {for (final t in data.titles) t.key: ?t.cutOut?.mark};
  Map<String, String> get cutOutMarksOnTv => {
    for (final t in data.titles)
      if (t.cutOut != null) t.key: ?data.synced?.cutOuts[t.key],
  };

  File _figureFile(String key) => File('${_pictureDir.path}/$key-cut.png');
  File _figureSceneFile(String key) => File('${_pictureDir.path}/$key-cut-bg.jpg');

  /// The figures kept from the last time; a title whose figure is gone is its poster again.
  void _loadFigures() {
    for (final list in [data.titles, data.aside]) {
      for (final (i, t) in list.indexed) {
        final cut = t.cutOut;
        if (cut == null) continue;
        try {
          final png = _figureFile(t.key).readAsBytesSync();
          if (md5.convert(png).toString() == cut.id) {
            figures[t.key] = (png: png, scene: cut.hasScene ? _figureSceneFile(t.key).readAsBytesSync() : null);
            continue;
          }
        } catch (_) {}
        list[i] = t.withCutOut(null);
        log.add('watchlist: a cut-out\'s picture is gone from this Mac');
      }
    }
  }

  /// Lets go of the figures no title stands as any more.
  void _dropFigures() {
    final used = {
      for (final t in [...data.titles, ...data.aside])
        if (t.cutOut != null) t.key,
    };
    for (final k in [
      for (final k in figures.keys)
        if (!used.contains(k)) k,
    ]) {
      figures.remove(k);
      _rendered.remove(k);
      for (final f in [_figureFile(k), _figureSceneFile(k)]) {
        try {
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Each cut-out as it stands in [config]: the size to make it, and how much of it is above the screen's edge.
  Map<String, ({String id, int pixels, int rows})> get _wanted {
    final cuts = {for (final t in data.titles) t.key: ?t.cutOut};
    return {
      if (cuts.isNotEmpty)
        for (final r in TvLists.maps(config[WatchlistKeys.items]))
          if (cuts[TvLists.keyOf(r)] case final c?)
            TvLists.keyOf(r): () {
              final a = c.at(row: (r['row'] as num).toInt(), x: 0.5);
              return (id: c.id, pixels: a.pixels, rows: a.rows);
            }(),
    };
  }

  /// The figures for the mini TV: drawn from the picture itself, as much of it as the TV gets.
  Map<String, ({Uint8List png, double share})> get liveFigures => {
    for (final e in _wanted.entries)
      if (figures[e.key] case final f?) e.key: (png: f.png, share: e.value.rows / e.value.pixels),
  };

  static bool _fits(({String id, int pixels, int rows, CutOutFiles files})? r, ({String id, int pixels, int rows}) w) =>
      r != null && r.id == w.id && r.pixels == w.pixels && r.rows == w.rows;

  /// Whether a cut-out's files for the TV aren't made for where it stands now ([settled] makes them).
  bool get cutOutsMissing => _wanted.entries.any((e) => !_fits(_rendered[e.key], e.value));

  Map<String, CutOutFiles> _cutFiles() => {for (final e in _rendered.entries) e.key: e.value.files};

  Future<void> _renderCutOuts() async {
    for (final e in _wanted.entries) {
      final fig = figures[e.key], w = e.value;
      if (fig == null || _fits(_rendered[e.key], w)) continue;
      try {
        final r = await cutter.render(fig.png, height: w.pixels, rows: w.rows);
        if (_disposed) return;
        _rendered[e.key] = (
          id: w.id,
          pixels: w.pixels,
          rows: w.rows,
          files: (image: r.image, glow: r.glow, scene: fig.scene),
        );
        log.add('watchlist: a cut-out made for the TV, ${r.image.length ~/ 1024} KB');
      } on CutOutFailed catch (err) {
        log.add('watchlist: a cut-out couldn\'t be made for the TV: ${err.code}');
      }
    }
    _made = null; // its files, not its config
  }

  // ---- pictures ----

  final Set<Future<void>> _inFlight = {};

  File _posterFile(String key) => File('${_pictureDir.path}/$key-poster.jpg');
  File _sceneFile(String key) => File('${_pictureDir.path}/$key-scene.jpg');

  void _loadPictures() {
    _loadFigures();
    for (final t in [...data.titles, ...data.aside]) {
      if (t.tvKey != null) continue;
      final p = _posterFile(t.key), s = _sceneFile(t.key);
      try {
        if (p.existsSync()) {
          pictures[t.key] = (poster: p.readAsBytesSync(), scene: s.existsSync() ? s.readAsBytesSync() : null);
        }
      } catch (_) {}
    }
  }

  Future<void> _fetchMissingPictures() async {
    if (_key == null) return;
    for (final t in List.of(data.titles)) {
      if (t.tvKey == null && !pictures.containsKey(t.key) && !fetching.contains(t.key)) await _fetchPictures(t.tmdb);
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
