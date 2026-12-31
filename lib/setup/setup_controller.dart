// The setup wizard's state: Find TV, Allow on TV, Model check, Review changes, Installing, Done.
//
// Screens only read this and call its methods; everything that talks to the TV is in lib/core.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_adb/adb_crypto.dart';
import 'package:flutter_adb/adb_pairing.dart';

import '../core/adb/key_store.dart';
import '../core/apk_icon.dart';
import '../core/app_art.dart';
import '../core/app_labels.dart';
import '../core/adb/tv_link.dart';
import '../core/device_profile.dart';
import '../core/discovery.dart';
import '../core/host_services.dart';
import '../core/installer.dart';
import '../core/launcher_info.dart';
import '../core/night_light.dart';
import '../core/playback_guard.dart';
import '../core/saved_tvs.dart';
import '../core/secrets/secret_store.dart';
import '../core/setup_journal.dart';
import '../core/tv_shell.dart';
import '../core/setup_log.dart';
import '../core/theme_choice.dart';
import '../core/theme_pack.dart';
import '../core/tv_theme.dart';
import '../core/update_check.dart';
import '../editor/icon_draw.dart';
import '../editor/mini_apps.dart';

enum SetupStep { findTv, allow, modelCheck, review, installing, done }

extension SetupStepName on SetupStep {
  String get label => switch (this) {
    SetupStep.findTv => 'Find TV',
    SetupStep.allow => 'Allow on TV',
    SetupStep.modelCheck => 'Model check',
    SetupStep.review => 'Review changes',
    SetupStep.installing => 'Installing',
    SetupStep.done => 'Done',
  };
}

enum TaskStatus { waiting, running, done, failed }

/// Where connecting to a saved TV stands (SetupController.connectSaved).
enum SavedLink {
  idle,

  /// Trying the address it had last, or the TV has just answered there.
  connecting,

  /// It isn't there: looking on the network for the TV with its identity.
  looking,

  /// The TV shows "Allow USB debugging?" now.
  askingAllow,
  ready,

  /// Allow wasn't pressed.
  needsAllow,

  /// The TV that pressed Allow is another one, and was let go of.
  otherTv,
  notFound,

  /// The phone doesn't let the app look on the network.
  noPermission;

  bool get stopped => const {needsAllow, otherTv, notFound, noPermission}.contains(this);
}

/// What is different on a saved TV since it was last checked: Model check and Review changes come back for these only.
enum TvChange { firmware, launcher, home }

/// Runs from the app's start (main), so the log can say how long opening took; not running in tests.
final appClock = Stopwatch();

/// What the app needs from its surroundings: where to keep files, and the launcher it installs.
/// This app's version, as in pubspec.yaml (a test checks they match); the exported log starts with it.
const tvSetupVersion = '1.2.1';

class SetupEnvironment {
  const SetupEnvironment({
    required this.supportFolder,
    required this.secrets,
    required this.launcher,
    required this.launcherApk,
    required this.themes,
    this.wallpaperLuminance = const {},
    this.appVersion = tvSetupVersion,
    this.fixedTime,
    this.network,
    this.work = const NoWorkGuard(),
    this.openLink = TvLink.new,
    this.scan,
    this.updates = UpdateCheck.httpGet,
  });

  /// Looks for TVs on the network; null is the real one (Discovery.scan). Tests give their own.
  final Stream<FoundTv> Function()? scan;

  /// How "Check for updates" asks GitHub.
  final UpdateGet updates;

  /// Makes the connection to a TV; tests give one that can drop part way.
  final TvLink Function(String host, int port, AdbCrypto crypto) openLink;
  final Directory supportFolder;

  /// Android's local network permission and multicast lock; null on the desktop.
  final NetworkAccess? network;

  /// Keeps setup, Put on TV and Undo everything running to the end (Android); nothing on the desktop.
  final WorkGuard work;

  /// The OS's secret store for the ADB key; null where there is none.
  final SecretStore? secrets;
  final LauncherInfo launcher;

  /// Null when the launcher APK isn't bundled with this build.
  final Uint8List? launcherApk;
  final List<ThemePack> themes;

  /// Theme id to its wallpaper's average brightness (0 to 1), measured at start-up. The dim and the glass tint
  /// follow from it (WallpaperTone).
  final Map<String, double> wallpaperLuminance;

  /// The theme a first launch shows.
  static const defaultThemeId = 'dusk-peaks';
  ThemePack get defaultTheme => themes.firstWhere((t) => t.manifest.id == defaultThemeId, orElse: () => themes.first);
  final String appVersion;

  /// A fixed time for the mini TV's clock (screenshots); null follows the clock.
  final DateTime? fixedTime;
}

class SetupController extends ChangeNotifier {
  SetupController(this.env) : selectedTheme = env.defaultTheme {
    unfinished = _journal.read();
    if (unfinished != null) {
      log.add(
        'unfinished setup from ${unfinished!.startedAt.toUtc().toIso8601String()}, stopped at ${unfinished!.stoppedAt?.id}',
      );
    }
  }

  final SetupEnvironment env;

  /// Also written to logs/tv-setup.log in the app's support folder, so it outlives the app.
  late final log = SetupLog(file: File('${env.supportFolder.path}/logs/tv-setup.log'));
  late final _discovery = Discovery(network: env.network);
  late final _journal = SetupJournal(env.supportFolder);

  /// A setup on this device that was cut off before it finished, offered on Find TV; null when there's none.
  UnfinishedSetup? unfinished;

  SetupStep step = SetupStep.findTv;

  // Find TV
  final List<FoundTv> found = [];
  bool scanning = false;
  String? findError;
  FoundTv? pairingTarget;
  bool pairing = false;
  String? pairingError;

  // Allow on TV
  FoundTv? target;
  TvLink? _link;
  LinkState linkState = LinkState.idle;
  String? fingerprint;

  // Model check
  DeviceProfile? profile;
  Playback? playback;
  bool checking = false;
  String? checkError;

  // Review and Installing
  ThemePack selectedTheme;
  List<PlannedChange> plan = const [];
  Map<String, String>? _remoteSums;

  /// Pictures the TV's launcher already has that a theme apply would replace; null until looked at.
  ExistingPictures? existingPictures;

  /// The TV's own theme as found on Review changes (its config and what files it has, not the files yet); null when
  /// there is none, or it can't be read.
  TvTheme? foundTheme;

  /// Keep and edit (the default when the TV has a theme) or start fresh; null when there is nothing to choose.
  ThemeChoice? themeChoice;
  final Map<String, TaskStatus> progress = {};
  String? failure;
  bool undoing = false;

  Installer? _installer;
  StreamSubscription<FoundTv>? _scan;
  bool _disposed = false;

  Future<AdbCrypto>? _crypto;

  /// The ADB key, loaded once. The log says where it lives, never the key itself.
  Future<AdbCrypto> get crypto => _crypto ??= () async {
    final k = await KeyStore(secrets: env.secrets, legacyFolder: env.supportFolder).load();
    log.add(
      'key: ${k.home.name}${k.migrated ? ', moved from the old plain file' : ''}'
      '${k.problem != null ? ', ${k.problem}' : ''}',
    );
    return k.crypto;
  }();

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void goTo(SetupStep s) {
    step = s;
    log.add('step: ${s.label}');
    _changed();
  }

  // ---- Saved TVs ----

  /// The TVs that finished setup on this device.
  late final saved = SavedTvs(env.supportFolder);

  /// The saved record of the TV in hand; null for one that isn't saved.
  SavedTv? current;

  /// The TV's identity ([TvIdentity]); null when it couldn't be told. Never logged.
  String? _identity;
  String? _givenName;

  /// The editor was opened on a saved TV, without setup.
  bool fromSaved = false;

  /// "Your TVs" is showing in place of a setup step.
  bool picking = false;

  SavedLink savedLink = SavedLink.idle;

  /// Counts how often a saved TV became ready, so what waits for it runs once each time.
  int savedReady = 0;

  /// Whether not finding the TV is worth a dialog: when it was just opened or Try again was pressed. A TV that goes
  /// off later only shows in the status line.
  bool tellWhenStopped = false;

  /// What changed on the TV since it was last checked. Nothing is put on it until Model check and Review changes ran.
  List<TvChange> tvChanges = const [];

  /// The changes Model check is running for now.
  List<TvChange> checkingChanges = const [];

  /// Whether Undo everything can be offered: a saved TV has to be connected first.
  bool get canUndo => !demo && (!fromSaved || connected);

  /// What the TV is called here.
  String get tvName => current?.name ?? profile?.info.displayName ?? 'Your TV';

  /// The app has just opened: straight to the editor on the saved TV, or to the choice when there are several. Without
  /// a saved TV, or with a setup that was cut off, it's Find TV.
  void openAtLaunch() {
    if (unfinished != null || saved.isEmpty) return;
    saved.all.length == 1 ? openSaved(saved.all.single) : showPicker();
  }

