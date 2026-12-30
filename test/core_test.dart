import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/adb/tv_adb.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/safe_write.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/theme_choice.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/setup/setup_controller.dart' show tvSetupVersion;

const launcher = LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26);

String deviceDump({
  String home = 'com.google.android.tvlauncher/.MainActivity',
  String sdk = '30',
  String brand = 'Xiaomi',
  String launcherLine = '',
}) =>
    '''
@@props
ro.product.manufacturer=Xiaomi
ro.product.brand=$brand
ro.product.model=MiTV-MOOQ3
ro.product.device=dangal
ro.build.version.release=11
ro.build.version.sdk=$sdk
ro.build.fingerprint=Xiaomi/dangal/dangal:11/RTT2.220311.001/1234:user/release-keys
@@home
priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true
$home
@@claimants
com.google.android.tvlauncher/.MainActivity
com.android.tv.settings/.FallbackHome
@@launcher
$launcherLine
@@packages
package:com.google.android.tvlauncher
package:com.android.tv.settings
''';

class FakeTv implements TvShell {
  final commands = <String>[];
  final pushed = <String, Uint8List>{};
  final files = <String, Uint8List>{};
  final Map<String, String> answers;

  /// Byte answers for runBytes, by a part of the command, like [answers].
  final bytes = <String, Uint8List>{};
  FakeTv(this.answers);

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    for (final e in bytes.entries) {
      if (command.contains(e.key)) return e.value;
    }
    return Uint8List(0);
  }

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    for (final e in answers.entries) {
      if (command.contains(e.key)) return e.value;
    }
    // A folder listing nobody set up: the folder isn't readable, and the TV says so whole.
    if (command.contains('echo LISTED')) return '@end unreadable\n';
    return '';
  }

  @override
  Future<void> push(Uint8List data, String remote) async => pushed[remote] = data;

  @override
  Future<String> install(Uint8List apk) async => 'Success';

  @override
  Future<Uint8List> pull(String remote) async => files[remote] ?? (throw Exception('no $remote'));
}

ThemePack ruska() => ThemePack(
  ThemeManifest.fromJson(
    jsonDecode(File('assets/themes/ruska/manifest.json').readAsStringSync()) as Map<String, dynamic>,
  ),
  {
    'config.json': File('assets/themes/ruska/config.json').readAsBytesSync(),
    'wallpaper.jpg': File('assets/themes/ruska/wallpaper.jpg').readAsBytesSync(),
  },
);

