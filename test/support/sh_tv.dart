// A fake TV whose folders are real: the app's own commands run in this computer's sh with the TV's folders moved into
// a temporary one, so what's listed, read, written, copied, checked and deleted is what the commands really do. am, pm,
// cmd, settings and the launcher's provider are stand-ins, and wc prints bare numbers as the TV's does. Never a real TV.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_adb/adb_crypto.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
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
wc() { command wc "\$@" | tr -d ' '; }
sync() { :; }
sleep() { :; }
input() { :; }
settings() { f="\$R/set-\$3"; case "\$1" in
  get) if [ -f "\$f" ]; then cat "\$f"; else echo null; fi ;;
  put) echo "\$4" > "\$f" ;;
  delete) rm -f "\$f" ;;
esac; }
dumpsys() { echo "  mCurrentFocus=Window{1 u0 \$(cat "\$R/home")}"; }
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
      return _bytes(deviceDump(home: home, launcherLine: installed ? '    versionName=${launcher.versionName}' : ''));
    }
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
    tv.installed = true;
    return 'Success';
  }
}

/// Opens links to [tv], for SetupEnvironment.openLink.
TvLink Function(String, int, AdbCrypto) linksTo(ShTv tv) =>
    (host, port, crypto) => ShLink(tv, host, port, crypto);