  /// "Your TVs"; Find TV when there are none.
  void showPicker() {
    _leaveTv();
    editing = false;
    demo = false;
    step = SetupStep.findTv;
    picking = !saved.isEmpty;
    log.add(picking ? 'saved TVs: ${saved.all.length} to choose from' : 'step: ${step.label}');
    _changed();
  }

  void leavePicker() {
    picking = false;
    goTo(SetupStep.findTv);
  }

  /// Lets go of the TV in hand and everything known about it.
  void _leaveTv() {
    _startOver();
    unawaited(_link?.close());
    unawaited(_trying?.close());
    _link = _trying = null;
    linkState = LinkState.idle;
    current = null;
    _identity = _givenName = null;
    fromSaved = false;
    savedLink = SavedLink.idle;
    tvChanges = const [];
    target = null;
    profile = null;
    playback = null;
    _installer = null;
    _tvTimeKnown = false;
    reconnectError = checkError = failure = null;
    warmLeft = null;
    themeChoice = null;
    existingPictures = null;
    foundTheme = null;
    tvTheme = null;
    selectedTheme = env.defaultTheme;
    _clearArt(null);
  }

  void _clearArt(AppArt? next) {
    _art = next;
    _artGot.clear();
    appArt = const {};
    _versions = const {};
    _iconGot.clear();
    dockIcons = const {};
    appLabels = const {};
    homeApps = null;
  }

  /// Opens the editor on [t] as this device last saw it, and connects in the background.
  void openSaved(SavedTv t) {
    _leaveTv();
    unawaited(_scan?.cancel());
    scanning = false;
    picking = false;
    demo = false;
    current = t.copyWith(lastUsed: DateTime.now());
    _save();
    _identity = t.id;
    fromSaved = true;
    editing = true;
    target = _savedAt(t);
    profile = DeviceProfile(t.info, env.launcher);
    if (t.themeUnread) _keepUnread();
    _clearArt(AppArt(AppArt.folderFor(env.supportFolder, Installer.tvIdOf(t.info))));
    appLabels = t.labels;
    homeApps = t.homeApps;
    log.add('saved TV: opening the editor, ${t.theme == null ? 'no theme kept yet' : 'with the theme it last had'}');
    _changed();
    unawaited(_showKeptArt(t));
    unawaited(connectSaved(tell: true));
  }

  static FoundTv _savedAt(SavedTv t) =>
      FoundTv(host: t.host, port: t.port, name: t.name, by: t.wireless ? FoundBy.wirelessDebugging : FoundBy.typed);

  Future<void> _showKeptArt(SavedTv t) async {
    final art = _art;
    if (_iconGot.isEmpty) await _keptIcons(t.art);
    final kept = await art?.cached(t.art) ?? const <String, Uint8List>{};
    if (kept.isEmpty || !identical(_art, art) || _artGot.isNotEmpty) return;
    for (final k in kept.keys) {
      _artGot[k] = t.art[k]!;
    }
    appArt = kept;
    _changed();
  }

  /// A connection being tried that isn't known to be the saved TV yet. Never used for anything but asking who it is.
  TvLink? _trying;

  /// Connects to the saved TV in hand, in the background. The address it had last is only where to look first: whatever
  /// answers there is asked who it is, and used only when it's this TV. When it isn't there, every TV with debugging
  /// on that the network shows is asked the same, without anything showing on a TV that doesn't know this device. Only
  /// when it's nowhere, and the last address does have a TV that doesn't know this device, is Allow asked for there.
  Future<void> connectSaved({bool tell = false}) async {
    final tv = current;
    if (tv == null || demo || connected || _reconnecting) return;
    if (tell) tellWhenStopped = true;
    if (_inBackground || _connecting || preparingReview || _installing) {
      _reconnectWanted = true;
      log.add('saved TV: connecting waits');
      return;
    }
    final epoch = _epoch;
    _reconnecting = true;
    _setSaved(SavedLink.connecting);
    try {
      if (env.network != null && !await env.network!.ensureAllowed()) {
        if (epoch == _epoch) _setSaved(SavedLink.noPermission);
        return;
      }
      final found = await _findSaved(tv, epoch);
      if (epoch != _epoch) {
        await found?.link.close();
        return;
      }
      if (found == null) {
        if (_inBackground) {
          // A paused app's network is cut off: that says nothing about the TV. Again once in front.
          _reconnectWanted = true;
          _setSaved(SavedLink.idle);
        }
        return;
      }
      await _useSaved(found.link, found.at, found.name);
    } catch (e) {
      log.add('saved TV: connecting stopped (${e.runtimeType})');
      if (epoch == _epoch) {
        await _link?.close();
        _setSaved(SavedLink.notFound);
      }
    } finally {
      // Left meanwhile: another TV's connecting may be running by now, and this flag is then its own.
      if (epoch == _epoch) {
        _reconnecting = false;
        if (savedLink == SavedLink.ready) tellWhenStopped = false;
        _changed();
      }
    }
  }

  void _setSaved(SavedLink s) {
    if (savedLink == s) return;
    savedLink = s;
    log.add('saved TV: ${s.name}');
    _changed();
  }

  /// Who the TV on [link] is; nulls when it doesn't say.
  Future<({String? id, String? name})> _whoIs(TvLink link) async {
    try {
      final out = await link.run(TvIdentity.command, timeout: const Duration(seconds: 10));
      return (id: TvIdentity.of(out, saved.key), name: TvIdentity.nameIn(out));
    } catch (_) {
      return (id: null, name: null);
    }
  }

  /// Opens a link to [at] and asks who is there. The link comes back only when it's the TV [id]; any other is closed.
  Future<({TvLink? link, String? name, bool needsAllow, bool other})> _tryFor(
    String id,
    FoundTv at, {
    bool ask = false,
  }) async {
    final link = env.openLink(at.host, at.port, await crypto)..mayAsk = ask;
    const none = (link: null, name: null, needsAllow: false, other: false);
    StreamSubscription<LinkState>? states;
    if (ask) {
      _trying = link;
      states = link.states.listen((s) {
        if (s == LinkState.awaitingAllow && identical(link, _trying)) _setSaved(SavedLink.askingAllow);
      });
    }
    try {
      if (!await link.open(within: reconnectTimeout)) {
        return (link: null, name: null, needsAllow: link.needsAllow, other: false);
      }
      final who = await _whoIs(link);
      if (who.id == id) return (link: link, name: who.name, needsAllow: false, other: false);
      await link.close();
      return who.id == null ? none : (link: null, name: null, needsAllow: false, other: true);
    } finally {
      await states?.cancel();
      if (identical(_trying, link)) _trying = null;
    }
  }

  Future<({TvLink link, FoundTv at, String? name})?> _findSaved(SavedTv tv, int epoch) async {
    final last = _savedAt(tv);
    final first = await _tryFor(tv.id, last);
    if (first.link case final l?) return (link: l, at: last, name: first.name);
    if (epoch != _epoch) return null;
    log.add(
      'saved TV: ${first.needsAllow
          ? 'the TV at its last address doesn\'t know this device'
          : first.other
          ? 'another TV is at its last address'
          : 'no answer at its last address'}, looking on the network',
    );
    _setSaved(SavedLink.looking);

    final match = Completer<({TvLink link, FoundTv at, String? name})?>();
    final tried = {if (first.needsAllow || first.other) last.address};
    final tries = <Future<void>>[];
    var needsAllow = first.needsAllow;
    Future<void> tryOne(FoundTv t) async {
      try {
        final r = await _tryFor(tv.id, t);
        if (t.address == last.address) needsAllow = r.needsAllow;
        final l = r.link;
        if (l == null) return;
        match.isCompleted || epoch != _epoch ? await l.close() : match.complete((link: l, at: t, name: r.name));
      } catch (_) {} // the next one may be it
    }

