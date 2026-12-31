// Night light from the app's side (launcher 2.13): what it writes, how it reads the launcher's notes, and that the
// colours always come back exactly: by Undo everything, and by itself when the launcher was removed, switched off or
// stopped with the picture warm. The app's real commands run on a fake TV with a picture like a Xiaomi's
// (support/sh_tv.dart). The launcher's half has its own tests (NightColoursTest and tool/emulator_night_light.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_adb/adb_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/night_light.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/weather_places.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/night_page.dart' show nightWords;
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/sh_tv.dart';

const launcher = LauncherInfo(
  package: 'io.github.sanskar_singh111.tvhome',
  versionName: '2.13',
  minSdk: 26,
  activity: 'com.gathin.tvhome.MainActivity',
);
const helper = 'io.github.sanskar_singh111.tvhome/com.gathin.tvhome.NightLightService';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Installer.nightOffWait = const Duration(milliseconds: 10);

  group('settings', () {
    test('go to the launcher as it reads them, and come back the same', () {
      const s = NightSettings(
        schedule: NightSchedule.custom,
        from: 1290,
        to: 390,
        warmth: 560,
        manualAt: 1767100000000,
      );
      expect(NightSettings.parse(jsonEncode(s.toJson())), s);
      final placed = const NightSettings(schedule: NightSchedule.sun).at('Pune, India', 18.51957, 73.85535);
      expect(placed.toJson(), {
        'schedule': 'sun',
        'from': 1320,
        'to': 420,
        'warmth': 600,
        'city': 'Pune, India',
        'lat': 18.52,
        'lon': 73.86,
      });
    });

    test('what the launcher put back but did not see arrive is still owed, until it is put back from here', () {
      const same = (mode: 9, temp: 3, red: 1024, green: 977, blue: 816);
      final open = NightNotes.parse('v1|9:3,1024,977,816:1024,1010,1100:10').values.single;
      expect(open.back, isFalse);
      expect(open.settledIn(same), isFalse);
      final done = open.marked();
      expect('$done', '9:3,1024,977,816:1024,1010,1100:2');
      expect(done.settledIn(same), isTrue);
    });

    test('off by default, blue 600, and never outside 500 to 900', () {
      for (final text in ['', '{', '[]', '{"schedule":"always"}', '{"schedule":7}']) {
        final s = NightSettings.parse(text);
        expect(s.asks, isFalse, reason: text);
        expect(s.warmth, 600);
      }
      expect(NightSettings.parse('{"warmth":100}').warmth, 500);
      expect(NightSettings.parse('{"warmth":1024}').warmth, 900);
    });
  });

  group('the launcher\'s notes', () {
    const line = 'v1|9:3,1024,977,816:1024,1010,1100:2|15:2,1024,1024,1024:-:0';
    test('read and written as the launcher does', () {
      final n = NightNotes.parse(line);
      expect(n.keys, [9, 15]);
      expect(n[9]!.back, isTrue);
      expect(n[15]!.user, isNull);
      expect(NightNotes.format(n.values), line);
      expect(NightNotes.parse(null), isEmpty);
      expect(NightNotes.parse('null'), isEmpty);
    });

    test('nothing but numbers a TV can have ever reaches a command', () {
      for (final bad in [
        '9:3,1024,977,816; reboot:-:0',
        '9:4,1024,977,816:-:0',
        '9:3,1024,977,100:-:0',
        '9:3,1,2:-:0',
      ]) {
        expect(NightNotes.parse('v1|$bad|15:2,1024,1024,1024:-:0').keys, [15], reason: bad);
      }
    });

    test('the backup\'s copy: the TV\'s note is the newer one, and a mode it lets go of stays', () {
      final now = NightNotes.parse('v1|15:2,1024,1024,1024:1024,1010,1100:0').values;
      expect(
        NightNotes.merge('v1|9:3,1024,977,816:-:0|15:1,900,900,900:-:0', now),
        'v1|9:3,1024,977,816:-:0|15:2,1024,1024,1024:1024,1010,1100:0',
      );
      expect(NightNotes.merge(null, const []), isNull);
    });
  });

  test('HDR, Dolby Vision, inputs and anything unsaid are left alone, as in the launcher', () {
    const layers = '  dataspace=V0_SRGB (1)\n  sideband stream=0x0\n', inputs = '  sessionStateMap: x\n  mCallbacks:\n';
    String? skip(String l, String i) => NightVideo.skip('$l@@tv\n$i@@end\n');
    expect(skip(layers, inputs), isNull);
    expect(skip(layers, "Can't find service: tv_input\n"), isNull);
    expect(skip('$layers dataspace=BT2020_ITU_PQ (2)\n', inputs), 'hdr');
    expect(skip('$layers dataspace=DOLBY_VISION\n', inputs), 'hdr');
    expect(skip(layers, '  sessionStateMap: x\n  inputId: a/.Hdmi/HW5\n  mCallbacks:\n'), 'input');
    for (final (l, i) in [
      ('', inputs),
      (layers, ''),
      ('$layers  sideband stream=0xb4\n', inputs),
      ('${layers}Permission Denial\n', inputs),
      ('${layers}DUMP TIMEOUT\n', inputs),
    ]) {
      expect(skip(l, i), 'unknown', reason: '$l$i');
    }
  });

  test('what a Mstar Xiaomi TV says on Home, with an ordinary video, and with HDR10', () {
    const inputs = '@@tv\n  sessionStateMap: ITvInputSession -> SessionState\n  mCallbacks:\n@@end\n';
    const home =
        '      sideband stream=0x0 \n      isOpaque=true dataspace=UNKNOWN (0) hdr metadata types=0 colorTransform=[[1.000]]\n'
        '  FramebufferSurface: dataspace: Default(0)\n  SidebandStream\n';
    String video(String space, int hdr) =>
        '      sideband stream=0x0 \n      isOpaque=true dataspace=$space hdr metadata types=$hdr\n$home$inputs';
    expect(NightVideo.skip('$home$inputs'), isNull);
    expect(NightVideo.skip(video('V0_BT709 (281083904)', 0)), isNull);
    expect(NightVideo.skip(video('BT2020_ITU_PQ (298188800)', 3)), 'hdr');
    expect(NightVideo.skip('$home      sideband stream=0xaa3bd0f0 \n$inputs'), 'unknown');
    expect(NightVideo.skip('$home      hwc: composition=SIDEBAND (5)\n$inputs'), 'unknown');
  });

  test('a preview says what it is, and why there is none', () {
    NightNow now(String state) => NightNow.parse(
      '@@settings\n{"schedule":"off","preview_at":1767100000000}\n'
      '@@state\n{"state":"$state","way":"colours","preview":true}\n@@end\n',
      launcher,
    )!;
    expect(nightWords(now('on')).$1, 'Showing the preview');
    expect(nightWords(now('fading')).$1, 'Showing the preview');
    final (title, detail, problem) = nightWords(now('skip-hdr'));
    expect((title, problem), ('No preview now', false));
    expect(detail, 'The picture is left alone, because the TV is showing HDR or Dolby Vision.');
    expect(nightWords(now('permission')).$3, isTrue);
  });

  group('on a TV', () {
    late ShTv tv;
    late Directory folder;
    late SetupLog log;
    late TvLink link;

    setUp(() async {
      folder = Directory.systemTemp.createTempSync('tvsetup-night');
      tv = ShTv(launcher: launcher)
        ..installed = true
        ..version = '2.13'
        ..running = true
        ..pictures({9: 3, 15: 2, 4: 2}, mode: 9);
      link = ShLink(tv, 'tv', 5555, AdbCrypto());
      await link.open();
    });
    tearDown(() {
      folder.deleteSync(recursive: true);
      tv.root.deleteSync(recursive: true);
    });

    Future<Installer> installer() async {
      log = SetupLog();
      return Installer(
        tv: link,
        profile: DeviceProfile(DeviceInfo.parse(await link.run(DeviceInfo.command(launcher.package))), launcher),
        launcher: launcher,
        apk: Uint8List(1),
        theme: null,
        backupFolder: folder,
        log: log,
      );
    }

    test('turning it on: a copy of the picture first, then its two permissions, the helper and the settings', () async {
      final i = await installer(), before = tv.picture;
      final n = await i.setNightLight(const NightSettings(schedule: NightSchedule.custom));
      expect(n.settings.schedule, NightSchedule.custom);
      expect(n.granted, NightNow.permissions.toSet());
      expect(n.helperOn, isTrue);
      expect(tv.setting('enabled_accessibility_services'), helper);
      final b = (await i.readBackup())!;
      expect(b.nightColours, 'v1|9:3,1024,977,816:-:0');
      expect(b.nightGrants, NightNow.permissions);
      expect(b.a11yServices, 'null');
      int at(String part) => tv.commands.indexWhere((c) => c.contains(part));
      expect(at('tvsetup-backup.json.new'), lessThan(at('pm grant')));
      expect(at('pm grant'), lessThan(at('content write')));
      // The app itself never touches the picture.
      expect(tv.pictureWrites, isEmpty);
      expect(tv.picture, before);
    });

    test('no remote button changes: the Home button helper is neither turned on nor touched', () async {
      await (await installer()).setNightLight(const NightSettings(schedule: NightSchedule.custom));
      expect(tv.commands.join(), isNot(contains('HomeKeyService')));
      const home = 'io.github.sanskar_singh111.tvhome/com.gathin.tvhome.HomeKeyService';
      await link.run('settings put secure enabled_accessibility_services $home');
      await (await installer()).setNightLight(const NightSettings(schedule: NightSchedule.custom, warmth: 700));
      expect(tv.setting('enabled_accessibility_services'), '$home:$helper');
    });

    test('"until tomorrow" counts by the TV\'s clock', () async {
      final n = await (await installer()).setNightLight(const NightSettings(), untilTomorrow: true);
      expect(n.settings.schedule, NightSchedule.off);
      expect((n.settings.manualAt - DateTime.now().millisecondsSinceEpoch).abs(), lessThan(20000));
    });

    /// The launcher's own word, as NightLight.say writes it.
    void says(String state, {bool preview = false}) => tv.put(launcher.package, {
      NightSettings.stateFile: utf8.encode(jsonEncode({'state': state, 'way': 'colours', 'preview': preview})),
    });

    test(
      'a warmth changed while it\'s warm goes out before anything is read; anything else is looked at first',
      () async {
        final i = await installer();
        await i.setNightLight(const NightSettings(schedule: NightSchedule.custom));
        tv
          ..warm(9)
          ..running = true;
        says('on');
        final seen = (await i.nightNow())!;
        expect(seen.inHand(null), isTrue);
        tv.commands.clear();
        final n = await i.setNightLight(seen.settings.copyWith(warmth: 700), seen: seen);
        expect(n.settings.warmth, 700);
        expect(tv.commands.first, contains('content write'));
        expect((await i.readBackup())!.nightColours, contains('9:3,1024,977,816:1024,1010,1100'));

        tv.commands.clear();
        await i.setNightLight(n.settings.copyWith(from: 1200), seen: n);
        expect(tv.commands.first, isNot(contains('content write')), reason: 'not only the warmth');
        final last = (await i.nightNow())!;
        tv.showMode(15);
        final other = (await i.nightNow())!;
        expect(other.inHand((await i.readBackup())!.nightColours), isFalse, reason: 'a mode that was never noted');
        tv.commands.clear();
        await i.setNightLight(last.settings.copyWith(warmth: 600), seen: other);
        expect(tv.commands.first, isNot(contains('content write')));
      },
    );

    test('and when the launcher lost its service meanwhile, that is mended as before', () async {
      final i = await installer();
      await i.setNightLight(const NightSettings(schedule: NightSchedule.custom));
      tv
        ..warm(9)
        ..running = true;
      says('on');
      final seen = (await i.nightNow())!;
      await link.run('settings delete secure enabled_accessibility_services');
      final n = await i.setNightLight(seen.settings.copyWith(warmth: 700), seen: seen);
      expect(n.helperOn, isTrue);
      expect(n.settings.warmth, 700);
    });

    test(
      'a preview keeps the picture and asks for its permissions first, like turning it on, and turns nothing on',
      () async {
        final i = await installer(), before = tv.picture;
        final n = await i.setNightLight(const NightSettings(warmth: 520), preview: true);
        expect(n.settings.asks, isFalse);
        expect((n.settings.previewAt - DateTime.now().millisecondsSinceEpoch).abs(), lessThan(20000));
        expect(n.helperOn, isTrue);
        final b = (await i.readBackup())!;
        expect(b.nightColours, 'v1|9:3,1024,977,816:-:0');
        expect(b.nightGrants, NightNow.permissions);
        int at(String part) => tv.commands.indexWhere((c) => c.contains(part));
        expect(at('tvsetup-backup.json.new'), lessThan(at('pm grant')));
        expect(at('pm grant'), lessThan(at('content write')));
        expect(tv.pictureWrites, isEmpty);
        expect(tv.picture, before);
        // The next change is not one, unless asked for.
        expect((await i.setNightLight(n.settings.copyWith(warmth: 600))).settings.previewAt, 0);
      },
    );

    test('a preview needs launcher 2.13; Night light itself works with 2.12', () async {
      tv.version = '2.12';
      final i = await installer();
      await expectLater(i.setNightLight(const NightSettings(), preview: true), throwsA(isA<StepFailed>()));
      expect(tv.commands.where((c) => c.contains('pm grant') || c.contains('content write')), isEmpty);
      final n = await i.setNightLight(const NightSettings(schedule: NightSchedule.custom));
      expect((n.settings.schedule, n.canPreview), (NightSchedule.custom, false));
    });

    test('Undo in the middle of a preview puts the colours back too', () async {
      final before = tv.picture;
      var i = await installer();
      await i.setNightLight(const NightSettings(warmth: 520), preview: true);
      tv
        ..warm(9, blue: 520)
        ..running = false;
      i = await installer();
      await i.undoEverything(removeLauncher: false);
      expect(tv.picture, before);
      expect(tv.setting('tvsetup_night_light'), isNull);
      expect((await i.nightNow())!.granted, isEmpty);
    });

    test('an older launcher is asked to be updated, and nothing is changed', () async {
      tv.version = '2.10';
      final i = await installer();
      await expectLater(i.setNightLight(const NightSettings(schedule: NightSchedule.sun)), throwsA(isA<StepFailed>()));
      expect(tv.commands.where((c) => c.contains('pm grant') || c.contains('content write')), isEmpty);
    });

    test('Undo puts the colours back first, then the rest, and takes the permissions back', () async {
      final before = tv.picture;
      var i = await installer();
      await i.setNightLight(const NightSettings(schedule: NightSchedule.custom));
      tv.warm(9);
      tv.running = false; // it stopped, so the app has to do it
      i = await installer();
      final plan = i.undoPlan((await i.readBackup())!, removeLauncher: false, night: await i.nightNow());
      expect(plan.first, 'Turn Night light off and put the picture\'s colours back as they were.');
      await i.undoEverything(removeLauncher: false);
      expect(tv.picture, before);
      expect(tv.setting('tvsetup_night_light'), isNull);
      expect(tv.setting('enabled_accessibility_services'), isNull);
      final n = (await i.nightNow())!;
      expect(n.hasSettings, isFalse);
      expect(n.granted, isEmpty);
    });

    test('Undo stops before anything else while another picture mode is warm, unless told to go on', () async {
      final before = tv.picture;
      var i = await installer();
      await i.setNightLight(const NightSettings(schedule: NightSchedule.custom));
      tv
        ..warm(9)
        ..warm(15)
        ..running = false;
      const home = 'io.github.sanskar_singh111.tvhome/com.gathin.tvhome.HomeKeyService',
          other = 'com.example.reader/.Service';
      await link.run("settings put secure enabled_accessibility_services '$other:$home:$helper'");
      i = await installer();
      await expectLater(i.undoEverything(removeLauncher: true), throwsA(isA<ColoursElsewhere>()));
      expect(tv.installed, isTrue);
      expect(await i.readBackup(), isNotNull);
      expect((await i.nightNow())!.settings.asks, isFalse);
      expect(tv.setting('enabled_accessibility_services'), '$other:$home:$helper', reason: 'the remote is as it was');

      await i.undoEverything(removeLauncher: true, leaveOtherColours: true);
      expect(tv.installed, isTrue, reason: 'it was there before this app, so it stays');
      // How that mode was stays on the TV, and is put back exactly once it shows.
      tv.showMode(15);
      await (await installer()).putColoursBack();
      expect(tv.picture, before);
      expect(tv.pictureWrites.where((w) => w.contains('picture_mode')), isEmpty, reason: 'the mode is never switched');
    });

    test('with the launcher gone, only the mode that shows is written, and the note goes', () async {
      final before = tv.picture;
      tv
        ..warm(9)
        ..warm(15);
      await link.run('pm uninstall ${launcher.package}');
      final i = await installer();
      final after = await i.putColoursBack();
      expect(tv.pictureWrites.every((w) => w.startsWith('9 ')), isTrue);
      expect(after.notes.keys, [15]);
      tv.showMode(15);
      await i.putColoursBack();
      expect(tv.picture, before);
      expect(tv.setting('tvsetup_night_light'), isNull);
    });

    test('nothing is written while HDR shows, or in a mode with nothing to put back', () async {
      tv.warm(9);
      tv.layers = '  dataspace=BT2020_ITU_PQ (163971072)\n';
      final i = await installer();
      await expectLater(i.putColoursBack(), throwsA(isA<StepFailed>()));
      tv.showMode(4);
      tv.layers = '  dataspace=V0_SRGB (1)\n';
      await i.putColoursBack();
      expect(tv.pictureWrites, isEmpty);
    });

    test('the TV\'s note is lost: the backup\'s copy knows how the picture was', () async {
      final i = await installer(), before = tv.picture;
      await i.setNightLight(const NightSettings(schedule: NightSchedule.custom));
      tv.warm(9);
      await i.keepNightColours((await i.nightNow())!);
      await link.run('settings delete global ${NightNotes.key}; pm uninstall ${launcher.package}');
      await (await installer()).putColoursBack();
      expect(tv.picture, before);
    });

    test('a backup from before Night light reads as before, and keeps what it had', () async {
      final b = await (await installer()).backup();
      final json = b.toJson();
      expect(json.keys, isNot(contains('night_colours')));
      final again = Backup.fromJson(b.amended(nightColours: 'v1|9:3,1024,977,816:-:0').toJson());
      expect(again.nightColours, 'v1|9:3,1024,977,816:-:0');
      expect({...again.toJson()}..remove('night_colours'), json);
    });
  });

  group('on connecting', () {
    const host = '192.168.1.50';
    late List<ThemePack> themes;
    setUpAll(() async => themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)]);

    late Directory folder;
    late ShNetwork net;
    late ShTv tv;
    setUp(() {
      SetupController.warmSecondLook = Duration.zero;
      folder = Directory.systemTemp.createTempSync('tvsetup-night');
      net = ShNetwork();
      tv = net.at[host] = ShTv(launcher: launcher)
        ..identify(serial: 'SERIAL00017', androidId: 'a1b2c3d4e5f60718', name: 'Living room')
        ..pictures({9: 3, 15: 2}, mode: 9);
      net.trusting.add(tv);
    });
    tearDown(() {
      folder.deleteSync(recursive: true);
      tv.root.deleteSync(recursive: true);
    });

    SetupController controller() => SetupController(
      SetupEnvironment(
        supportFolder: folder,
        secrets: MemorySecretStore(),
        launcher: launcher,
        launcherApk: Uint8List(1),
        themes: themes,
        openLink: net.open,
        scan: net.scan,
      ),
    );

    Future<void> until(bool Function() done, SetupController c) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(done(), isTrue, reason: c.log.lines.join('\n'));
    }

    Future<SetupController> setUpTv() async {
      final c = controller();
      await c.connect(FoundTv(host: host, port: 5555, name: 'TV', by: FoundBy.typed));
      await c.goReview();
      await c.makeChanges();
      expect(c.step, SetupStep.done, reason: '${c.failure}\n${c.log.lines.join('\n')}');
      return c;
    }

    test('a launcher removed with the picture warm: it\'s seen, offered, and put back exactly', () async {
      final before = tv.picture;
      final first = await setUpTv();
      expect(first.warmLeft, isNull);
      expect((await first.sendNight(const NightSettings(schedule: NightSchedule.custom))).error, isNull);
      tv
        ..warm(9)
        ..warm(15);
      first.dispose();
      await tv.run('pm uninstall ${launcher.package}');

      final c = controller()..openAtLaunch();
      await until(() => c.warmLeft != null, c);
      expect(c.warmLeft, (here: true, gone: true));
      expect(tv.pictureWrites, isEmpty, reason: 'nothing changes before the person says so');
      expect(await c.putColoursBack(), isNull);
      // The video's picture mode is still warm: said, not forgotten.
      expect(c.warmLeft, (here: false, gone: true));
      tv.showMode(15);
      expect(await c.lookAgainForColours(), isNull);
      expect(c.warmLeft, (here: true, gone: true));
      expect(await c.putColoursBack(), isNull);
      expect(c.warmLeft, isNull);
      expect(tv.picture, before);
      c.dispose();
    });

    test('a launcher that stopped, or lost its helper, is seen too; one that looks after it isn\'t', () async {
      final first = await setUpTv();
      await first.sendNight(const NightSettings(schedule: NightSchedule.custom));
      tv.warm(9);
      tv.running = true;
      first.dispose();
      Future<({bool here, bool gone})?> seen() async {
        final c = controller()..openAtLaunch();
        await until(() => c.savedLink == SavedLink.ready, c);
        await Future<void>.delayed(const Duration(milliseconds: 600));
        final w = c.warmLeft;
        c.dispose();
        return w;
      }

      expect(await seen(), isNull);
      tv.running = false;
      expect(await seen(), (here: true, gone: false));
      tv.running = true;
      await tv.run('settings delete secure enabled_accessibility_services');
      expect(await seen(), (here: true, gone: false));
    });

    test('the page sends each change, and sunset needs a place', () async {
      final c = await setUpTv();
      c.openEditor();
      final e = EditorController(c), n = e.night;
      EditorController.placeSearch = (name) async => [
        WeatherPlace(name: name, admin1: 'Maharashtra', country: 'India', latitude: 18.51957, longitude: 73.85535),
      ];
      addTearDown(() => EditorController.placeSearch = OpenMeteoPlaces().search);
      n.open();
      await until(() => n.now != null, c);
      expect(n.settings.asks, isFalse);
      expect(n.tint, isFalse);
      await n.setSchedule(NightSchedule.sun);
      expect(n.needsPlace, isTrue);
      expect(n.settings.asks, isFalse);
      await n.usePlace('Pune, Maharashtra, India');
      n.setWarmth(520);
      await until(() => !n.sending && n.now!.settings.warmth == 520, c);
      expect(n.now!.settings.schedule, NightSchedule.sun);
      expect((n.now!.settings.lat, n.now!.settings.lon), (18.52, 73.86));
      expect(n.problem, isNull);
      expect(c.log.lines.join('\n'), isNot(contains('Pune')), reason: 'a place says where someone lives');
      e.dispose();
      c.dispose();
    });

    test('Preview on TV: off at first, once the finger rests, and over when it\'s turned off', () async {
      final c = await setUpTv();
      c.openEditor();
      final e = EditorController(c), n = e.night;
      n.open();
      await until(() => n.now != null, c);
      expect((n.preview, n.canPreview), (false, true));
      int writes() => tv.commands.where((c) => c.contains('content write') && c.contains(NightSettings.file)).length;
      n.setWarmth(700);
      await until(() => !n.sending && n.now!.settings.warmth == 700, c);
      expect(n.now!.settings.previewAt, 0);

      n.setPreview(true);
      await until(() => !n.sending && n.now!.settings.readyAt > 0, c);
      expect(n.now!.settings.previewAt, 0, reason: 'nothing shows before the slider moves');
      expect((n.now!.settings.asks, n.now!.helperOn), (false, true));
      tv.running = true;
      n.close();
      n.open();
      await until(() => n.now!.running, c);
      tv.commands.clear();
      for (final v in [680, 640, 600, 560, 520]) {
        n.setWarmth(v);
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      expect(writes(), 0, reason: 'nothing while the finger moves');
      await until(() => !n.sending && n.now!.settings.warmth == 520, c);
      expect(writes(), 1);
      expect(n.now!.settings.previewAt, greaterThan(0));
      expect(n.now!.settings.asks, isFalse, reason: 'Night light itself stays off');

      n.setPreview(false);
      await until(() => !n.sending && n.now!.settings.previewAt == 0, c);
      expect((n.now!.settings.warmth, n.now!.settings.readyAt), (520, 0));
      e.dispose();
      c.dispose();
    });
  });
}
