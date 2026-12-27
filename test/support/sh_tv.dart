// A fake TV whose folders are real: the app's own commands run in this computer's sh with the TV's folders moved into
// a temporary one, so what's listed, read, written, copied, checked and deleted is what the commands really do. am, pm,
// cmd, settings and the launcher's provider are stand-ins, and wc prints bare numbers as the TV's does. Never a real TV.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_adb/adb_crypto.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/tv_shell.dart';

import '../core_test.dart' show deviceDump;

class ShTv {
  ShTv({String home = 'com.google.android.tvlauncher/.MainActivity', this.launcher = LauncherInfo.current})
    : root = Directory.systemTemp.createTempSync('tvsetup-shtv') {
    Directory('${root.path}/data').createSync();
    Directory('${root.path}/tmp').createSync();
    File('${root.path}/home').writeAsStringSync('$home\n');
  }

  final Directory root;
  final LauncherInfo launcher;
  final commands = <String>[];

  /// Who this TV is (core/saved_tvs.dart); without either it doesn't say, as an older box may not.
  void identify({String serial = '', String androidId = '', String? name}) {
    File('${root.path}/serial').writeAsStringSync('$serial\n');
    if (androidId.isNotEmpty) File('${root.path}/set-android_id').writeAsStringSync('$androidId\n');
    if (name != null) File('${root.path}/set-device_name').writeAsStringSync('$name\n');
  }

  /// Its firmware: the number in its fingerprint.
  String firmware = '1234';

  /// The version of the launcher on it.
  String version = LauncherInfo.current.versionName;

  /// The apps whose APK it has, by package: files on this computer.
  final apks = <String, File>{};

  /// What installing over the launcher answers.
  String installAnswer = 'Success';

  /// The next transfers of files ([TvShell.runBytes] over 1 command) that are cut off part way, the link going too.
  int cutReads = 0;

  bool get installed => File('${root.path}/installed').existsSync();
  set installed(bool v) => v
      ? File('${root.path}/installed').writeAsStringSync('1')
      : File('${root.path}/installed').existsSync()
      ? File('${root.path}/installed').deleteSync()
      : null;
  String get home => File('${root.path}/home').readAsStringSync().trim();

  Directory folder(String package) => Directory(_moved(Installer.themeDirOf(package)));

  void put(String package, Map<String, List<int>> files) {
    for (final e in files.entries) {
      File('${folder(package).path}/${e.key}')
        ..createSync(recursive: true)
        ..writeAsBytesSync(e.value);
    }
  }

  /// Every file in [package]'s folder, by name.
  Map<String, Uint8List> files(String package) {
    final dir = folder(package);
    if (!dir.existsSync()) return {};
    return {
      for (final f in dir.listSync(recursive: true).whereType<File>())
        f.path.substring(dir.path.length + 1): f.readAsBytesSync(),
    };
  }

  Map<String, Object?> config(String package) =>
      jsonDecode(utf8.decode(files(package)['config.json']!)) as Map<String, Object?>;

  String _moved(String s) =>
      s.replaceAll('/sdcard/Android/data', '${root.path}/data').replaceAll('/data/local/tmp', '${root.path}/tmp');

  String get _standIns =>
      '''
R='${root.path}'
getprop() { cat "\$R/serial" 2>/dev/null; }
wc() { command wc "\$@" | tr -d ' '; }
sync() { :; }
sleep() { :; }
input() { :; }
settings() { f="\$R/set-\$3"; case "\$1" in
  get) if [ -f "\$f" ]; then cat "\$f"; else echo null; fi ;;
  put) echo "\$4" > "\$f" ;;
  delete) rm -f "\$f" ;;
esac; }
dumpsys() { [ "\$1" = package ] && [ -f "\$R/installed" ] && echo "    versionName=$version"; echo "  mCurrentFocus=Window{1 u0 \$(cat "\$R/home")}"; }
am() { case "\$*" in *-W*) echo "Status: ok" ;; esac; }
pm() { case "\$1" in uninstall) rm -rf "\$R/installed" "\$R/data/\$2"; echo Success ;; esac; }
cmd() { case "\$*" in
  *resolve-activity*) cat "\$R/home" ;;
  *set-home-activity*) for a in "\$@"; do :; done; echo "\$a" > "\$R/home" ;;
esac; }
content() { u=\$(echo "\$*" | sed -n 's|.*--uri content://\\([^ ]*\\)\\.theme/\\([^ ]*\\).*|\\1/files/\\2|p')
  case "\$1" in read) cat "\$R/data/\$u" ;; delete) rm -f "\$R/data/\$u" ;; write) return 1 ;; esac; }
''';