    final scan = _scanNow().listen(
      (t) {
        if (t.debuggingOn && !match.isCompleted && tried.add(t.address)) tries.add(tryOne(t));
      },
      onError: (Object _) {},
      onDone: () async {
        await Future.wait(tries);
        if (!match.isCompleted) match.complete(null);
      },
    );
    final found = await match.future;
    unawaited(scan.cancel());
    if (epoch != _epoch) {
      await found?.link.close();
      return null;
    }
    if (found != null) {
      log.add('saved TV: found at another address');
      return found;
    }
    if (!needsAllow) {
      _setSaved(SavedLink.notFound);
      return null;
    }
    final asked = await _tryFor(tv.id, last, ask: true);
    if (epoch != _epoch) {
      await asked.link?.close();
      return null;
    }
    if (asked.link case final l?) return (link: l, at: last, name: asked.name);
    _setSaved(asked.other ? SavedLink.otherTv : SavedLink.needsAllow);
    return null;
  }

  /// [link] is the saved TV: from here on it's the connection, and what the TV is now is compared with what was saved.
  Future<void> _useSaved(TvLink link, FoundTv at, String? name) async {
    final before = current!;
    _link = link;
    _checkingWho = true; // not used until it's known whether the TV changed
    linkState = LinkState.connected;
    target = at;
    _watch(link);
    final DeviceInfo info;
    try {
      info = DeviceInfo.parse(await link.run(DeviceInfo.command(env.launcher.package)));
    } finally {
      if (identical(link, _link)) _checkingWho = false;
    }
    if (!identical(link, _link)) return;
    if (info.fingerprint.isEmpty) throw const LinkDropped('the TV didn\'t say what it is');
    profile = DeviceProfile(info, env.launcher);
    _tvTimeKnown = false;
    final was = before.info;
    tvChanges = [
      if (info.fingerprint != was.fingerprint) TvChange.firmware,
      if (info.installedLauncherVersion != was.installedLauncherVersion) TvChange.launcher,
      if (was.homePackage == env.launcher.package && info.homePackage != was.homePackage) TvChange.home,
    ];
    if (_installer != null) _installer = _makeInstaller();
    // What was last checked stays in the record until Model check and Review ran again.
    current = (current ?? before).copyWith(
      name: _named(name, info),
      host: at.host,
      port: at.port,
      wireless: at.needsPairing,
      info: tvChanges.isEmpty ? info : null,
    );
    _save();
    log.add(
      'saved TV: it\'s this one, launcher ${info.installedLauncherVersion}, '
      '${tvChanges.isEmpty ? 'nothing changed' : 'changed: ${tvChanges.map((c) => c.name).join(', ')}'}',
    );
    savedReady++;
    _setSaved(SavedLink.ready);
    unawaited(refreshAppArt());
    unawaited(_lookForWarmColours(link));
  }

  /// Remembers the TV setup has just finished on, as it is now.
  Future<void> _remember() async {
    final id = _identity, t = target, link = _link;
    if (link == null || t == null) return;
    if (id == null) {
      log.add('saved TV: this TV doesn\'t say which one it is, so it isn\'t remembered');
      return;
    }
    try {
      final info = DeviceInfo.parse(await link.run(DeviceInfo.command(env.launcher.package)));
      if (info.fingerprint.isEmpty) throw const LinkDropped();
      profile = DeviceProfile(info, env.launcher);
      tvChanges = const [];
      savedLink = SavedLink.ready;
      current = SavedTv(
        id: id,
        name: _named(_givenName, info),
        host: t.host,
        port: t.port,
        wireless: t.needsPairing,
        lastUsed: DateTime.now(),
        info: info,
        themeUnread: keepingUnread,
      );
      saved.put(current!);
      log.add('saved TV: remembered');
    } catch (e) {
      // Setup itself is done; only the next launch goes through it again.
      log.add('saved TV: not remembered (${e.runtimeType})');
    }
  }

  /// The name the person gave the TV; its maker and model when it only has its model's.
  static String _named(String? given, DeviceInfo info) =>
      given == null || given == info.model || given == info.device ? info.displayName : given;

  void _keepUnread() {
    existingPictures = const ExistingPictures.unreadable();
    themeChoice = ThemeChoice.keep;
  }

  /// The editor read [t] from the TV, or put it there: what the next launch opens on.
  void rememberTheme(TvTheme t) => _update((c) => c.copyWith(theme: t, themeUnread: false));

  /// Keeps the picture drawn from the theme's scene, so the next launch needn't draw it.
  void rememberPicture(String key, Uint8List bytes) {
    if (current == null || current!.picture?.key == key) return;
    final sum = md5.convert(bytes).toString();
    fileCache.write(sum, bytes);
    _update((c) => c.copyWith(picture: (key: key, sum: sum)));
  }

  /// The TV doesn't let its theme be read: Put on TV asks before it replaces it.
  void themeNotReadable() {
    if (!fromSaved || !(current?.themeUnread ?? false)) return;
    _keepUnread();
  }

  /// A theme was put on a TV whose own can't be read: it's this app's now.
  void themeReplaced() => _update((c) => c.themeUnread ? c.copyWith(themeUnread: false) : c);

  void _update(SavedTv Function(SavedTv) change) {
    final c = current;
    if (c == null) return;
    final next = change(c);
    if (identical(next, c)) return;
    current = next;
    _save();
  }

  void _save() {
    try {
      saved.put(current!);
    } on FileSystemException catch (e) {
      log.add('saved TV: couldn\'t be written (${e.osError?.errorCode})');
    }
  }

  /// Forgets [t]: its record, its theme's pictures and its apps' pictures here. The TV isn't touched, and the copy for
  /// Undo everything stays.
  void forget(SavedTv t) {
    saved.forget(t.id);
    fileCache.keepOnly(saved.themeFiles);
    final model = Installer.tvIdOf(t.info);
    if (!saved.all.any((o) => Installer.tvIdOf(o.info) == model)) {
      try {
        AppArt.folderFor(env.supportFolder, model).deleteSync(recursive: true);
      } on FileSystemException {
        // never had any
      }
    }
    log.add('saved TV: forgotten, ${saved.all.length} left');
    if (picking && saved.isEmpty) return leavePicker();
    _changed();
  }

  /// The saved TV changed, and the person goes through the checks: Model check, then Review changes.
  Future<void> checkChangedTv() async {
    if (!connected || tvChanges.isEmpty) return;
    editing = false;
    fromSaved = false;
    selectedTheme = env.defaultTheme;
    tvTheme = null;
    log.add('saved TV: checking it again');
    checkingChanges = tvChanges;
    goTo(SetupStep.modelCheck);
    await checkModel();
  }

  // ---- Update the TV's launcher ----

  /// The bundled launcher is newer than the one on this saved TV, and can be put on now.
  bool get canUpdateLauncher =>
      current != null &&
      connected &&
      tvChanges.isEmpty &&
      env.launcherApk != null &&
      (profile?.canInstall ?? false) &&
      Installer.canUpdate(profile!.info, env.launcher);

  bool updatingLauncher = false;

  /// Updates the launcher on the TV and nothing else (Installer.updateLauncher). Null when it's done, or what went
  /// wrong in words.
  Future<String?> updateLauncher() async {
    await reconnectIfLost();
    if (!canUpdateLauncher) return 'The TV isn\'t connected. Try again once it is.';
    final link = _link!, i = _makeInstaller();
    updatingLauncher = true;
    _changed();
    try {
      await _guarded('launcher', i.updateLauncher);
      return null;
    } catch (e) {
      log.add('launcher update failed: $e');
      return e is StepFailed
          ? e.message
          : 'The update stopped before the end. Try it again; Export log has what the TV answered.';
    } finally {
      // Whatever happened, the version there now is this app's own doing, not a change to check.
      try {
        final info = DeviceInfo.parse(await link.run(DeviceInfo.command(env.launcher.package)));
        if (identical(link, _link) && info.fingerprint == profile?.info.fingerprint) {
          profile = DeviceProfile(info, env.launcher);
          _update((c) => c.copyWith(info: info));
        }
      } catch (_) {}
      updatingLauncher = false;
      _changed();
      unawaited(refreshAppArt());
    }
  }

  // ---- Find TV ----

  Stream<FoundTv> _scanNow() => env.scan?.call() ?? _discovery.scan();

  void startScan() {
    if (scanning) return;
    scanning = true;
    findError = null;
    found.clear();
    log.add('scan: started');
    _changed();
    _scan = _scanNow().listen(
      onError: (Object e) {
        if (e is LocalNetworkRefused) {
          findError = 'TV Setup needs the Nearby devices permission to look on your network. Allow it in Settings, then choose Look again.';
          log.add('scan: local network access refused');
        }
      },
      (t) {
        // A TV found by debugging replaces the same TV found only by its remote service.
        found.removeWhere((f) => f.host == t.host && f.by == FoundBy.remoteService && t.debuggingOn);
        if (!t.debuggingOn && found.any((f) => f.host == t.host)) return;
        found.add(t);
        log.add('scan: found ${t.address} by ${t.by.name}');
        _changed();
      },
      onDone: () {
        scanning = false;
        log.add('scan: done, ${found.length} found');
        _changed();
      },
    );
  }

  /// Returns an error message for the field, or null when the address was taken.
  String? connectTyped(String text) {
    final t = Discovery.parseTyped(text);
    if (t == null) return 'Type the address the TV shows, like 192.168.1.50';
    connect(t);
    return null;
  }

  void choose(FoundTv t) {
    if (t.needsPairing) {
      pairingTarget = t;
      pairingError = null;
      _changed();
    } else {
      connect(t);
    }
  }

  Future<void> pair(String address, String code) async {
    final at = Discovery.parseTyped(address);
    if (at == null || !RegExp(r'^\d{6}$').hasMatch(code.trim())) {
      pairingError = 'Type the address with its port and the 6-digit code, both as the TV shows them.';
      _changed();
      return;
    }
    pairing = true;
    pairingError = null;
    _changed();
    final ok = await AdbPairing.pair(at.host, at.port, code.trim(), await crypto).catchError((_) => false);
    log.add('pair: ${ok ? 'paired' : 'refused'}');
    pairing = false;
    if (!ok) {
      pairingError = 'The TV did not accept that code. Codes change each time the pairing window opens.';
      _changed();
      return;
    }
    final t = pairingTarget ?? at;
    pairingTarget = null;
    await connect(t);
  }

  void cancelPairing() {
    pairingTarget = null;
    _changed();
  }

  // ---- Allow on TV ----

  /// Bumped whenever the person starts over with a TV (connect, Back to Find TV): work begun before it was for a
  /// connection that's gone, and stops instead of moving the steps on.
  int _epoch = 0;
  void _startOver() {
    _epoch++;
    checkingChanges = const [];
    _reconnecting = _checkingWho = false;
  }

  bool _connecting = false;

  /// One attempt at a time (Phase 0: the TV shows one Allow prompt at a time); a second tap while one runs is ignored.
  Future<void> connect(FoundTv t) async {
    if (_connecting) return;
    _connecting = true;
    try {
      await _connect(t);
    } finally {
      _connecting = false;
      _afterGuard();
    }
  }

  Future<void> _connect(FoundTv t) async {
    _startOver();
    reconnectError = null;
    confirmingStop = false;
    await _scan?.cancel();
    scanning = false;
    if (env.network != null && !await env.network!.ensureAllowed()) {
      findError =
          'TV Setup needs the Nearby devices permission to reach your TV. Allow it in Settings, then try again.';
      log.add('connect: local network access refused');
      _changed();
      return;
    }
    await _link?.close();
    _identity = _givenName = null;
    current = null;
    fromSaved = false;
    savedLink = SavedLink.idle;
    tvChanges = const [];
    final same = target != null && target!.host == t.host && target!.port == t.port;
    allowAsks = same ? allowAsks + 1 : 1;
    target = t;
    final link = env.openLink(t.host, t.port, await crypto);
    _link = link;
    fingerprint = link.fingerprint;
    linkState = LinkState.connecting;
    goTo(SetupStep.allow);
    _watch(link);
    if (await link.open()) {
      log.add('link: connected, encrypted ${link.encrypted}');
      goTo(SetupStep.modelCheck);
      await checkModel();
    }
  }

  void _watch(TvLink link) => link.states.listen((s) {
    if (!identical(link, _link)) return; // an older link closing
    linkState = s;
    log.add('link: ${s.name}');
    if (s != LinkState.connecting && s != LinkState.awaitingAllow) confirmingStop = false;
    if (s == LinkState.lost) {
      if (_quietSteps.contains(step) && !editing) {
        // Nothing on the TV changes before Make these changes: connect again quietly, here.
        unawaited(reconnectIfLost());
      } else if (editing && fromSaved) {
        // The editor goes on without it; only the status line says so.
        unawaited(reconnectIfLost());
      } else if (step != SetupStep.done && !editing) {
        failure = 'The connection to the TV was lost.';
      }
    }
    _changed();
  });

  /// Where a lost connection is simply opened again: nothing on the TV has changed yet (Model check, Review changes),
  /// or everything has finished (Done).
  static const _quietSteps = {SetupStep.modelCheck, SetupStep.review, SetupStep.done};

  bool _reconnecting = false;

  /// True while the link is being opened again on Model check, Review changes, Done or in the editor.
  bool get reconnecting => _reconnecting;

  /// Set when connecting again failed on Model check or Review changes: the step stays, with Try again.
  String? reconnectError;

  /// Opens the link again when it went away, quietly: a phone pauses an app in the background and its connection to
  /// the TV ends, or the network drops it. The key is trusted by then, so the TV asks nothing. On Model check and
  /// Review changes nothing on the TV has changed yet; after Done and in the editor everything has finished. Called
  /// when the link is lost there, when the app comes back to the front, from Try again, and before Put on TV and Undo
  /// everything. Never while counting (which reconnects on its own) or while changes are being made.
  ///
  /// Up to [reconnectAttempts] tries of [reconnectTimeout] each. When a guarded step holds the connection (connecting,
  /// counting, making changes), it is noted and run as soon as that step lets go, so a drop is never just forgotten.
  Future<void> reconnectIfLost() async {
    final t = target;
    if (t == null || demo || profile == null || connected || _reconnecting) return;
    if (!_quietSteps.contains(step) && !editing) return;
    if (current != null && (editing || step == SetupStep.done)) return connectSaved();
    if (_inBackground) {
      // A paused app's network is cut off on Android: attempts now would fail and use up the tries. Back in front,
      // [resumed] connects.
      _reconnectWanted = true;
      log.add('link: reconnect waits for the app to be in front');
      return;
    }
    if (_connecting || preparingReview || _installing) {
      _reconnectWanted = true;
      log.add(
        'link: reconnect waits for ${_connecting
            ? 'connecting'
            : preparingReview
            ? 'counting'
            : 'changes'}',
      );
      return;
    }
    final epoch = _epoch;
    _reconnecting = true;
    reconnectError = null;
    _changed();
    try {
      var ok = false;
      for (var attempt = 1; attempt <= reconnectAttempts && !ok; attempt++) {
        ok = await _reopen(epoch, attempt: attempt);
        if (epoch != _epoch) return; // went Back meanwhile
        if (!ok && _inBackground) {
          _reconnectWanted = true; // sent to the background meanwhile: start over once back in front
          log.add('link: reconnect waits for the app to be in front');
          return;
        }
      }
      if (ok) {
        if (_installer != null) _installer = _makeInstaller();
      } else if (!editing && step != SetupStep.done) {
        reconnectError = 'Couldn\'t reach the TV.';
        log.add('link: could not reconnect on ${step.label} after $reconnectAttempts attempts');
      }
    } finally {
      if (epoch == _epoch) _reconnecting = false;
      _changed();
    }
  }

  static const reconnectAttempts = 3;

  /// Each reconnect attempt's limit. Not const so tests can shorten it.
  static Duration reconnectTimeout = const Duration(seconds: 10);

  /// A drop seen while a guarded step held the connection: reconnect once it lets go.
  bool _reconnectWanted = false;

  /// Called as each guarded step ends.
  void _afterGuard() {
    if (!_reconnectWanted) return;
    _reconnectWanted = false;
    if (!connected) unawaited(reconnectIfLost());
  }

  bool _inBackground = false;

  /// The app went to the background (another app, or the screen off).
  void backgrounded() {
    if (_inBackground) return;
    _inBackground = true;
    log.add('app: in the background on ${step.label}');
  }

  /// While a reconnect waits on the TV's Allow (this device's key isn't kept there): the notice says so.
  bool get reconnectNeedsAllow =>
      savedLink == SavedLink.askingAllow || _reconnecting && linkState == LinkState.awaitingAllow;

  /// The app is back in front: check the connection now (a phone may have closed it while the app was paused), and
  /// open it again if it has gone.
  Future<void> resumed() async {
    _inBackground = false;
    _reconnectWanted = false;
    if (target == null || demo) return;
    log.add('app: back in front on ${step.label}, link ${linkState.name}');
    final link = _link;
    if (link != null && link.isOpen) {
      await link.checkNow(); // a dead one is reported lost, and _watch reconnects
    } else {
      await reconnectIfLost();
    }
  }

  /// The link is open, but not known to be to the same TV yet.
  bool _checkingWho = false;

  /// The link, when it can be used now.
  TvLink? get _live => (_link?.isOpen ?? false) && !_checkingWho ? _link : null;

  /// Opens the link to the same TV again after it dropped during [epoch]'s work, quietly: the key is trusted by then.
  /// False when it can't, or when the person has moved on meanwhile.
  Future<bool> _reopen(int epoch, {int attempt = 1}) async {
    final t = target;
    if (t == null || epoch != _epoch) return false;
    log.add('link: reconnecting, attempt $attempt');
    await _link?.close();
    final link = env.openLink(t.host, t.port, await crypto);
    _link = link;
    _watch(link);
    // Whoever answers at the address is only used once it's known to be the same TV.
    _checkingWho = _identity != null;
    var ok = false;
    try {
      ok = await link.open(within: reconnectTimeout);
      if (ok && _identity != null && (await _whoIs(link)).id != _identity) {
        log.add('link: not the same TV any more, closed');
        await link.close();
        ok = false;
      }
    } finally {
      if (identical(link, _link)) _checkingWho = false;
    }
    if (epoch != _epoch) return false;
    if (ok) {
      failure = null;
      log.add('link: reconnected');
    }
    return ok;
  }

  /// The debugging settings to turn off on this TV when done (DeviceProfile.debuggingToTurnOff).
  String get debuggingToTurnOff =>
      profile?.debuggingToTurnOff(wireless: target?.needsPairing ?? false) ?? 'USB debugging';

  /// How many times this TV has been asked in a row (Connect, then each Ask again). Only from the second can an
  /// older question still be up on the TV, which is when Allow on TV mentions it.
  int allowAsks = 0;

  /// True after Back was tapped on Allow on TV while the TV's question is up: the step asks before giving up the wait.
  ///
  /// Going back closes the connection the TV is asking about, so Allow pressed afterwards approves nothing and the
  /// question has to be asked again (Phase 0). Back sits under a thumb at the bottom left of a phone, and a phone log
  /// (17 and 18 Nov) showed the wait ending 4 and 13 s in through it. So one tap only asks; the wait goes on meanwhile.
  bool confirmingStop = false;

  bool get _waitingForAllow => linkState == LinkState.connecting || linkState == LinkState.awaitingAllow;

  /// Back on Allow on TV: straight back to Find TV once the attempt has ended, otherwise ask first.
  Future<void> backFromAllow() async {
    if (step == SetupStep.allow && _waitingForAllow) {
      if (confirmingStop) return;
      confirmingStop = true;
      log.add('allow: Back tapped while waiting, asking first');
      _changed();
      return;
    }
    await backToFind();
  }

  void keepWaiting() {
    if (!confirmingStop) return;
    confirmingStop = false;
    log.add('allow: kept waiting');
    _changed();
  }

  Future<void> stopWaiting() async {
    log.add('allow: stopped waiting');
    await backToFind();
  }

  /// A new attempt, only ever after the previous connection is closed (Phase 0: one prompt at a time).
  /// Ignored while the TV is still asking about the current attempt: Ask again is for after the wait has ended.
  Future<void> askAgain() async {
    if (_connecting || _waitingForAllow) return;
    final t = target;
    if (t != null) await connect(t);
  }

  Future<void> backToFind() async {
    _startOver();
    reconnectError = null;
    confirmingStop = false;
    if (_link != null) log.add('link: closed by Back on ${step.label}');
    await _link?.close();
    _link = null;
    _clearArt(null);
    linkState = LinkState.idle;
    goTo(SetupStep.findTv);
  }

  // ---- Model check ----

  Future<void> checkModel() async {
    final link = _link;
    if (link == null) return;
    checking = true;
    checkError = null;
    _changed();
    try {
      final info = DeviceInfo.parse(await link.run(DeviceInfo.command(env.launcher.package)));
      final who = await _whoIs(link);
      _identity = who.id;
      _givenName = who.name;
      current = saved.byId(who.id);
      profile = DeviceProfile(info, env.launcher);
      _clearArt(AppArt(AppArt.folderFor(env.supportFolder, Installer.tvIdOf(info))));
      themeChoice = null;
      existingPictures = null;
      foundTheme = null;
      tvTheme = null;
      if (env.launcherApk == null) log.add('model: this build has no launcher APK (assets/launcher/launcher.apk)');
      log.add(
        'model: ${info.manufacturer} ${info.model}, Android ${info.android} (sdk ${info.sdk}), '
        'firmware ${info.firmwareLine}, home ${info.homeComponent}, launcher ${info.installedLauncherVersion}',
      );
      playback = Playback.parse(await link.run(Playback.command));
      log.add('playback: ${playback!.block ?? 'clear'}');
      unawaited(refreshAppArt());
      unawaited(_lookForWarmColours(link));
    } catch (e) {
      checkError = 'The TV stopped answering. Check it is on and try again.';
      log.add('model: failed $e');
    }
    checking = false;
    _changed();
  }

  Future<void> recheckPlayback() async {
    final link = _link;
    if (link == null) return;
    checking = true;
    _changed();
    try {
      playback = Playback.parse(await link.run(Playback.command));
      log.add('playback: ${playback!.block ?? 'clear'}');
    } catch (_) {
      checkError = 'The TV stopped answering.';
    }
    checking = false;
    _changed();
  }

  // ---- App pictures ----

  /// Each app's Home tile picture from this TV, by package (launcher 2.8 and later). Empty before a TV is connected;
  /// the editor shows the letter tile for any app missing here, and always in demo mode.
  Map<String, Uint8List> appArt = const {};
  AppArt? _art;

  /// Each app's label as the TV's Home shows it, by package: all of them from launcher 2.9 and later, only the plain
  /// text ones from package info before. The mini TV names (and orders) the rest itself, and always in demo mode.
  Map<String, String> appLabels = const {};

  /// The apps the TV's Home shows, from launcher 2.9 and later (its label list); null before, and the mini TV works
  /// them out from the TV's entries.
  List<String>? homeApps;

  /// The versionCode each app's picture here is of (kept or read), so it's asked again only once the app updates.
  final Map<String, int> _artGot = {};
  Future<void>? _artRun;

  /// Reads the TV's app labels, shows the pictures this computer kept for the apps' current versions, then reads from
  /// the TV only the pictures it doesn't have: each app's is read once per TV and app version. Runs after Model check
  /// and again after setup (the launcher may only then be new enough, an app may have updated, or its picture may have
  /// failed); one run at a time.
  Future<void> refreshAppArt() {
    final before = _artRun;
    final run = () async {
      await before;
      await _refreshAppArt();
      _update(
        (c) => mapEquals(c.labels, appLabels) && listEquals(c.homeApps, homeApps) && mapEquals(c.art, _artGot)
            ? c
            : c.copyWith(labels: appLabels, homeApps: homeApps, art: {..._artGot}),
      );
    }();
    _artRun = run;
    return run;
  }

  Future<void> _refreshAppArt() async {
    final art = _art, link = _live, p = profile;
    if (art == null || link == null || p == null) return;
    Map<String, int> versions;
    String? launcher;
    try {
      versions = AppArt.parseVersions(await link.run(AppArt.versionsCommand));
      final s = await link.run('dumpsys package ${env.launcher.package} | grep -m1 versionName');
      launcher = RegExp(r'versionName=(\S+)').firstMatch(s)?[1];
    } catch (_) {
      return;
    }
    if (!identical(_art, art)) return; // another TV since
    _versions = versions;
    unawaited(_readDockIcons());
    await _refreshLabels(link, launcher, art);
    if (!identical(_art, art)) return;
    final home = homeApps;
    final apps = [for (final a in MiniApps.forTv(home ?? p.info.tvApps, fromHome: home != null)) a.package];

    final want = {
      for (final a in apps)
        if (versions[a] case final v? when _artGot[a] != v) a: v,
    };
    final kept = await art.cached(want);
    if (kept.isNotEmpty && identical(_art, art)) {
      for (final k in kept.keys) {
        _artGot[k] = want[k]!;
      }
      appArt = {...appArt, ...kept};
      log.add('app art: ${kept.length} kept on this computer');
      _changed();
    }
    final ask = {
      for (final e in want.entries)
        if (_artGot[e.key] != e.value) e.key: e.value,
    };
    if (ask.isEmpty) return;
    if (!AppArt.serves(launcher)) {
      log.add('app art: launcher ${launcher ?? 'not installed'} has none, letter tiles for now');
      return;
    }
    final r = await art.fetch(link, env.launcher, ask);
    if (!identical(_art, art)) return;
    for (final k in r.got.keys) {
      _artGot[k] = ask[k]!;
    }
    log.add(
      'app art: ${r.got.length} of ${ask.length} read from the TV'
      '${r.missing.isEmpty ? '' : ', letter tiles for ${r.missing.join(', ')}'}',
    );
    if (r.got.isNotEmpty) {
      appArt = {...appArt, ...r.got};
      _changed();
    }
  }

  /// Each dock app's own square icon, by package, as the launcher's icon dock draws it (core/apk_icon.dart): its
  /// provider hands out only the wide picture of an ordinary tile. Read for the apps the glass dock shows, once per
  /// app version, and kept on this computer like the other pictures.
  Map<String, Uint8List> dockIcons = const {};
  final Map<String, int> _iconGot = {};
  Map<String, int> _versions = const {};
  List<String> _iconsWanted = const [];
  bool _readingIcons = false;

  /// The editor's glass dock shows [packages]: reads the icons it doesn't have yet, in the background.
  void wantDockIcons(List<String> packages) {
    if (demo || listEquals(packages, _iconsWanted)) return;
    _iconsWanted = packages;
    unawaited(_readDockIcons());
  }

  /// Shows the icons this computer has of [versions] (package to versionCode).
  Future<void> _keptIcons(Map<String, int> versions) async {
    final art = _art;
    final kept = await art?.icons.cached(versions) ?? const <String, Uint8List>{};
    if (kept.isEmpty || !identical(_art, art)) return;
    for (final k in kept.keys) {
      _iconGot[k] = versions[k]!;
    }
    dockIcons = {...dockIcons, ...kept};
    _changed();
  }

  /// One app at a time, and one run: what is asked for meanwhile is read by the same run. An app whose icon can't be
  /// read isn't tried again until the next connection.
  Future<void> _readDockIcons() async {
    if (_readingIcons) return;
    _readingIcons = true;
    final tried = <String>{};
    try {
      while (true) {
        final art = _art, link = _live;
        if (art == null || link == null) return;
        final next = _iconsWanted
            .where((p) => _versions[p] != null && _iconGot[p] != _versions[p] && !tried.contains(p))
            .firstOrNull;
        if (next == null) return;
        tried.add(next);
        final version = _versions[next]!;
        await _keptIcons({next: version});
        if (_iconGot[next] == version || !identical(_art, art)) continue;
        final icon = await ApkIcon.read(link, next, sdk: profile?.info.sdk ?? 0, log: (s) => log.add('dock icon: $s'));
        final png = icon == null ? null : await IconDraw.png(icon);
        if (!identical(_art, art)) continue;
        if (png == null || AppArt.pngSize(png) == null) {
          log.add('dock icon: none for $next, its other picture stands in');
          continue;
        }
        await art.icons.keep(next, version, png);
        if (!identical(_art, art)) continue;
        _iconGot[next] = version;
        dockIcons = {...dockIcons, next: png};
        log.add('dock icon: $next read from the TV');
        _changed();
      }
    } catch (e) {
      log.add('dock icon: stopped, $e'); // the connection dropped: read on the next one
    } finally {
      _readingIcons = false;
    }
  }

  /// The labels from the launcher when it lists them, else the plain-text ones from package info.
  Future<void> _refreshLabels(TvLink link, String? launcher, AppArt art) async {
    var labels = const <String, String>{}, from = 'package info';
    List<String>? home;
    try {
      if (AppLabels.serves(launcher)) {
        labels = AppLabels.parseQuery(await link.run(AppLabels.query(env.launcher)));
        from = 'the launcher';
        if (labels.isNotEmpty) home = labels.keys.toList();
      }
      if (labels.isEmpty) {
        labels = AppLabels.parsePackageInfo(await link.run(AppLabels.packageInfoCommand));
        from = 'package info';
      }
    } catch (_) {
      return;
    }
    if (!identical(_art, art) || (mapEquals(labels, appLabels) && listEquals(home, homeApps))) return;
    appLabels = labels;
    homeApps = home;
    log.add('app labels: ${labels.length} from $from');
    _changed();
  }

  bool get canContinueFromModel =>
      profile != null && profile!.canInstall && playback?.block == null && env.launcherApk != null;

  // ---- Review changes ----

  /// Where backups (the TV's settings and its theme files) are kept on this computer.
  Directory get backupFolder => Directory('${env.supportFolder.path}/backups');

  bool get keepingTheme => themeChoice == ThemeChoice.keep;

  /// Keeping a theme this app can't read: the editor can't start from it, only replace it.
  bool get keepingUnread => keepingTheme && tvTheme == null && !(existingPictures?.readable ?? true);

  Installer _makeInstaller() => Installer(
    tv: _link!,
    profile: profile!,
    launcher: env.launcher,
    apk: env.launcherApk!,
    theme: keepingTheme ? null : selectedTheme,
    backupFolder: backupFolder,
    log: log,
    tvKey: _identity,
  );

  List<PlannedChange> _plan() =>
      _installer!.plan(remoteSums: _remoteSums, keeping: keepingTheme ? existingPictures : null);

  /// Keeping the TV's theme takes the picked one out of setup's plan.
  void answerTheme(ThemeChoice choice) {
    if (profile == null) return;
    themeChoice = choice;
    log.add('theme choice for this TV: ${choice.name}');
    if (_link != null && _installer != null) {
      _installer = _makeInstaller();
      plan = _plan();
    }
    _changed();
  }

  /// True while Continue on Model check counts what is on the TV; Continue is busy then, and a second tap does nothing.
  bool preparingReview = false;

  /// How many times counting starts over after the connection dropped, before it gives up and says so.
  static const countAttempts = 3;

  /// Counts what the TV has (the launcher's theme files, or the current launcher's) and moves on to Review changes.
  /// Runs once at a time. Every count is whole or not used: when the connection drops part way, it reconnects and
  /// counts again from the start; when the person goes Back meanwhile, it stops without moving on.
  Future<void> goReview() async {
    if (preparingReview || step != SetupStep.modelCheck || profile == null) return;
    final epoch = _epoch;
    preparingReview = true;
    checkError = null;
    _changed();
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          final counted = await _countForReview();
          if (epoch != _epoch) return;
          _installer = counted.installer;
          _remoteSums = counted.sums;
          existingPictures = counted.pictures;
          foundTheme = counted.found;
          final worth = counted.pictures.worthAsking || (foundTheme?.worthKeeping(env.themes) ?? false);
          themeChoice = worth ? themeChoice ?? ThemeChoice.keep : null;
          _installer = _makeInstaller();
          break;
        } catch (e) {
          if (epoch != _epoch) return; // went Back: that connection is gone, and so is this count
          log.add('review: counting failed ($e)');
          if (isCutOff(e) && attempt < countAttempts && await _reopen(epoch)) {
            log.add('review: counting again from the start');
            continue;
          }
          if (epoch != _epoch) return;
          checkError =
              'The connection to the TV dropped while counting what is on it. Check the TV is on, then '
              'choose Continue again.';
          return;
        }
      }
      plan = _plan();
      goTo(SetupStep.review);
    } finally {
      preparingReview = false;
      _changed();
      _afterGuard();
    }
  }

  /// What the TV has: the theme of the launcher that is Home when it's another of the family (com.gathin.tvhome, TV
  /// Studio's), since that is what the person sees today; else this launcher's own.
  Future<({Installer installer, Map<String, String>? sums, ExistingPictures pictures, TvTheme? found})>
  _countForReview() async {
    final installer = _makeInstaller();
    final p = profile!;
    final installed = p.info.installedLauncherVersion != null;
    final previous = p.previousLauncher;
    if (previous != null) {
      final theirs = await TvThemeReader.look(_link!, previous);
      final pictures = ExistingPictures.from(theirs?.sums, env.themes, fromLauncher: previous);
      log.add('theme on the current launcher: ${pictures.count} pictures of its own');
      if (!installed || pictures.worthAsking || (theirs?.worthKeeping(env.themes) ?? false)) {
        return (
          installer: installer,
          sums: installed ? await installer.remoteSums() : null,
          pictures: pictures,
          found: theirs,
        );
      }
    }
    if (!installed) {
      return (installer: installer, sums: null, pictures: const ExistingPictures(count: 0, kinds: []), found: null);
    }
    final ours = await TvThemeReader.look(_link!, env.launcher.package);
    final pictures = ExistingPictures.from(ours?.sums, env.themes);
    log.add('theme on the TV: ${pictures.readable ? '${pictures.count} pictures of its own' : 'not readable'}');
    return (installer: installer, sums: ours?.sums, pictures: pictures, found: ours);
  }

  void chooseTheme(ThemePack t) {
    if (t == selectedTheme) return;
    selectedTheme = t;
    log.add('theme: chose ${t.manifest.id}');
    if (_link != null && profile != null) {
      _installer = _makeInstaller();
      plan = _plan();
    }
    _changed();
  }

  // ---- Installing ----

  /// Runs [body] under the work guard: once it has started, it runs to its end even if the app goes to the background.
  Future<T> _guarded<T>(String what, Future<T> Function() body) async {
    try {
      await env.work.begin(what);
    } catch (e) {
      log.add('work guard: could not start ($e)');
    }
    try {
      return await body();
    } finally {
      try {
        await env.work.end();
      } catch (_) {}
    }
  }

  bool _installing = false;

  Future<void> makeChanges() async {
    if (_installing) return;
    var installer = _installer;
    if (installer == null) return;
    _installing = true;
    final epoch = _epoch;
    failure = null;
    progress
      ..clear()
      ..addAll({for (final c in plan) c.id: TaskStatus.waiting});
    goTo(SetupStep.installing);
    final t = target!, info = profile!.info;
    var note = UnfinishedSetup(
      tvId: Installer.tvIdOf(info),
      name: info.displayName,
      host: t.host,
      port: t.port,
      startedAt: DateTime.now(),
      steps: [for (final c in plan) (id: c.id, title: c.title)],
      done: const {},
    );
    _journal.write(note);
    unfinished = null;
    await _guarded('setup', () async {
      for (final c in plan) {
        progress[c.id] = TaskStatus.running;
        _changed();
        try {
          // The backup only reads the TV and keeps a copy, so when the connection drops part way it is done again
          // from the start once reconnected: setup never goes on without the whole list checked.
          for (var attempt = 1; ; attempt++) {
            try {
              await installer!.runStep(c.id);
              break;
            } catch (e) {
              if (c.id != 'backup' || !isCutOff(e) || attempt >= countAttempts) rethrow;
              log.add('backup: the connection dropped ($e), reconnecting to start it again');
              if (!await _reopen(epoch)) rethrow;
              installer = _installer = _makeInstaller();
            }
          }
          progress[c.id] = TaskStatus.done;
          note = note.withDone(c.id);
          _journal.write(note);
        } catch (e) {
          progress[c.id] = TaskStatus.failed;
          failure = e is StepFailed
              ? e.message
              : 'This step failed in a way TV Setup doesn\'t recognise. Export log has what the TV answered.';
          log.add('step ${c.id} failed: $e');
          _changed();
          return;
        }
      }
      _journal.clear();
      await _remember();
      goTo(SetupStep.done);
    }).whenComplete(() {
      _installing = false;
      _afterGuard();
    });
    // The launcher may only now be one that has app pictures.
    if (step == SetupStep.done) unawaited(refreshAppArt());
  }

  /// Connects to the TV of [unfinished] again; setup then goes on from Model check as usual.
  Future<void> resumeUnfinished() async {
    final u = unfinished;
    if (u == null) return;
    log.add('unfinished setup: connecting again');
    await connect(FoundTv(host: u.host, port: u.port, name: u.name, by: FoundBy.typed));
  }

  /// The person chose to leave it; the note goes.
  void forgetUnfinished() {
    _journal.clear();
    unfinished = null;
    log.add('unfinished setup: forgotten');
    _changed();
  }

  bool get installFinished => step == SetupStep.installing && progress.values.every((s) => s == TaskStatus.done);

  // ---- Undo everything ----

  /// What Undo everything will do here, and whether removing the launcher is a choice at all.
  Future<({List<String> lines, bool canRemove})> undoPlan({required bool removeLauncher}) async {
    final i = _installer ?? (_link != null && profile != null ? _makeInstaller() : null);
    final b = await i?.readBackup();
    if (i == null || b == null) return (lines: const <String>[], canRemove: false);
    SettingsNow? now;
    try {
      now = await i.settingsNow();
    } catch (e) {
      log.add('undo: could not read the settings as they are now ($e); listing them all');
    }
    NightNow? night;
    try {
      night = await i.nightNow();
    } catch (e) {
      log.add('undo: could not read Night light ($e)');
    }
    return (
      lines: i.undoPlan(b, removeLauncher: removeLauncher, now: now, night: night),
      canRemove: Installer.canRemoveLauncher(b),
    );
  }

  /// Undo everything stopped because Night light's colours are still in a picture mode the TV isn't showing: the dialog
  /// offers to undo the rest anyway.
  bool coloursElsewhere = false;

  /// Null on success, or what went wrong.
  Future<String?> undoEverything({required bool removeLauncher, bool leaveOtherColours = false}) async {
    await reconnectIfLost();
    final i = _installer ?? (_link != null && profile != null ? _makeInstaller() : null);
    if (i == null) return 'Connect to the TV first.';
    undoing = true;
    coloursElsewhere = false;
    _changed();
    try {
      await _guarded(
        'undo',
        () => i.undoEverything(removeLauncher: removeLauncher, leaveOtherColours: leaveOtherColours),
      );
      _journal.clear();
      unfinished = null;
      // The TV isn't set up any more: the next launch starts from the beginning.
      if (current case final tv?) {
        current = null;
        forget(tv);
      }
      return null;
    } on ColoursElsewhere {
      coloursElsewhere = true;
      return 'Night light is off, but its warm colours are still in another of the TV\'s picture modes, often the one '
          'for Home and ordinary video. Open Home on the TV, wait ten seconds, then choose Undo everything again. '
          'Nothing else has been undone yet.';
    } catch (e) {
      log.add('undo failed: $e');
      return e is StepFailed
          ? e.message
          : 'Undo everything stopped before the end. Try it again; Export log has what the TV answered.';
    } finally {
      undoing = false;
      _changed();
    }
  }

  // ---- Night light ----

  /// Night light left its colours on the TV and the launcher isn't there to put them back: [here] in the picture mode
  /// the TV shows now, else only in another one. [gone] says the launcher was removed or switched off. Null otherwise.
  ({bool here, bool gone})? warmLeft;

  /// While the colours are being put back or looked at again.
  bool fixingColours = false;

  /// How long a launcher that has just started gets before its colours count as left behind. Not const, for tests.
  static Duration warmSecondLook = const Duration(seconds: 10);

  /// Looks, on every connection, whether Night light's colours were left on the TV, and keeps the backup's copy of how
  /// each picture mode was up to date. Reads only: the TV isn't changed until the person says so.
  Future<void> _lookForWarmColours(TvLink link) async {
    warmLeft = null;
    try {
      var left = await _warmNow();
      if (left != null) {
        await Future<void>.delayed(warmSecondLook);
        if (!identical(link, _link) || !connected) return;
        left = await _warmNow();
      }
      if (!identical(link, _link) || left == null) return;
      log.add('night light: warm colours were left on the TV (${left.here ? 'showing now' : 'in another mode'})');
      warmLeft = left;
      _changed();
    } catch (e) {
      log.add('night light: not looked at (${e.runtimeType})');
    }
  }

  Future<({bool here, bool gone})?> _warmNow() async {
    final i = _editorInstaller(selectedTheme);
    final n = await i?.nightNow();
    if (i == null || n == null) return null;
    final b = await i.keepNightColours(n, local: true);
    final owed = n.owed(b?.nightColours);
    if (n.lookedAfter || owed.isEmpty) return null;
    return (here: owed.containsKey(n.picture?.mode), gone: n.launcherVersion == null || n.launcherOff);
  }

  /// Puts back the colours the TV shows now. Null when that's done, or what went wrong; [warmLeft] then says whether
  /// another picture mode still has them.
  Future<String?> putColoursBack() => _fixColours((i) async {
    await _guarded('night light', i.putColoursBack);
    warmLeft = await _warmNow();
  });

  /// Reads the TV again: it may show the other picture mode by now.
  Future<String?> lookAgainForColours() => _fixColours((_) async => warmLeft = await _warmNow());

  Future<String?> _fixColours(Future<void> Function(Installer i) body) async {
    await reconnectIfLost();
    final i = _editorInstaller(selectedTheme);
    if (i == null) return 'The TV isn\'t connected. Try again once it is.';
    fixingColours = true;
    _changed();
    try {
      await body(i);
      return null;
    } catch (e) {
      log.add('night light: colours not put back: $e');
      return e is StepFailed ? e.message : 'The TV stopped answering before the end. Try again.';
    } finally {
      fixingColours = false;
      _changed();
    }
  }

  /// Night light as the TV has it; null without a TV, or when its answer didn't arrive whole.
  Future<NightNow?> readNight() async => _editorInstaller(selectedTheme)?.nightNow();

  /// Gives the TV [s] at once. Returns the TV as it is then, or what went wrong in words.
  Future<({NightNow? now, String? error})> sendNight(
    NightSettings s, {
    bool untilTomorrow = false,
    bool preview = false,
    bool ready = false,
    NightNow? seen,
  }) async {
    await reconnectIfLost();
    final i = _editorInstaller(selectedTheme);
    if (i == null || tvChanges.isNotEmpty) {
      return (
        now: null,
        error: i == null
            ? 'The TV isn\'t connected. Try again once it is.'
            : 'The TV changed since it was last checked. Check it first.',
      );
    }
    try {
      final n = await _guarded(
        'night light',
        () => i.setNightLight(s, untilTomorrow: untilTomorrow, preview: preview, ready: ready, seen: seen),
      );
      return (now: n, error: null);
    } catch (e) {
      log.add('night light: not set: $e');
      return (now: null, error: e is StepFailed ? e.message : 'The TV stopped answering before the end. Try again.');
    }
  }

  // ---- The TV's theme, for the editor ----

  /// The TV's own theme as the editor took it in, first among the picks; null when the TV shows one of this app's
  /// themes as it comes, or nothing was read.
  ThemePack? tvTheme;

  /// How bright what [tvTheme] shows behind Home is, as wallpaperLuminance has it for the shipped themes.
  double tvLuminance = 0.5;

  /// The themes to pick from: the TV's own, then this app's.
  List<ThemePack> get themes => [?tvTheme, ...env.themes];

  /// The editor took in [t] (null: the TV shows a shipped theme), and starts from [select].
  void useTvTheme(ThemePack? t, {required ThemePack select, double luminance = 0.5}) {
    tvTheme = t;
    tvLuminance = luminance;
    selectedTheme = select;
    log.add('editor: starts from ${t == null ? 'the ${select.manifest.id} theme' : 'the TV\'s own theme'}');
    _changed();
  }

  /// This TV, for what's kept about it on this device.
  String? get tvId => profile == null ? null : _identity ?? formerTvId;

  /// What it was filed under up to 1.0.4: the same for every TV of its model and firmware.
  String? get formerTvId => profile == null ? null : Installer.tvIdOf(profile!.info);

  /// Whether this setup has connected to a TV whose theme the editor can read.
  bool get canReadTvTheme => !demo && _link != null && profile != null;

  /// The launcher's theme as it is on the TV now; null when its folder can't be read. Reconnects first, and reads
  /// again when the connection drops part way.
  Future<TvTheme?> lookAtTvTheme() => _reading((link) => TvThemeReader.look(link, env.launcher.package));

  /// Reads [t]'s files, those this device has kept from before without the TV.
  Future<void> readTvFiles(TvTheme t, {void Function(int have, int of)? progress}) =>
      _reading((link) => TvThemeReader.files(link, t, cache: fileCache, progress: progress));

  late final fileCache = TvFileCache.inFolder(env.supportFolder);

  Future<T> _reading<T>(Future<T> Function(TvLink link) read) async {
    for (var attempt = 1; ; attempt++) {
      await reconnectIfLost();
      final link = _live;
      if (link == null) throw const LinkDropped('not connected to the TV');
      try {
        return await read(link);
      } catch (e) {
        log.add('editor: reading the TV\'s theme stopped ($e)');
        if (!isCutOff(e) || attempt >= countAttempts) rethrow;
      }
    }
  }

  // ---- Editor ----

  /// The editor is open over the finished setup.
  bool editing = false;

  void openEditor() {
    editing = true;
    log.add('editor: opened');
    _changed();
  }

  /// Back to where the editor was opened from: Your TV is ready, Your TVs, or Find TV.
  void closeEditor() {
    if (fromSaved || _demoFromPicker) {
      _demoFromPicker = false;
      return showPicker();
    }
    editing = false;
    demo = false;
    _changed();
  }

  bool _demoFromPicker = false;

  /// Whether leaving the editor goes to Your TVs.
  bool get leavesToPicker => (fromSaved || _demoFromPicker) && !saved.isEmpty;

  /// The editor without a TV ("Look around without a TV"): themes, Adjust and the mini TV work; nothing can be sent
  /// to a TV or undone, and the mini TV shows the launcher's own dock apps.
  bool demo = false;

  void openDemo() {
    _scan?.cancel();
    _scan = null;
    scanning = false;
    demo = true;
    editing = true;
    _demoFromPicker = picking;
    picking = false;
    log.add('editor: opened without a TV');
    _changed();
  }

  bool get connected => _live != null;

  /// The open link for TV Monitor's reads, or null: no TV, looking around without one, or not connected now.
  TvShell? get monitorShell => demo ? null : _live;

  /// Sends [t] to the TV as a delta, after the playback guard. Null when it's on the TV, or what went wrong in plain
  /// words (the detail goes to the log).
  /// Puts [t] on the TV, and with [use24h] the TV's own 12 or 24-hour setting, which the launcher's clocks follow.
  /// An installer on the open link for the editor's own reads, or null without a TV.
  Installer? _editorInstaller(ThemePack t) {
    final link = _live, p = profile;
    if (link == null || p == null) return null;
    return Installer(
      tv: link,
      profile: p,
      launcher: env.launcher,
      apk: env.launcherApk ?? Uint8List(0),
      theme: t,
      backupFolder: backupFolder,
      log: log,
      tvKey: _identity,
    );
  }

  /// Empties the TV's watchlist_removed.json once its titles are off the list.
  Future<void> clearTvWatchlistRemovals() async {
    try {
      await _editorInstaller(selectedTheme)?.clearWatchlistRemovals();
    } catch (e) {
      log.add('watchlist: the TV\'s list of removed titles couldn\'t be emptied: ${e.runtimeType}');
    }
  }

  /// Puts [t] on the TV from the editor. [keepOwnFontsIn]: the font places the person didn't change, where a font of
  /// their own the TV already uses is kept (Installer.keepOwnFonts). Returns what went wrong, in words, or null, and
  /// the places whose own font was kept with what each says.
  ///
  /// [expect] is what the TV's theme was when it was last read: when it's something else by now, nothing is written
  /// and [changed] is true. [sums] are the TV's files afterwards.
  Future<({String? error, bool changed, Map<String, String>? sums, Map<String, Object?> keptFonts})> putThemeOnTv(
    ThemePack t, {
    bool? use24h,
    Set<String> keepOwnFontsIn = const {},
    Map<String, String>? expect,
  }) async {
    await reconnectIfLost();
    final link = _live, p = profile;
    if (link == null || p == null || tvChanges.isNotEmpty) {
      return (
        error: link != null && p != null
            ? 'The TV changed since it was last checked. Check it first.'
            : 'The TV isn\'t connected. Set it up again to reconnect.',
        changed: false,
        sums: null,
        keptFonts: const <String, Object?>{},
      );
    }
    var kept = const <String, Object?>{};
    final i = Installer(
      tv: link,
      profile: p,
      launcher: env.launcher,
      apk: env.launcherApk ?? Uint8List(0),
      theme: t,
      backupFolder: backupFolder,
      log: log,
      tvKey: _identity,
    );
    try {
      await _guarded('theme', () async {
        await i.guard('theme from the editor');
        // A copy of what's there before the first change from the editor too. The first record wins, so this is
        // instant once setup has saved one.
        final b = await i.backup();
        kept = await i.applyTheme(t, keepOwnFontsIn: keepOwnFontsIn, expect: expect);
        if (use24h != null && use24h != tvUses24h) {
          // How the TV had it goes into the backup first, so Undo everything puts it back.
          await i.rememberTimeFormat(b);
          await i.setTimeFormat(use24h: use24h);
          tvTimeFormat = use24h ? '24' : '12';
        }
      });
      log.add('editor: put ${t.manifest.id} on the TV');
      return (error: null, changed: false, sums: i.sumsAfterApply, keptFonts: kept);
    } on ThemeChangedOnTv {
      return (error: null, changed: true, sums: null, keptFonts: const <String, Object?>{});
    } catch (e) {
      log.add('editor: put on TV failed: $e');
      return (
        error: e is StepFailed ? e.message : 'Put on TV stopped before the end. The TV keeps its last complete theme. Try again; Export log has the details.',
        changed: false,
        sums: null,
        keptFonts: const <String, Object?>{},
      );
    }
  }

  /// The TV's own 12 or 24-hour setting as last read or set: '12', '24', or null when it isn't set.
  String? _tvTimeFormat;
  bool _tvTimeKnown = false;
  String? get tvTimeFormat => _tvTimeKnown ? _tvTimeFormat : profile?.info.timeFormat;
  set tvTimeFormat(String? v) {
    _tvTimeFormat = v;
    _tvTimeKnown = true;
  }

  /// Whether the TV's clocks show 24-hour time. Unset, Android goes by the TV's language; this app takes that as
  /// 12-hour unless this device itself uses 24-hour time, as the mini TV does.
  bool? get tvUses24h => switch (tvTimeFormat) {
    '24' => true,
    '12' => false,
    _ => null,
  };

  /// True while the screensaver is being shown on the TV; [previewLeft] counts down its seconds.
  bool previewing = false;
  int previewLeft = 0;

  /// How long Preview on TV shows the screensaver.
  static const previewSeconds = 10;

  /// Shows the TV's screensaver for [previewSeconds] seconds, as a few presses of the remote's button would, once the
  /// playback check passes: nothing playing, no input or Live TV showing. Then Home wakes. Returns what went wrong, in
  /// words, or null.
  Future<String?> previewScreensaver({Duration tick = const Duration(seconds: 1)}) async {
    if (previewing) return null;
    await reconnectIfLost();
    final link = _live, p = profile;
    if (link == null || p == null) return 'The TV isn\'t connected. Set it up again to reconnect.';
    final i = Installer(
      tv: link,
      profile: p,
      launcher: env.launcher,
      apk: Uint8List(0),
      theme: null,
      backupFolder: backupFolder,
      log: log,
      tvKey: _identity,
    );
    previewing = true;
    previewLeft = previewSeconds;
    notifyListeners();
    try {
      await _guarded('screensaver preview', () async {
        await i.guard('screensaver preview');
        await i.showIdleNow();
        for (; previewLeft > 0; previewLeft--) {
          if (!_disposed) notifyListeners();
          await Future<void>.delayed(tick);
        }
        await i.endIdlePreview();
      });
      return null;
    } catch (e) {
      log.add('preview: failed: $e');
      return e is StepFailed
          ? e.message
          : 'The preview stopped early. If the screensaver still shows, press any button on the remote.';
    } finally {
      previewing = false;
      previewLeft = 0;
      if (!_disposed) notifyListeners();
    }
  }

  // ---- Log ----

  /// Writes the log to [folder] and returns the file.
  /// Writes the whole log (earlier sessions included) to [file].
  Future<void> exportLogTo(File file) async {
    await file.writeAsString(log.export(appVersion: env.appVersion), flush: true);
    log.add('log exported');
  }

  /// The whole log as text, for a platform that saves it itself (Android's Save dialog).
  String exportLogText() => log.export(appVersion: env.appVersion);

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _scan?.cancel();
    _link?.close();
    _trying?.close();
    super.dispose();
  }
}
