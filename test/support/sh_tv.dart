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

  /// Makes this a Xiaomi TV's picture: each mode's colour temperature now, "User" (0) and every preset neutral but Warm
  /// (3), and [mode] showing. Also a launcher whose provider takes files, as a real one's does.
  void pictures(Map<int, int> temps, {required int mode}) {
    final d = Directory('${root.path}/pic')..createSync();
    void put(String name, Object v) => File('${d.path}/$name').writeAsStringSync('$v\n');
    for (final e in temps.entries) {
      put('${e.key}.temp', e.value);
      for (var t = 0; t < 4; t++) {
        final g = t == 3
            ? [1024, 977, 816]
            : t == 0
            ? [1024, 1010, 1100]
            : [1024, 1024, 1024];
        for (final (i, k) in ['red', 'green', 'blue'].indexed) {
          put('${e.key}.$t.picture_${k}_gain', g[i]);
        }
      }
    }
    put('mode', mode);
    File('${root.path}/provider').writeAsStringSync('1');
    folder(launcher.package).createSync(recursive: true);
  }

  /// Every picture mode as the TV keeps it, to compare before and after.
  Map<String, String> get picture => {
    for (final f in Directory('${root.path}/pic').listSync().whereType<File>())
      if (!f.path.endsWith('/writes') && !f.path.endsWith('/mode')) f.path.split('/').last: f.readAsStringSync().trim(),
  };

  /// What was written to the picture settings: "mode setting value", in order.
  List<String> get pictureWrites {
    final f = File('${root.path}/pic/writes');
    return f.existsSync() ? f.readAsLinesSync() : const [];
  }

  void showMode(int mode) => File('${root.path}/pic/mode').writeAsStringSync('$mode\n');

  /// A setting, by its key alone.
  String? setting(String key) {
    final f = File('${root.path}/set-$key');
    return f.existsSync() ? f.readAsStringSync().trim() : null;
  }

  set layers(String v) => File('${root.path}/layers').writeAsStringSync(v);

  /// What the launcher leaves when Night light has warmed [mode] to [blue], and notes first (NightColours.open, move).
  void warm(int mode, {int blue = 600}) {
    String at(String name) => File('${root.path}/pic/$mode.$name').readAsStringSync().trim();
    void put(String name, Object v) => File('${root.path}/pic/$mode.$name').writeAsStringSync('$v\n');
    final t = at('temp');
    List<String> gains(String t) => [
      for (final k in ['red', 'green', 'blue']) at('$t.picture_${k}_gain'),
    ];
    final was = gains(t), key = File('${root.path}/set-tvsetup_night_light');
    final before = key.existsSync() ? key.readAsStringSync().trim() : 'v1';
    key.writeAsStringSync('$before|$mode:$t,${was.join(',')}:${gains('0').join(',')}:0\n');
    put('temp', 0);
    put('0.picture_red_gain', was[0]);
    put('0.picture_green_gain', was[1]);
    put('0.picture_blue_gain', blue);
  }

  set running(bool v) => v
      ? File('${root.path}/running').writeAsStringSync('1')
      : File('${root.path}/running').existsSync()
      ? File('${root.path}/running').deleteSync()
      : null;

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
pic() { M=\$(cat "\$R/pic/mode"); T=\$(cat "\$R/pic/\$M.temp"); case "\$1" in
  get) case "\$2" in picture_mode) echo "\$M" ;; picture_color_temperature) echo "\$T" ;; *) cat "\$R/pic/\$M.\$T.\$2" ;; esac ;;
  put) echo "\$M \$2 \$3" >> "\$R/pic/writes"; case "\$2" in picture_mode) echo "\$3" > "\$R/pic/mode" ;;
    picture_color_temperature) echo "\$3" > "\$R/pic/\$M.temp" ;; *) echo "\$3" > "\$R/pic/\$M.\$T.\$2" ;; esac ;;
esac; }
settings() { case "\$3" in picture_*) if [ -d "\$R/pic" ]; then pic "\$1" "\$3" "\$4"; return; fi ;; esac
  f="\$R/set-\$3"; case "\$1" in
  get) if [ -f "\$f" ]; then cat "\$f"; else echo null; fi ;;
  put) echo "\$4" > "\$f" ;;
  delete) rm -f "\$f" ;;
esac; }
pidof() { [ -f "\$R/running" ] && echo 4242; }
dumpsys() { case "\$*" in
  *SurfaceFlinger) cat "\$R/layers" 2>/dev/null || echo "  dataspace=V0_SRGB (142671872)"; return ;;
  *" tv_input") echo "  sessionStateMap: ITvInputSession"; echo "  mCallbacks:"; return ;;
esac
[ "\$1" = package ] && [ -f "\$R/installed" ] && { echo "    versionName=$version"; cat "\$R/granted" 2>/dev/null; }; echo "  mCurrentFocus=Window{1 u0 \$(cat "\$R/home")}"; }
# A force stop takes the app's accessibility services off the list, as Android does.
am() { case "\$*" in force-stop*) rm -f "\$R/running"; l="\$R/set-enabled_accessibility_services"
    [ -f "\$l" ] && { k=\$(tr ':' '\\n' < "\$l" | grep -v "^\$2/" | paste -sd: -); echo "\$k" > "\$l"; } ;; *start*) [ -f "\$R/installed" ] && touch "\$R/running" ;; esac
  case "\$*" in *-W*) echo "Status: ok" ;; esac; }
pm() { case "\$1" in uninstall) rm -rf "\$R/installed" "\$R/running" "\$R/granted" "\$R/data/\$2"; echo Success ;;
  grant) echo "      \$3: granted=true" >> "\$R/granted" ;;
  revoke) [ -f "\$R/granted" ] && grep -v "\$3:" "\$R/granted" > "\$R/granted.new"; mv "\$R/granted.new" "\$R/granted" ;; esac 2>/dev/null; }
cmd() { case "\$*" in
  *resolve-activity*) cat "\$R/home" ;;
  *set-home-activity*) for a in "\$@"; do :; done; echo "\$a" > "\$R/home" ;;
esac; }
content() { u=\$(echo "\$*" | sed -n 's|.*--uri content://\\([^ ]*\\)\\.theme/\\([^ ]*\\).*|\\1/files/\\2|p')
  case "\$1" in read) cat "\$R/data/\$u" ;; delete) rm -f "\$R/data/\$u" ;; write) [ -f "\$R/provider" ] || return 1; cat > "\$R/data/\$u" ;; esac; }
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