void main() {
  test('the version in the log is pubspec.yaml\'s', () {
    final v = RegExp(r'^version: (\S+)\+(\d+)$', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(v[1], tvSetupVersion);
  });

  group('device profile', () {
    test('reads the model and the stock launcher', () {
      final info = DeviceInfo.parse(deviceDump());
      expect(info.displayName, 'Xiaomi MiTV-MOOQ3');
      expect(info.sdk, 30);
      expect(info.firmwareLine, 'Xiaomi/dangal/dangal:11');
      final p = DeviceProfile(info, launcher);
      expect(p.stockLauncher, 'com.google.android.tvlauncher');
      expect(p.wantsHomeKeyService, isTrue);
      expect(p.launcherOnly, isFalse);
      expect(p.canInstall, isTrue);
    });

    test('an unknown Home means launcher only', () {
      final p = DeviceProfile(DeviceInfo.parse(deviceDump(home: 'com.vendor.home/.Main')), launcher);
      expect(p.stockLauncher, isNull);
      expect(p.launcherOnly, isTrue);
      expect(p.capabilities.firstWhere((c) => c.title == 'Home button').support, Support.limited);
    });

    test('Model check says when the launcher is already installed, and which version', () {
      String line(String launcherLine) => DeviceProfile(
        DeviceInfo.parse(deviceDump(launcherLine: launcherLine)),
        launcher,
      ).capabilities.firstWhere((c) => c.title == 'Launcher').detail;
      expect(line(''), 'Can be installed.');
      expect(line('    versionName=2.6'), 'Already installed, version 2.6.');
      expect(line('    versionName=2.4'), 'Already installed, version 2.4. Setup updates it to version 2.6.');
    });

    test('Android 7 is too old', () {
      final p = DeviceProfile(DeviceInfo.parse(deviceDump(sdk: '25')), launcher);
      expect(p.canInstall, isFalse);
    });
  });

  group('what the TV says about itself', () {
    String withInputs(String inputs, {String hidden = 'null', String apps = ''}) =>
        '${deviceDump()}@@apps\n$apps\n@@time\nnull\n@@inputs\n$inputs\n@@hidden\n$hidden\n';

    test('Inputs: a passthrough input that isn\'t hidden, a Live TV app, or a source panel the theme names', () {
      const hdmi = 'com.mediatek.tvinput/.hdmi.HDMIInputService/HW5';
      expect(DeviceInfo.parse(withInputs('')).hasInputs(const {}), isFalse);
      expect(DeviceInfo.parse(withInputs(hdmi)).hasInputs(const {}), isTrue);
      final hidden = Uri.encodeComponent(hdmi);
      expect(DeviceInfo.parse(withInputs(hdmi, hidden: hidden)).hasInputs(const {}), isFalse);
      expect(DeviceInfo.parse(withInputs('', apps: 'com.mediatek.wwtv.tvcenter/.LiveTv')).hasInputs(const {}), isTrue);
      expect(
        DeviceInfo.parse(withInputs('', apps: 'com.mediatek.wwtv.tvcenter/.LiveTv'))
            .hasInputs(const {'live_tv_package': 'x.y'}),
        isFalse,
      );
      expect(DeviceInfo.parse(withInputs('')).hasInputs(const {'source_panel_service': 'a/.B'}), isTrue);
      expect(DeviceInfo.parse(deviceDump()).hasInputs(const {}), isTrue, reason: 'not asked: as the launcher, look');
      expect(DeviceInfo.command('x'), contains('dumpsys tv_input'));
    });

    test('the debugging settings to turn off are named as the TV names them', () {
      DeviceProfile p(String brand, {String manufacturer = 'Xiaomi'}) => DeviceProfile(
        DeviceInfo.parse(deviceDump(brand: brand).replaceFirst('manufacturer=Xiaomi', 'manufacturer=$manufacturer')),
        launcher,
      );
      expect(p('Xiaomi').debuggingToTurnOff(wireless: false), 'USB debugging and Network debugging');
      expect(
        p('google', manufacturer: 'Google').debuggingToTurnOff(wireless: true),
        'USB debugging and Wireless debugging',
      );
      expect(p('google', manufacturer: 'Google').debuggingToTurnOff(wireless: false), 'USB debugging');
      expect(
        p('TCL', manufacturer: 'TCL').debuggingToTurnOff(wireless: false),
        contains('Network debugging if your TV has it'),
      );
      expect(p('Amazon', manufacturer: 'Amazon').debuggingToTurnOff(wireless: false), 'ADB debugging');
    });
  });

  group('playback guard', () {
    const free = '''
@@front
  mCurrentFocus=Window{1 u0 com.google.android.tvlauncher/com.google.android.tvlauncher.MainActivity}
@@media
  Sessions Stack - have 0 sessions:
@@tvinput
  sessionStateMap:
  mCallbacks:
''';
    test('clear when the TV says nothing is on', () => expect(Playback.parse(free).block, isNull));

    test('blocks while playing or paused', () {
      final playing = free.replaceFirst(
        'have 0 sessions:',
        'have 1 sessions:\n    package=com.netflix.ninja\n      state=PlaybackState {state=3, position=1}',
      );
      expect(Playback.parse(playing).media, MediaKind.playing);
      expect(Playback.parse(playing).block, contains('playing'));
      final paused = playing.replaceFirst('state=3', 'state=2');
      expect(Playback.parse(paused).block, contains('paused'));
    });

    test('blocks while an input is showing', () {
      final hdmi = free.replaceFirst(
        'sessionStateMap:',
        'sessionStateMap:\n    inputId: com.mediatek.tvinput/.hdmi.HDMIInputService/HW5',
      );
      expect(Playback.parse(hdmi).block, contains('input'));
    });

    test('blocks when the TV says nothing at all', () => expect(Playback.parse('').block, isNotNull));

    test('a TV without the input framework has no inputs showing', () {
      final none = free.replaceFirst(RegExp(r'@@tvinput[\s\S]*'), "@@tvinput\nCan't find service: tv_input\n");
      expect(Playback.parse(none).tvSessions, 0);
      expect(Playback.parse(none).block, isNull);
    });
  });

  test('typed addresses', () {
    expect(Discovery.parseTyped('192.168.1.50')!.port, 5555);
    expect(Discovery.parseTyped(' 192.168.1.50:37123 ')!.port, 37123);
    expect(Discovery.parseTyped('192.168.1.500'), isNull);
    expect(Discovery.parseTyped('tv.local'), isNull);
  });

  test('fingerprint is MD5 of the raw key, as the TV shows it', () {
    // adb's own key on this Mac showed as B5:FD:20:... on the emulator; the format is what matters here.
    final f = keyFingerprint(Uint8List(524));
    expect(RegExp(r'^([0-9A-F]{2}:){15}[0-9A-F]{2}$').hasMatch(f), isTrue);
  });

  test('the log file survives the app, is redacted, and rolls over at its cap', () {
    final dir = Directory.systemTemp.createTempSync('tvsetup-log');
    final f = File('${dir.path}/logs/tv-setup.log');
    SetupLog(file: f).add('connected to 192.168.1.50:5555');
    final again = SetupLog(file: f, maxBytes: 300)..add('second run');
    expect(f.readAsStringSync(), contains('192.168.1.x:5555'));
    expect(f.readAsStringSync(), isNot(contains('192.168.1.50')));
    expect(again.export(appVersion: 't'), allOf(contains('192.168.1.x'), contains('second run')));
    for (var i = 0; i < 20; i++) {
      again.add('line $i with some padding to fill the file');
    }
    expect(again.olderFile!.existsSync(), isTrue);
    expect(f.lengthSync(), lessThan(400));
    dir.deleteSync(recursive: true);
  });

  test('log leaves out addresses and keys', () {
    final s = SetupLog.redact('connected to 192.168.1.50:5555 key 8B:2A:F5:35:55:C4:B5:ED:2D:0B:34:0B:AC:8E:D5:89');
    expect(s, 'connected to 192.168.1.x:5555 key [key fingerprint]');
  });

  group('themes', () {
    test('shipped themes pass the check', () {
      expect(ruska().check(), isEmpty);
    });

    test('unknown keys and files are refused', () {
      final t = ruska();
      final bad = ThemePack(t.manifest, {
        ...t.files,
        'config.json': Uint8List.fromList(utf8.encode('{"live_tv_package": "x"}')),
        '../evil.sh': Uint8List(1),
      });
      final problems = bad.check();
      expect(problems.any((p) => p.contains('live_tv_package')), isTrue);
      expect(problems.any((p) => p.contains('evil')), isTrue);
    });

    test('delta sends only what changed and never deletes the launcher\'s own files', () {
      final t = ruska();
      final sums = t.sums;
      final remote = {
        'config.json': sums['config.json']!,
        'wallpaper.jpg': 'old',
        'wallpaper.png': 'x',
        'theme_revision': 'x',
        'memory_care.json': 'x',
        'logos/netflix.png': 'x',
      };
      final p = Installer.themePlan(t, remote);
      expect(p.send, ['wallpaper.jpg']);
      expect(p.delete, unorderedEquals(['wallpaper.png', 'logos/netflix.png']));
      expect(Installer.themePlan(t, null).send.length, 2);
    });
  });

  group('the new launcher next to com.gathin.tvhome', () {
    const tvhome = LauncherInfo.current;
    String dumpWithOldLauncherHome() => deviceDump(home: 'com.gathin.tvhome/com.gathin.tvhome.MainActivity')
        .replaceFirst(
          'package:com.google.android.tvlauncher',
          'package:com.google.android.tvlauncher\npackage:com.gathin.tvhome',
        );
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('tvsetup-two'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('components use the full class name, which the app ID no longer matches', () {
      expect(tvhome.component, 'io.github.sanskar_singh111.tvhome/com.gathin.tvhome.MainActivity');
      expect(
        tvhome.componentOf('HomeKeyService'),
        'io.github.sanskar_singh111.tvhome/com.gathin.tvhome.HomeKeyService',
      );
      expect(tvhome.themeUri, 'content://io.github.sanskar_singh111.tvhome.theme');
    });

    test('Home on the old launcher: it is kept, and the new one can still become Home', () {
      final p = DeviceProfile(DeviceInfo.parse(dumpWithOldLauncherHome()), tvhome);
      expect(p.previousLauncher, 'com.gathin.tvhome');
      expect(p.stockLauncher, isNull);
      expect(p.launcherOnly, isFalse);
      expect(p.capabilities.firstWhere((c) => c.title == 'Home button').detail, contains('stays on the TV'));
    });

    test('taking Home switches nothing off, and only quiets the old launcher\'s helpers', () async {
      final tv = FakeTv({
        homeQuery: 'io.github.sanskar_singh111.tvhome/com.gathin.tvhome.MainActivity',
        'settings get secure enabled_accessibility_services':
            'com.gathin.tvhome/com.gathin.tvhome.HomeKeyService:com.example.reader/.Service',
      });
      final i = Installer(
        tv: tv,
        profile: DeviceProfile(DeviceInfo.parse(dumpWithOldLauncherHome()), tvhome),
        launcher: tvhome,
        apk: Uint8List(1),
        theme: ruska(),
        backupFolder: tmp,
        log: SetupLog(),
      );
      await i.takeHome();
      expect(tv.commands.where((c) => c.contains('pm disable')), isEmpty);
      expect(tv.commands.where((c) => c.contains('uninstall')), isEmpty);
      expect(tv.commands, contains('settings put secure enabled_accessibility_services com.example.reader/.Service'));
      expect(
        tv.commands,
        contains(
          'cmd package set-home-activity --user 0 io.github.sanskar_singh111.tvhome/com.gathin.tvhome.MainActivity',
        ),
      );
    });

    test('Undo makes the old launcher Home again', () {
      final b = Backup(
        tvId: 'x',
        takenAt: DateTime.now(),
        homeComponent: 'com.gathin.tvhome/com.gathin.tvhome.MainActivity',
        stockLauncher: null,
        stockEnabled: true,
        a11yServices: 'null',
        a11yEnabled: '0',
        scales: const {},
        launcherVersionBefore: null,
      );
      expect(Installer.previousHomeOf(b), 'com.gathin.tvhome/com.gathin.tvhome.MainActivity');
      final i = Installer(
        tv: FakeTv({}),
        profile: DeviceProfile(DeviceInfo.parse(dumpWithOldLauncherHome()), tvhome),
        launcher: tvhome,
        apk: Uint8List(1),
        theme: ruska(),
        backupFolder: tmp,
        log: SetupLog(),
      );
      expect(i.undoPlan(b, removeLauncher: true).first, contains('current launcher Home again'));
    });

    test('keeping the theme plans a copy from the old launcher', () {
      final i = Installer(
        tv: FakeTv({}),
        profile: DeviceProfile(DeviceInfo.parse(dumpWithOldLauncherHome()), tvhome),
        launcher: tvhome,
        apk: Uint8List(1),
        theme: null,
        backupFolder: tmp,
        log: SetupLog(),
      );
      final ids = i
          .plan(
            remoteSums: const {},
            keeping: const ExistingPictures(count: 281, kinds: ['logos'], fromLauncher: 'com.gathin.tvhome'),
          )
          .map((c) => c.id);
      expect(ids, containsAllInOrder(['home', 'copytheme']));
      expect(ids, isNot(contains('theme')));
    });

    test('an old launcher\'s theme that can\'t be read isn\'t asked about', () {
      expect(ExistingPictures.from(null, const [], fromLauncher: 'com.gathin.tvhome').worthAsking, isFalse);
    });
  });

  group('installer', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('tvsetup'));
    tearDown(() => tmp.deleteSync(recursive: true));

    Installer make(FakeTv tv, {String home = 'com.google.android.tvlauncher/.MainActivity'}) => Installer(
      tv: tv,
      profile: DeviceProfile(DeviceInfo.parse(deviceDump(home: home)), launcher),
      launcher: launcher,
      apk: Uint8List(4),
      theme: ruska(),
      backupFolder: tmp,
      log: SetupLog(),
    );

    test('plan lists every change in order', () {
      final ids = make(FakeTv({})).plan().map((c) => c.id).toList();
      expect(ids, ['backup', 'install', 'grants', 'home', 'homekey', 'theme', 'check']);
    });

    test('theme files are written checked and renamed, and a file the TV didn\'t write stops the step', () async {
      final tv = _WritingTv(fail: 'wallpaper.jpg');
      await expectLater(make(tv).applyTheme(ruska()), throwsA(isA<StepFailed>()));
      final writes = tv.commands.where((c) => c.contains('w() {')).toList();
      expect(writes, isNotEmpty);
      expect(writes.every((c) => c.contains(SafeWrite.suffix) && c.trim().endsWith('echo "@synced"')), isTrue);
      expect(tv.commands.where((c) => c.contains('rm -f ${launcher.themeDir}/')), isEmpty, reason: 'no bare rm');
      expect(tv.commands.where((c) => c.contains('am force-stop')), isEmpty, reason: 'the launcher is not restarted');
    });

    test('Put on TV writes every other file first and config.json last, and deletes only after it', () async {
      // A theme with a font, a wallpaper and a screensaver photo besides config.json, as the editor's pages send.
      final base = ruska();
      final font = File('assets/fonts/Outfit.ttf').readAsBytesSync();
      final config = Map<String, dynamic>.from(base.config)
        ..['fonts'] = {
          'clock': {'file': 'fonts/outfit.ttf'},
        }
        ..['screensaver'] = 'slideshow';
      final t = ThemePack(base.manifest, {
        'config.json': Uint8List.fromList(utf8.encode(jsonEncode(config))),
        'fonts/outfit.ttf': font,
        'wallpaper.jpg': base.files['wallpaper.jpg']!,
        'screensaver/photo.jpg': base.files['wallpaper.jpg']!,
      });
      // config.json first in the map, so the order can't come from the map by chance.
      expect(t.files.keys.first, 'config.json');
      final tv = _WritingTv(listing: {'config.json': '0' * 32, 'screensaver/old.jpg': '1' * 32});
      await make(tv).applyTheme(t);

      // What goes up to the stage: config.json last.
      final pushed = tv.pushOrder.map((r) => r.substring(Installer.sendStage.length + 1)).toList();
      expect(pushed.last, 'theme_revision');
      expect(pushed.where((n) => n != 'theme_revision').last, 'config.json');

      // What takes its place in the launcher's folder: one write script per batch, config.json the last file of all.
      final written = [
        for (final c in tv.commands.where((c) => c.contains('w() {')))
          ...RegExp(r'echo "@ok ([^"]+)"').allMatches(c).map((m) => m[1]!),
      ];
      // The first file is written once alone to learn how this TV takes files: never config.json.
      expect(written.first, isNot('config.json'));
      expect(written.where((n) => n == 'config.json'), hasLength(1));
      expect(written.last, 'config.json');
      final once = written.toSet().toList();
      expect(once, hasLength(5));
      expect(once.sublist(0, 3), unorderedEquals(['fonts/outfit.ttf', 'wallpaper.jpg', 'screensaver/photo.jpg']));
      expect(once[3], 'theme_revision');

      // A file the new config no longer names is removed only after config.json is in place.
      final configWrite = tv.commands.lastIndexWhere((c) => c.contains('echo "@ok config.json"'));
      final delete = tv.commands.indexWhere((c) => c.contains("rm -f 'screensaver/old.jpg'"));
      expect(delete, greaterThan(configWrite));
    });

    test('config.json is last even in batches and on TVs that write through the provider', () {
      final names = [
        'config.json',
        for (var i = 0; i < 230; i++) 'wallpapers/w$i.jpg',
        'theme_revision',
        'fonts/own-0123456789ab.ttf',
      ];
      final order = Installer.writeOrder(names);
      expect(order, hasLength(names.length));
      expect(order.last, 'config.json');
      expect(order[order.length - 2], 'theme_revision');
      expect(order.first, 'wallpapers/w0.jpg');
      expect(Installer.writeOrder(['config.json']), ['config.json']);
      expect(Installer.writeOrder(['wallpaper.jpg']), ['wallpaper.jpg']);
    });

    test('Undo puts the saved files back before the saved config.json', () async {
      final tv = _WritingTv(listing: {'config.json': '0' * 32, 'wallpaper.jpg': '1' * 32});
      final saved = {'config.json': '2' * 32, 'wallpaper.jpg': '3' * 32, 'fonts/outfit.ttf': '4' * 32};
      tv.keptListing = saved;
      await expectLater(make(tv).restoreTheme(saved), throwsA(isA<StepFailed>()));
      final written = [
        for (final c in tv.commands.where((c) => c.contains('w() {')))
          ...RegExp(r'echo "@ok ([^"]+)"').allMatches(c).map((m) => m[1]!),
      ];
      expect(written.last, 'config.json');
      expect(written.toSet(), hasLength(3));
    });

    test('an own font the TV\'s theme uses stays when Put on TV didn\'t choose that place', () async {
      final font = File('assets/fonts/Outfit.ttf').readAsBytesSync();
      final sum = md5.convert(font).toString();
      final path = 'fonts/own-${sum.substring(0, 12)}.ttf';
      final entry = {
        'file': path,
        'axes': {'wght': 600},
      };
      final tvConfig = jsonEncode({
        ...ruska().config,
        'fonts': {'clock': entry},
      });
      Future<(_WritingTv, Map<String, Object?>)> put(Set<String> keep) async {
        final tv = _WritingTv(
          listing: {'config.json': md5.convert(utf8.encode(tvConfig)).toString(), path: sum},
          config: tvConfig,
        );
        final kept = await make(tv).applyTheme(ruska(), keepOwnFontsIn: keep);
        return (tv, kept);
      }

      final (tv, kept) = await put({'clock', 'line', 'labels', 'taglines'});
      expect(kept, {'clock': entry});
      final sent = jsonDecode(utf8.decode(tv.pushed['${Installer.sendStage}/config.json']!)) as Map<String, dynamic>;
      expect(sent['fonts'], {'clock': entry}, reason: 'the place as the TV has it');
      expect(tv.pushed.keys.where((k) => k.contains('fonts/')), isEmpty, reason: 'the font isn\'t sent');
      expect(tv.commands.where((c) => c.contains("rm -f '") && c.contains(path)), isEmpty, reason: 'nor deleted');
      expect(tv.listing[path], sum);

      // A place the person chose a font for: the font no config names is removed, as before.
      final (tv2, kept2) = await put(const {});
      expect(kept2, isEmpty);
      expect(tv2.listing.containsKey(path), isFalse);
    });

    test('the first backup wins', () async {
      final tv = FakeTv({'enabled_accessibility_services': '@@a11y\nnull\n@@a11yon\n0\n'});
      final i = make(tv);
      final first = await i.backup();
      expect(first.stockLauncher, 'com.google.android.tvlauncher');
      expect(first.stockEnabled, isTrue);
      expect(tv.pushed.keys.single, '${Backup.remotePath}.new');
      final second = await i.backup();
      expect(second.takenAt.isAtSameMomentAs(first.takenAt), isTrue);
    });

    test('Home is ours before the stock launcher is switched off', () async {
      final tv = FakeTv({homeQuery: 'com.gathin.tvhome/.MainActivity'});
      await make(tv).takeHome();
      final setHome = tv.commands.indexWhere((c) => c.contains('set-home-activity'));
      final disable = tv.commands.indexWhere((c) => c.contains('pm disable-user'));
      expect(setHome, lessThan(disable));
    });

    test(
      'switching the stock Home off, and back on if Home lands elsewhere, is one command that a cut can\'t stop',
      () async {
        final tv = FakeTv({homeQuery: 'com.gathin.tvhome/.MainActivity'});
        await make(tv).takeHome();
        final off = tv.commands.where((c) => c.contains('pm disable-user')).toList();
        expect(off, hasLength(1));
        expect(off.single, startsWith("trap '' HUP PIPE; "));
        // The way back is in the same command, and nothing is printed before the end (a closed pipe can't stop it).
        expect(off.single, contains('pm enable --user 0 com.google.android.tvlauncher'));
        expect(off.single, contains('>/dev/null 2>&1; h='));
      },
    );

    test('a stock launcher that outranks a chosen Home is switched off, checked, and kept off only for ours', () async {
      // Android TV's tvlauncher (priority 2): Home stays with it after set-home-activity, until it is switched off.
      final tv = _HomeTv(() => 'com.google.android.tvlauncher/.MainActivity', uncut: 'com.gathin.tvhome/.MainActivity');
      await make(tv).takeHome();
      expect(
        tv.commands.where((c) => c.contains('pm disable-user --user 0 com.google.android.tvlauncher')),
        hasLength(1),
      );

      // Something else outranking it: nothing is switched off.
      final other = _HomeTv(() => 'com.example.home/.Main');
      await expectLater(make(other).takeHome(), throwsA(isA<StepFailed>()));
      expect(other.commands.where((c) => c.contains('pm disable')), isEmpty);

      // Still the stock launcher once it is off (or anything but ours): it is turned back on.
      final stuck = _HomeTv(
        () => 'com.google.android.tvlauncher/.MainActivity',
        uncut: '@gave-back\nandroid/.Fallback',
      );
      await expectLater(make(stuck).takeHome(), throwsA(isA<StepFailed>()));
      expect(stuck.commands.any((c) => c.contains('pm enable --user 0 com.google.android.tvlauncher')), isTrue);
    });

    test('Home is given back when it lands somewhere else', () async {
      var calls = 0;
      final tv = _HomeTv(
        () => ++calls == 1 ? 'com.gathin.tvhome/.MainActivity' : 'com.google.android.tungsten.setupwraith/.Recovery',
      );
      await expectLater(make(tv).takeHome(), throwsA(isA<StepFailed>()));
      expect(tv.commands.any((c) => c.contains('pm enable --user 0 com.google.android.tvlauncher')), isTrue);
    });

    test('a launcher that was already there gets its theme saved first, checked file by file', () async {
      final config = Uint8List.fromList(utf8.encode('{"columns": 5}'));
      final logo = Uint8List.fromList(List.generate(300, (i) => i % 256));
      String sum(Uint8List b) => md5.convert(b).toString();
      final tv = FakeTv({
        'echo LISTED':
            'LISTED\n${sum(config)}  ./config.json\n${sum(logo)}  ./logos/a.png\n0123456789abcdef0123456789abcdef  ./memory_care.json\n@end 3\n',
        'enabled_accessibility_services': '@@a11y\nnull\n@@a11yon\n0\n',
      });
      tv.files['${Backup.themeRemoteDir}/config.json'] = config;
      tv.files['${Backup.themeRemoteDir}/logos/a.png'] = logo;
      final i = Installer(
        tv: tv,
        profile: DeviceProfile(DeviceInfo.parse(deviceDump(launcherLine: '    versionName=2.5')), launcher),
        launcher: launcher,
        apk: Uint8List(4),
        theme: ruska(),
        backupFolder: tmp,
        log: SetupLog(),
      );
      final b = await i.backup();
      expect(b.launcherVersionBefore, '2.5');
      expect(b.themeFiles!.keys, unorderedEquals(['config.json', 'logos/a.png']), reason: 'launcher state stays out');
      final saved = tmp.listSync().whereType<Directory>().single;
      expect(File('${saved.path}/logos/a.png').readAsBytesSync(), logo);
      expect(i.undoPlan(b, removeLauncher: true), contains(contains('2 files, each checked')));

      // A copy that doesn't match the TV's checksum is never saved as the original.
      tmp.listSync().forEach((e) => e.deleteSync(recursive: true));
      tv.files['${Backup.themeRemoteDir}/logos/a.png'] = Uint8List(3);
      await expectLater(i.backup(), throwsA(isA<StepFailed>()));
      expect(tmp.listSync().whereType<File>(), isEmpty, reason: 'no record without its theme files');
    });

    test('Undo says plainly when the theme could not be saved', () {
      final b = Backup.fromJson({
        ...Backup(
          tvId: 'x',
          takenAt: DateTime.now(),
          homeComponent: 'com.gathin.tvhome/.MainActivity',
          stockLauncher: null,
          stockEnabled: true,
          a11yServices: 'null',
          a11yEnabled: '0',
          scales: const {},
          launcherVersionBefore: '2.5',
          themeReadable: false,
        ).toJson(),
      });
      final lines = make(FakeTv({})).undoPlan(b, removeLauncher: true);
      expect(lines.join(' '), contains('can\'t be put back'));
      expect(lines.join(' '), isNot(contains('Remove the launcher')));
    });

    test('Undo lists the accessibility and 12/24-hour restores only when the TV has them changed', () async {
      final b = Backup(
        tvId: 'x',
        takenAt: DateTime.now(),
        homeComponent: 'com.google.android.tvlauncher/.MainActivity',
        stockLauncher: 'com.google.android.tvlauncher',
        stockEnabled: true,
        a11yServices: 'null',
        a11yEnabled: '0',
        scales: const {},
        launcherVersionBefore: null,
        timeFormat: 'null',
      );
      String plan(String a11y, String on, String time) =>
          make(FakeTv({}))
              .undoPlan(b, removeLauncher: true, now: (a11yServices: a11y, a11yEnabled: on, timeFormat: time))
              .join(' ');
      final same = plan('null', '0', 'null');
      expect(same, isNot(contains('accessibility')));
      expect(same, isNot(contains('12 or 24-hour')));
      expect(same, contains('Remove the launcher'), reason: 'the rest of the plan stays');
      expect(plan('', '0', ''), same, reason: 'null and empty are the same setting');
      expect(
        plan('null', '0', '24'),
        allOf(contains('12 or 24-hour setting back as it was'), isNot(contains('accessibility'))),
      );
      final helper = plan('io.github.x/.HomeKeyService', '1', 'null');
      expect(helper, allOf(contains('accessibility settings back'), isNot(contains('12 or 24-hour'))));
      expect(plan('io.github.x/.HomeKeyService', '1', '12'), contains('accessibility settings and the clock'));
      expect(
        make(FakeTv({})).undoPlan(b, removeLauncher: true).join(' '),
        contains('accessibility settings and the clock'),
        reason: 'when the TV could not be read, everything that may be put back is listed',
      );
      final tv = FakeTv({'enabled_accessibility_services': '@@a11y\nnull\n@@a11yon\n0\n@@time\n24\n'});
      final now = await make(tv).settingsNow();
      expect(now, (a11yServices: 'null', a11yEnabled: '0', timeFormat: '24'));
    });

    test('a launcher that never made its theme folder: Undo says there is nothing to put back', () async {
      final tv = FakeTv({'echo MISSING': 'MISSING', 'enabled_accessibility_services': '@@a11y\nnull\n@@a11yon\n0\n'});
      final i = Installer(
        tv: tv,
        profile: DeviceProfile(DeviceInfo.parse(deviceDump(launcherLine: '    versionName=2.6')), launcher),
        launcher: launcher,
        apk: Uint8List(4),
        theme: ruska(),
        backupFolder: tmp,
        log: SetupLog(),
      );
      final b = Backup.fromJson((await i.backup()).toJson());
      expect(b.themeMissing, isTrue);
      final lines = i.undoPlan(b, removeLauncher: true).join(' ');
      expect(lines, contains('This launcher hasn\'t saved a theme yet, so there\'s nothing to put back.'));
      expect(lines, isNot(contains('can\'t be put back')));
    });

    test('nothing changes while something is playing', () async {
      final tv = FakeTv({
        'dumpsys window displays': '@@front\n mCurrentFocus=Window{1 u0 com.netflix.ninja/.Main}\n@@media\nSessions Stack\n package=com.netflix.ninja\n state=PlaybackState {state=3}\n@@tvinput\nsessionStateMap:\n',
      });
      await expectLater(make(tv).runStep('install'), throwsA(isA<StepFailed>()));
      expect(tv.commands.where((c) => c.contains('am start')), isEmpty);
    });

    group('the clock\'s 12 or 24-hour setting', () {
      const free =
          '@@front\n  mCurrentFocus=Window{1 u0 com.google.android.tvlauncher/com.google.android.tvlauncher.MainActivity}\n'
          '@@media\n  Sessions Stack - have 0 sessions:\n@@tvinput\n  sessionStateMap:\n  mCallbacks:\n';

      test(
        'the backup records it, and a record from before keeps saying nothing until the app first changes it',
        () async {
          final tv = FakeTv({'enabled_accessibility_services': '@@a11y\nnull\n@@a11yon\n0\n@@time\n12\n'});
          final b = await make(tv).backup();
          expect(b.timeFormat, '12');
          expect(Backup.fromJson(b.toJson()).timeFormat, '12');
          expect(Backup.timeFormatValue('null\n'), 'null');
          expect(Backup.timeFormatValue('24'), '24');
          expect(Backup.timeFormatValue('weird'), 'null');

          final old = Backup.fromJson(b.toJson()..remove('time_12_24'));
          expect(old.timeFormat, isNull);
          expect(make(tv).undoPlan(old, removeLauncher: true).join(' '), isNot(contains('12 or 24-hour')));
          final amendTv = FakeTv({'settings get system time_12_24': '24\n'});
          final amended = await make(amendTv).rememberTimeFormat(old);
          expect(amended.timeFormat, '24');
          expect(amendTv.pushed.keys.single, '${Backup.remotePath}.new');
          expect(amendTv.commands.last, contains('mv -f ${Backup.remotePath}.new ${Backup.remotePath}'));
          // Once recorded it's never replaced: the TV's value now is not how it was.
          final again = FakeTv({'settings get system time_12_24': '12\n'});
          expect((await make(again).rememberTimeFormat(amended)).timeFormat, '24');
          expect(again.commands, isEmpty);
          expect(make(tv).undoPlan(amended, removeLauncher: true).join(' '), contains('12 or 24-hour setting back'));
        },
      );

      test('setting it reads it back, and says so when the TV didn\'t take it', () async {
        final ok = FakeTv({'settings put system time_12_24 24': '24\n'});
        await make(ok).setTimeFormat(use24h: true);
        expect(ok.commands.single, 'settings put system time_12_24 24; settings get system time_12_24');
        final refused = FakeTv({'settings put system time_12_24 12': 'null\n'});
        await expectLater(make(refused).setTimeFormat(use24h: false), throwsA(isA<StepFailed>()));
      });

      test('Undo everything puts it back, or deletes it when the TV never had it set', () async {
        for (final (was, command) in [
          ('24', 'settings put system time_12_24 24'),
          ('null', 'settings delete system time_12_24'),
        ]) {
          final tv = FakeTv({
            '@@notes': '@@notes\nnull\n@@end\n',
            'enabled_accessibility_services': '@@a11y\nnull\n@@a11yon\n0\n@@time\n$was\n',
            'dumpsys window displays': free,
          });
          final i = make(tv);
          await i.backup();
          await i.undoEverything(removeLauncher: true);
          expect(tv.commands.where((c) => c.contains('time_12_24')).last, contains(command));
        }
      });

      test('the TV\'s setting is read with the model check', () {
        expect(DeviceInfo.timeFormatOf('24'), '24');
        expect(DeviceInfo.timeFormatOf(' 12\n'), '12');
        expect(DeviceInfo.timeFormatOf('null'), isNull);
        expect(DeviceInfo.timeFormatOf(null), isNull);
        expect(DeviceInfo.parse('${deviceDump()}@@time\n24\n').timeFormat, '24');
      });
    });

    group('the screensaver preview', () {
      String front(String pkg) =>
          '@@front\n  mCurrentFocus=Window{1 u0 $pkg/$pkg.MainActivity}\n@@media\n  Sessions Stack - have 0 sessions:\n'
          '@@tvinput\n  sessionStateMap:\n  mCallbacks:\n';

      test('shows the idle screen with the launcher\'s own action', () async {
        final tv = FakeTv({});
        await make(tv).showIdleNow();
        expect(tv.commands.single, 'am start -n ${launcher.component} -a ${Installer.idleNowAction} 2>&1');
        final broken = FakeTv({'am start': 'Error: Activity not started'});
        await expectLater(make(broken).showIdleNow(), throwsA(isA<StepFailed>()));
      });

      test('ends with a key Home ignores, only while the launcher is in front', () async {
        final home = FakeTv({'dumpsys window displays': front(launcher.package)});
        await make(home).endIdlePreview();
        expect(home.commands.last, 'input keyevent ${Installer.quietKey}');
        final app = FakeTv({'dumpsys window displays': front('com.netflix.ninja')});
        await make(app).endIdlePreview();
        expect(app.commands.where((c) => c.startsWith('input keyevent')), isEmpty);
      });
    });

    test('a spare remote button for the screensaver only where one is known', () {
      final mooq3 = DeviceProfile(DeviceInfo.parse(deviceDump()), launcher);
      expect(mooq3.idleButton, (name: 'PatchWall button', scancode: 580));
      final otherModel = DeviceProfile(
        DeviceInfo.parse(deviceDump().replaceFirst('MiTV-MOOQ3', 'MiTV-AYFR0')),
        launcher,
      );
      expect(otherModel.idleButton, isNull);
      final notHome = DeviceProfile(DeviceInfo.parse(deviceDump(home: 'com.vendor.home/.Main')), launcher);
      expect(notHome.idleButton, isNull, reason: 'the launcher isn\'t Home, so its helper doesn\'t run');
    });
  });
}

