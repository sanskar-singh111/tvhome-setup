// The setup wizard's state: Find TV, Allow on TV, Model check, Review changes, Installing, Done.
//
// Screens only read this and call its methods; everything that talks to the TV is in lib/core.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_adb/adb_crypto.dart';
import 'package:flutter_adb/adb_pairing.dart';

import '../core/adb/key_store.dart';
import '../core/app_art.dart';
import '../core/app_labels.dart';
import '../core/adb/tv_link.dart';
import '../core/device_profile.dart';
import '../core/discovery.dart';
import '../core/host_services.dart';
import '../core/installer.dart';
import '../core/launcher_info.dart';
import '../core/playback_guard.dart';
import '../core/secrets/secret_store.dart';
import '../core/setup_journal.dart';
import '../core/tv_shell.dart';
import '../core/setup_log.dart';
import '../core/theme_choice.dart';
import '../core/theme_pack.dart';
import '../core/tv_theme.dart';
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

/// What the app needs from its surroundings: where to keep files, and the launcher it installs.
/// This app's version, as in pubspec.yaml (a test checks they match); the exported log starts with it.
const tvSetupVersion = '1.0.4';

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
  });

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

  // ---- Find TV ----

  void startScan() {
    if (scanning) return;
    scanning = true;
    findError = null;
    found.clear();
    log.add('scan: started');
    _changed();
    _scan = _discovery.scan().listen(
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
    _epoch++;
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
      _reconnecting = false;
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
  bool get reconnectNeedsAllow => _reconnecting && linkState == LinkState.awaitingAllow;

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
    final ok = await link.open(within: reconnectTimeout);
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
    _epoch++;
    reconnectError = null;
    confirmingStop = false;
    if (_link != null) log.add('link: closed by Back on ${step.label}');
    await _link?.close();
    _link = null;
    _art = null;
    appArt = const {};
    appLabels = const {};
    homeApps = null;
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
      profile = DeviceProfile(info, env.launcher);
      _art = AppArt(AppArt.folderFor(env.supportFolder, Installer.tvIdOf(info)));
      _artGot.clear();
      appArt = const {};
      appLabels = const {};
      homeApps = null;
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
    }();
    _artRun = run;
    return run;
  }

  Future<void> _refreshAppArt() async {
    final art = _art, link = _link, p = profile;
    if (art == null || link == null || p == null || !link.isOpen) return;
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
    return (lines: i.undoPlan(b, removeLauncher: removeLauncher, now: now), canRemove: Installer.canRemoveLauncher(b));
  }

  /// Null on success, or what went wrong.
  Future<String?> undoEverything({required bool removeLauncher}) async {
    await reconnectIfLost();
    final i = _installer ?? (_link != null && profile != null ? _makeInstaller() : null);
    if (i == null) return 'Connect to the TV first.';
    undoing = true;
    _changed();
    try {
      await _guarded('undo', () => i.undoEverything(removeLauncher: removeLauncher));
      _journal.clear();
      unfinished = null;
      return null;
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
  String? get tvId => profile == null ? null : Installer.tvIdOf(profile!.info);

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
      final link = _link;
      if (link == null || !link.isOpen) throw const LinkDropped('not connected to the TV');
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

  void closeEditor() {
    editing = false;
    demo = false;
    _changed();
  }

  /// The editor without a TV ("Look around without a TV"): themes, Adjust and the mini TV work; nothing can be sent
  /// to a TV or undone, and the mini TV shows the launcher's own dock apps.
  bool demo = false;

  void openDemo() {
    _scan?.cancel();
    _scan = null;
    scanning = false;
    demo = true;
    editing = true;
    log.add('editor: opened without a TV');
    _changed();
  }

  bool get connected => _link?.isOpen ?? false;

  /// The open link for TV Monitor's reads, or null: no TV, looking around without one, or not connected now.
  TvShell? get monitorShell => demo || !connected ? null : _link;

  /// Sends [t] to the TV as a delta, after the playback guard. Null when it's on the TV, or what went wrong in plain
  /// words (the detail goes to the log).
  /// Puts [t] on the TV, and with [use24h] the TV's own 12 or 24-hour setting, which the launcher's clocks follow.
  /// An installer on the open link for the editor's own reads, or null without a TV.
  Installer? _editorInstaller(ThemePack t) {
    final link = _link, p = profile;
    if (link == null || !link.isOpen || p == null) return null;
    return Installer(
      tv: link,
      profile: p,
      launcher: env.launcher,
      apk: env.launcherApk ?? Uint8List(0),
      theme: t,
      backupFolder: backupFolder,
      log: log,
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
    final link = _link, p = profile;
    if (link == null || !link.isOpen || p == null) {
      return (
        error: 'The TV isn\'t connected. Set it up again to reconnect.',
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
    final link = _link, p = profile;
    if (link == null || !link.isOpen || p == null) return 'The TV isn\'t connected. Set it up again to reconnect.';
    final i = Installer(
      tv: link,
      profile: p,
      launcher: env.launcher,
      apk: Uint8List(0),
      theme: null,
      backupFolder: backupFolder,
      log: log,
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
    _scan?.cancel();
    _link?.close();
    super.dispose();
  }
}