  Future<Uint8List> run(String command) async {
    commands.add(command);
    if (command.contains('@@props')) {
      return _bytes(
        deviceDump(
          home: home,
          launcherLine: installed ? '    versionName=$version' : '',
        ).replaceFirst('/1234:', '/$firmware:'),
      );
    }
    if (command.startsWith('pm list packages --show-versioncode')) {
      return _bytes([for (final p in apks.keys) 'package:$p versionCode:7'].join('\n'));
    }
    if (command.startsWith('pm path ')) {
      final apk = apks[command.substring(8)];
      return _bytes(apk == null ? '' : 'package:${apk.absolute.path}\n');
    }
    // This computer's own stat may have other options than a TV's.
    if (command.startsWith('stat -c %s ')) return _bytes('${File(command.split("'")[1]).lengthSync()}\n');
    if (command == Playback.command) {
      return _bytes(
        '@@front\n  mCurrentFocus=Window{1 u0 $home}\n@@media\n  Sessions Stack - have 0 sessions:\n'
        '@@tvinput\n  sessionStateMap:\n  mCallbacks:\n',
      );
    }
    final moved = _moved(command);
    if (moved.contains('/sdcard') || moved.contains('/data/local')) throw StateError('outside the fake TV: $command');
    final r = await Process.run('sh', ['-c', '$_standIns$moved'], stdoutEncoding: null);
    if ('${r.stderr}'.contains('syntax error')) throw StateError('${r.stderr}');
    return Uint8List.fromList(r.stdout as List<int>);
  }

  static Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));
}

class ShLink extends TvLink {
  ShLink(this.tv, super.host, super.port, super.crypto);
  final ShTv tv;
  final _states = StreamController<LinkState>.broadcast();
  LinkState _now = LinkState.idle;

  void _set(LinkState s) {
    _now = s;
    if (!_states.isClosed) _states.add(s);
  }

  @override
  Stream<LinkState> get states => _states.stream;
  @override
  LinkState get state => _now;
  @override
  bool get isOpen => _now == LinkState.connected;
  @override
  bool get encrypted => false;
  @override
  Future<bool> open({Duration within = TvLink.approvalWindow}) async {
    _set(LinkState.connected);
    return true;
  }

  @override
  Future<void> checkNow() async {}
  @override
  Future<void> close() async {
    _set(LinkState.idle);
    await _states.close();
  }

  void _check() {
    if (!isOpen) throw const LinkDropped('not connected');
  }

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    _check();
    return utf8.decode(await tv.run(command), allowMalformed: true);
  }

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    _check();
    if (tv.cutReads > 0 && command.contains('@@end')) {
      tv.cutReads--;
      _set(LinkState.lost);
      throw const LinkDropped();
    }
    return tv.run(command);
  }

  @override
  Future<void> push(Uint8List data, String remote) async {
    _check();
    File(tv._moved(remote))
      ..createSync(recursive: true)
      ..writeAsBytesSync(data);
  }

  @override
  Future<Uint8List> pull(String remote) async {
    _check();
    return File(tv._moved(remote)).readAsBytesSync();
  }

  @override
  Future<String> install(Uint8List apk) async {
    if (tv.installAnswer != 'Success') return tv.installAnswer;
    tv.installed = true;
    tv.version = tv.launcher.versionName;
    return 'Success';
  }
}

/// Opens links to [tv], for SetupEnvironment.openLink.
TvLink Function(String, int, AdbCrypto) linksTo(ShTv tv) =>
    (host, port, crypto) => ShLink(tv, host, port, crypto);

/// A home network with fake TVs at addresses, for SetupEnvironment.openLink and .scan. A TV lets in only who it trusts;
/// a link that may ask shows Allow there ([ShTv] counts in [asked]) and gets [allow]'s answer.
class ShNetwork {
  final at = <String, ShTv>{};
  final trusting = <ShTv>{};
  final asked = <ShTv>[];
  final opened = <String>[];
  Completer<bool> allow = Completer<bool>()..complete(true);

  /// Every link opened, so a test can cut one.
  final links = <NetLink>[];

  static const port = 5555;

  TvLink open(String host, int port, AdbCrypto crypto) {
    final l = NetLink(this, at[host] ?? ShTv(), host, port, crypto);
    links.add(l);
    return l;
  }

  Stream<FoundTv> scan() async* {
    for (final host in at.keys.toList()) {
      yield FoundTv(host: host, port: port, name: 'Android TV', by: FoundBy.networkDebugging);
    }
  }
}

class NetLink extends ShLink {
  NetLink(this.net, super.tv, super.host, super.port, super.crypto);
  final ShNetwork net;

  void drop() => _set(LinkState.lost);

  @override
  Future<bool> open({Duration within = TvLink.approvalWindow}) async {
    net.opened.add(host);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    if (!identical(net.at[host], tv)) {
      _set(LinkState.unreachable);
      return false;
    }
    if (!net.trusting.contains(tv)) {
      needsAllow = true;
      if (!mayAsk) {
        _set(LinkState.refused);
        return false;
      }
      net.asked.add(tv);
      _set(LinkState.awaitingAllow);
      if (!await net.allow.future) {
        _set(LinkState.refused);
        return false;
      }
      net.trusting.add(tv);
      needsAllow = false;
    }
    _set(LinkState.connected);
    return true;
  }
}