class _HomeTv extends FakeTv {
  _HomeTv(this.home, {this.uncut = ''}) : super({});
  final String Function() home;

  /// What the one command that switches the stock launcher off prints (its last line is where Home landed).
  final String uncut;
  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    if (command.contains('pm disable-user')) return uncut;
    return command == homeQuery ? home() : '';
  }
}

/// Answers the writes of lib/core/safe_write.dart as a TV would: each file written, except [fail].
class _WritingTv extends FakeTv {
  _WritingTv({this.fail, Map<String, String> listing = const {}, this.config}) : listing = {...listing}, super({});
  final String? fail;

  /// The TV's config.json, as `cat` gives it.
  final String? config;

  /// What the launcher's folder holds, by name and MD5: written files land in it and deleted ones leave it.
  final Map<String, String> listing;

  /// What the Undo copy on the TV holds.
  Map<String, String> keptListing = const {};

  final pushOrder = <String>[];

  @override
  Future<void> push(Uint8List data, String remote) async {
    pushOrder.add(remote);
    await super.push(data, remote);
  }

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    if (command.contains('echo LISTED')) {
      final l = command.contains(Backup.themeRemoteDir) ? keptListing : listing;
      return 'LISTED\n${[for (final e in l.entries) '${e.value}  ./${e.key}'].join('\n')}\n@end ${l.length}\n';
    }
    if (command.startsWith('cat ') && command.contains('config.json')) return config ?? '';
    if (command.contains("rm -f '")) {
      for (final m in RegExp(r"'([^']+)'").allMatches(command)) {
        listing.remove(m[1]);
      }
    }
    if (!command.contains('w() {')) return '';
    for (final m in RegExp(r"if [wp] '[^']+' '([^']+)' ([0-9a-f]{32});").allMatches(command)) {
      if (m[1] != fail) listing[m[1]!] = m[2]!;
    }
    final names = RegExp(r'echo "@ok ([^"]+)"').allMatches(command).map((m) => m[1]!);
    return [for (final n in names) n == fail ? '@bad $n' : '@ok $n', '@synced'].join('\n');
  }
}
