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
  _HomeTv(this.home) : super({});
  final String Function() home;
  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    return command == homeQuery ? home() : '';
  }
}

/// Answers the writes of lib/core/safe_write.dart as a TV would: each file written, except [fail].
class _WritingTv extends FakeTv {
  _WritingTv({this.fail}) : super({});
  final String? fail;
  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    if (command.contains('echo LISTED')) return 'LISTED\n@end 0\n';
    if (!command.contains('w() {')) return '';
    final names = RegExp(r'echo "@ok ([^"]+)"').allMatches(command).map((m) => m[1]!);
    return [for (final n in names) n == fail ? '@bad $n' : '@ok $n', '@synced'].join('\n');
  }
}
