// Saved TVs: after setup the next launch opens the editor on what this device kept and connects in the background. The
// TV is recognised by its identity and never by its address; Model check and Review come back only when it changed;
// its launcher can be updated on its own. On fake TVs that run the app's real commands (support/sh_tv.dart), on a fake
// network. Never a real TV, and never a real scan.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart' show loadShippedTheme, shippedThemes;
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/saved_tvs.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/update_check.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/platform/open_link.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'core_test.dart' show deviceDump;
import 'support/posters.dart';
import 'support/sh_tv.dart';
import 'support/studio_theme.dart';

const studio = 'com.gathin.tvhome';
final ours = LauncherInfo.current.package;
const serialA = 'MOOQ3SERIAL00017', serialB = 'MOOQ3SERIAL00042';
const androidA = 'a1b2c3d4e5f60718', androidB = '18f7e6d5c4b3a291';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<ThemePack> themes;
  setUpAll(() async => themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)]);

  late ShNetwork net;
  late Directory folder;
  setUp(() {
    net = ShNetwork();
    folder = Directory.systemTemp.createTempSync('tvsetup-phone');
  });

  ShTv tvA({String name = 'Living room'}) => ShTv(home: '$studio/.MainActivity')
    ..put(studio, studioTheme())
    ..identify(serial: serialA, androidId: androidA, name: name);
  ShTv tvB({String name = 'Bedroom'}) => ShTv()..identify(serial: serialB, androidId: androidB, name: name);

  /// The app on this device; every one made on the same [folder] is another launch.
  SetupController app({LauncherInfo launcher = LauncherInfo.current, Directory? on}) {
    final c = SetupController(
      SetupEnvironment(
        supportFolder: on ?? folder,
        secrets: MemorySecretStore(),
        launcher: launcher,
        launcherApk: Uint8List(1),
        themes: themes,
        openLink: net.open,
        scan: net.scan,
      ),
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> until(bool Function() done, SetupController c, [String? what]) async {
    for (var i = 0; i < 1000 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue, reason: '${what ?? ''}\n${c.log.lines.join('\n')}');
  }

  EditorController edit(SetupController c) {
    final e = EditorController(c);
    addTearDown(e.dispose);
    return e;
  }

  /// Setup from the start on the TV at [host], and the editor once, as on a first run.
  Future<SetupController> setUpTv(String host, {SetupController? on, bool open = true}) async {
    final c = on ?? app();
    net.trusting.add(net.at[host]!);
    await c.connect(FoundTv(host: host, port: 5555, name: 'TV', by: FoundBy.typed));
    await c.goReview();
    expect(c.step, SetupStep.review, reason: '${c.checkError}\n${c.log.lines.join('\n')}');
    await c.makeChanges();
    expect(c.step, SetupStep.done, reason: c.failure);
    if (open) {
      c.openEditor();
      expect(await edit(c).loadFromTv(), isTrue);
    }
    return c;
  }

  /// Another launch, until the TV is read.
  Future<(SetupController, EditorController)> launch({bool ready = true}) async {
    final c = app()..openAtLaunch();
    final e = edit(c);
    unawaited(e.openFromSaved());
    if (ready) await until(() => e.tvLoad == TvLoad.ready, c, 'ready');
    return (c, e);
  }

  void nothingIdentifying(SetupController c) {
    final log = c.log.lines.join('\n').toLowerCase();
    for (final s in [
      serialA,
      serialB,
      androidA,
      androidB,
      'living room',
      'bedroom',
      for (final t in SavedTvs(folder).all) t.id,
      for (final h in net.at.keys) h,
    ]) {
      expect(log, isNot(contains(s.toLowerCase())));
    }
  }

  group('identity', () {
    final key = utf8.encode('k' * 64);
    String out(String serial, String android, {bool whole = true, String name = 'TV'}) =>
        '@@serial\n$serial\n@@android\n$android\n@@name\n$name\n${whole ? '@@end\n' : ''}';

    test('one TV is always the same, another never is', () {
      final a = TvIdentity.of(out(serialA, androidA), key)!;
      expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(TvIdentity.of(out(serialA, androidA), key), a);
      expect(TvIdentity.of(out(serialB, androidA), key), isNot(a));
      expect(TvIdentity.of(out(serialA, androidB), key), isNot(a));
      expect(TvIdentity.of(out(serialA, androidA), utf8.encode('j' * 64)), isNot(a), reason: 'another device');
      expect(a, isNot(contains(serialA.toLowerCase())));
    });

    test('half an answer, or numbers every TV of a model has, tell nothing', () {
      expect(TvIdentity.of(out(serialA, androidA, whole: false), key), isNull);
      expect(TvIdentity.of(out(serialA, 'cmd: Can\'t find service: settings'), key), isNull);
      expect(TvIdentity.of(out('unknown', 'null'), key), isNull);
      expect(TvIdentity.of(out('0123456789ABCDEF', 'null'), key), isNull);
      expect(TvIdentity.of(out('00000000', 'null'), key), isNull);
      expect(TvIdentity.of('', key), isNull);
      expect(TvIdentity.of(out('unknown', androidA), key), isNotNull);
    });

    test('the key is made once and kept', () {
      expect(SavedTvs(folder).key, SavedTvs(folder).key);
    });
  });

  group('the record', () {
    SavedTv tv(String id, DateTime used) => SavedTv(
      id: id * 32,
      name: 'TV $id',
      host: '192.168.1.5$id',
      port: 5555,
      wireless: false,
      lastUsed: used,
      info: DeviceInfo.parse(deviceDump()),
    );

    test('last used first, and forgotten when asked', () {
      final s = SavedTvs(folder)
        ..put(tv('1', DateTime(2026, 11, 1)))
        ..put(tv('2', DateTime(2026, 11, 3)))
        ..put(tv('3', DateTime(2026, 11, 2)));
      expect(s.all.map((t) => t.name), ['TV 2', 'TV 3', 'TV 1']);
      final again = SavedTvs(folder);
      expect(again.all.map((t) => t.name), ['TV 2', 'TV 3', 'TV 1']);
      expect(again.all.first.info.fingerprint, DeviceInfo.parse(deviceDump()).fingerprint);
      expect(again.all.first.model, 'Xiaomi MiTV-MOOQ3');
      again.forget('2' * 32);
      expect(SavedTvs(folder).all.map((t) => t.name), ['TV 3', 'TV 1']);
      expect(again.file.readAsStringSync(), isNot(contains('TV 2')));
    });

    test('a damaged record is left out, a damaged file is no TVs', () {
      final s = SavedTvs(folder)..put(tv('1', DateTime(2026)));
      final j = jsonDecode(s.file.readAsStringSync()) as Map<String, Object?>;
      (j['tvs'] as List).add({'id': 'x', 'name': 3});
      s.file.writeAsStringSync(jsonEncode(j));
      expect(SavedTvs(folder).all, hasLength(1));
      s.file.writeAsStringSync('{"tvs": [');
      expect(SavedTvs(folder).isEmpty, isTrue);
    });
  });

  test('after setup, the next launch opens the editor on the TV\'s theme and connects behind it', () async {
    final tv = net.at['192.168.1.50'] = tvA();
    final first = await setUpTv('192.168.1.50');
    expect(first.saved.all.single.name, 'Living room');
    expect(first.saved.all.single.theme, isNotNull);
    nothingIdentifying(first);
    first.dispose;
    tv.commands.clear();

    final (c, e) = await launch(ready: false);
    expect(c.editing, isTrue, reason: 'no wizard');
    expect(c.fromSaved, isTrue);
    await until(() => e.tvLoad == TvLoad.saved || e.tvLoad == TvLoad.ready, c);
    expect(e.theme.fromTv, isTrue);
    expect(e.watch.titles, hasLength(4));
    await until(() => e.tvLoad == TvLoad.ready, c);
    expect(c.savedLink, SavedLink.ready);
    expect(c.tvChanges, isEmpty);
    expect(e.unsent, isFalse);
    expect(net.asked, isEmpty);
    expect(tv.commands.where((x) => RegExp(r'\b(install|pm grant|set-home|rm -|mv )').hasMatch(x)), isEmpty);
    nothingIdentifying(c);
    expect(File('${folder.path}/saved-tvs.json').readAsStringSync(), isNot(contains(serialA)));

    // The person's own wallpaper and font came from the TV: they're never kept here.
    final personal = {
      for (final f in tv.files(ours).entries)
        if (f.key.startsWith('wallpaper') || f.key.startsWith('fonts/')) md5.convert(f.value).toString(),
    };
    final kept = folder
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => !f.path.contains('/backups/'))
        .map((f) => md5.convert(f.readAsBytesSync()).toString());
    expect(kept.toSet().intersection(personal), isEmpty);
  });

  test('the glass dock\'s square icons are read once per app version, and shown before the TV answers', () async {
    const youtube = 'com.google.android.youtube.tv';
    final tv = net.at['192.168.1.50'] = tvA()..apks[youtube] = File('test/fixtures/icon/icon.apk');
    final c = await setUpTv('192.168.1.50', open: false);
    final e = edit(c)..chooseTheme(c.themes.firstWhere((t) => t.manifest.id == 'dusk-peaks'));
    expect(c.dockIcons, isEmpty, reason: 'only the glass dock has them');
    e.chooseTheme(c.themes.firstWhere((t) => t.manifest.id == 'glass'));
    await until(() => e.dockIcons.apps.containsKey(youtube), c);
    expect(c.dockIcons.keys, [youtube]);
    int reads() => tv.commands.where((x) => x.startsWith('dd if=')).length;
    expect(reads(), greaterThan(0));
    // Another launch, the TV not there: from this computer.
    final (again, _) = await launch();
    tv.commands.clear();
    final e2 = edit(again)..chooseTheme(again.themes.firstWhere((t) => t.manifest.id == 'glass'));
    await until(() => e2.dockIcons.apps.containsKey(youtube), again);
    expect(reads(), 0, reason: 'this version\'s icon is here already');
    again.forget(again.saved.all.single);
    expect(Directory('${folder.path}/app-art').listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('the picture drawn from the scene is kept, but never with the person\'s own photo in it', () async {
    final tv = net.at['192.168.1.50'] = tvA();
    await setUpTv('192.168.1.50');
    bool onDisk(Uint8List b) => File('${folder.path}/tv-files/${md5.convert(b)}').existsSync();
    final (c, e) = await launch();
    final p = c.current!.picture!;
    expect(onDisk(e.theme.wallpaper!), isTrue);
    final (c2, e2) = await launch();
    expect(c2.current!.picture, p);
    expect(md5.convert(e2.theme.wallpaper!).toString(), p.sum, reason: 'the kept one is shown');

    // Without the sky the person's own photo shows behind the hills.
    final config = tv.config(ours)..['wallpaper'] = true;
    (config['scene'] as Map).remove('sky');
    tv.put(ours, {
      'config.json': utf8.encode(jsonEncode(config)),
      'wallpaper.jpg': placeholderPicture(7, w: 192, h: 108),
    });
    for (var i = 0; i < 2; i++) {
      final (_, e3) = await launch();
      expect(e3.theme.files, contains('wallpaper.jpg'));
      expect(onDisk(e3.theme.wallpaper!), isFalse);
      expect(onDisk(e3.theme.files['wallpaper.jpg']!), isFalse);
    }
    final last = app()..showPicker();
    last.forget(last.saved.all.single);
    expect(Directory('${folder.path}/tv-files').listSync(), isEmpty, reason: 'forgotten with the TV');
  });

  test('the TV\'s files are listed the same way where find can\'t hand many to md5sum', () async {
    final tv = tvA(), dir = Installer.themeDirOf(studio);
    final quick = Installer.parseSums(utf8.decode(await tv.run(Installer.sumsCommand(dir))), dir)!;
    expect(quick, {for (final f in tv.files(studio).entries) f.key: md5.convert(f.value).toString()});
    // A find without -exec ... +, as on an old box.
    const old = 'find() { case "\$*" in *-exec*) return 1 ;; *) command find "\$@" ;; esac; }; ';
    final slow = Installer.parseSums(utf8.decode(await tv.run('$old${Installer.sumsCommand(dir)}')), dir);
    expect(slow, quick);
    Directory(tv.folder(ours).path).createSync(recursive: true);
    final none = Installer.themeDirOf(ours);
    expect(Installer.parseSums(utf8.decode(await tv.run(Installer.sumsCommand(none))), none), isEmpty);
  });

  test('changes made before the TV answers stay, and go on it afterwards', () async {
    final tv = net.at['192.168.1.50'] = tvA();
    await setUpTv('192.168.1.50');
    net.at.clear();
    final (c, e) = await launch(ready: false);
    await until(() => c.savedLink == SavedLink.notFound && e.tvLoad == TvLoad.saved, c);
    expect(c.tellWhenStopped, isTrue);
    e.moveInDock(0, e.dock.length - 1);
    final wanted = [...e.dock];
    expect(e.unsent, isTrue);
    final before = tv.files(ours);
    await e.putOnTv();
    expect(tv.files(ours).keys, before.keys, reason: 'nothing goes anywhere without the TV');
    expect(e.send, isNot(SendState.sent));

    net.at['192.168.1.50'] = tv;
    await c.connectSaved();
    await until(() => e.tvLoad == TvLoad.ready, c);
    expect(e.dock, wanted);
    expect(e.unsent, isTrue);
    await e.putOnTv();
    expect(e.send, SendState.sent, reason: e.sendMessage);
    expect(tv.config(ours)['dock_apps'], wanted);
    // Every file is still there: the ones that weren't here were read first.
    expect(tv.files(ours).keys.toSet().containsAll(before.keys.where((k) => !k.startsWith('dock_'))), isTrue);
    // And the launch after that opens on it.
    final (_, e3) = await launch();
    expect(e3.dock, wanted);
  });

  test('the theme changed on the TV meanwhile: the editor takes it in', () async {
    final tv = net.at['192.168.1.50'] = tvA();
    await setUpTv('192.168.1.50');
    final config = tv.config(ours)..['columns'] = 7;
    tv.put(ours, {'config.json': utf8.encode(jsonEncode(config))});
    final (_, e) = await launch();
    expect(e.config['columns'], 7);
    expect(e.unsent, isFalse);
  });

  group('addresses', () {
    test('at another address: found by who it is, and saved', () async {
      final tv = net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      net.at
        ..clear()
        ..['192.168.1.77'] = tv;
      final (c, _) = await launch();
      expect(c.target!.host, '192.168.1.77');
      expect(SavedTvs(folder).all.single.host, '192.168.1.77');
      nothingIdentifying(c);
    });

    test('another TV of the same model took the address: it\'s let go of, and the right one is found', () async {
      final a = net.at['192.168.1.50'] = tvA(), b = tvB();
      await setUpTv('192.168.1.50');
      net.trusting.add(b);
      net.at
        ..clear()
        ..['192.168.1.50'] = b
        ..['192.168.1.51'] = a;
      b.commands.clear();
      final (c, _) = await launch();
      expect(c.target!.host, '192.168.1.51');
      expect(b.commands, [TvIdentity.command], reason: 'only asked who it is');
      expect(net.links.where((l) => identical(l.tv, b) && l.isOpen), isEmpty);
    });

    test('only another TV is there: never connected to it, never asked', () async {
      net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      final b = tvB(), stranger = tvB();
      net.trusting.add(b);
      net.at
        ..clear()
        ..['192.168.1.50'] = b
        ..['192.168.1.60'] = stranger;
      final (c, e) = await launch(ready: false);
      await until(() => c.savedLink == SavedLink.notFound, c);
      expect(c.connected, isFalse);
      expect(b.commands, [TvIdentity.command]);
      expect(stranger.commands, isEmpty);
      expect(net.asked, isEmpty, reason: 'nothing shows on a TV that isn\'t this one');
      e.removeFromDock(e.dock.first);
      await e.putOnTv();
      expect(b.files(ours), isEmpty);
    });

    test('a TV that doesn\'t say who it is isn\'t taken for this one', () async {
      net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      final silent = ShTv();
      net.trusting.add(silent);
      net.at['192.168.1.50'] = silent;
      final (c, _) = await launch(ready: false);
      await until(() => c.savedLink == SavedLink.notFound, c);
      expect(c.connected, isFalse);
    });
  });

  group('Allow', () {
    test('the TV forgot this device: asked for once nothing else matches, then goes on', () async {
      final tv = net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      net.trusting.clear();
      net.allow = Completer<bool>();
      final (c, e) = await launch(ready: false);
      await until(() => c.savedLink == SavedLink.askingAllow, c);
      expect(c.reconnectNeedsAllow, isTrue);
      expect(c.connected, isFalse);
      net.allow.complete(true);
      await until(() => e.tvLoad == TvLoad.ready, c);
      expect(net.asked, [tv]);
    });

    test('not pressed: says so, and asks again when wanted', () async {
      net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      net.trusting.clear();
      net.allow = Completer<bool>()..complete(false);
      final (c, e) = await launch(ready: false);
      await until(() => c.savedLink == SavedLink.needsAllow, c);
      net.allow = Completer<bool>()..complete(true);
      await c.connectSaved(tell: true);
      await until(() => e.tvLoad == TvLoad.ready, c);
    });

    test('Allow pressed on another TV that has the address now: let go of', () async {
      net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      final b = net.at['192.168.1.50'] = tvB();
      final (c, _) = await launch(ready: false);
      await until(() => c.savedLink == SavedLink.otherTv, c);
      expect(c.connected, isFalse);
      expect(b.commands, [TvIdentity.command]);
    });

    test('left while it asks: a late Allow changes nothing', () async {
      net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      net.trusting.clear();
      net.allow = Completer<bool>();
      final (c, _) = await launch(ready: false);
      await until(() => c.savedLink == SavedLink.askingAllow, c);
      c.closeEditor();
      expect(c.picking, isTrue);
      net.allow.complete(true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.connected, isFalse);
      expect(c.current, isNull);
      expect(net.links.where((l) => l.isOpen && l == net.links.last), isEmpty);
    });
  });

  test('the link drops while editing: connected again, only to the same TV', () async {
    final a = net.at['192.168.1.50'] = tvA();
    await setUpTv('192.168.1.50');
    final (c, e) = await launch();
    final ready = c.savedReady;
    net.links.last.drop();
    await until(() => c.savedReady > ready && c.connected, c);
    expect(e.tvLoad, TvLoad.ready);
    final b = tvB();
    net.trusting.add(b);
    net.at['192.168.1.50'] = b;
    b.commands.clear();
    net.links.last.drop();
    await until(() => c.savedLink == SavedLink.notFound, c);
    expect(c.tellWhenStopped, isFalse, reason: 'a TV that went off isn\'t worth a dialog');
    expect(b.commands, everyElement(TvIdentity.command));
    expect(a.installed, isTrue);
  });

  group('what changed', () {
    Future<(ShTv, SetupController, EditorController)> changed(void Function(ShTv) change) async {
      final tv = net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      change(tv);
      final (c, e) = await launch(ready: false);
      await until(() => c.savedLink == SavedLink.ready, c);
      return (tv, c, e);
    }

    test('firmware: nothing goes on the TV until Model check and Review ran, and then it\'s known again', () async {
      final (tv, c, e) = await changed((tv) => tv.firmware = '5678');
      expect(c.tvChanges, [TvChange.firmware]);
      final before = tv.files(ours);
      await until(() => e.tvLoad == TvLoad.saved, c);
      e.removeFromDock(e.dock.first);
      await e.putOnTv();
      expect(e.send, isNot(SendState.sent));
      expect(tv.files(ours).length, before.length);
      // Not told apart from "checked" by closing the app.
      final again = app()..openAtLaunch();
      await until(() => again.savedLink == SavedLink.ready, again);
      expect(again.tvChanges, [TvChange.firmware]);

      await c.checkChangedTv();
      expect(c.step, SetupStep.modelCheck);
      expect(c.editing, isFalse);
      await c.goReview();
      expect(c.step, SetupStep.review);
      await c.makeChanges();
      expect(c.step, SetupStep.done, reason: c.failure);
      expect(SavedTvs(folder).all, hasLength(1), reason: 'the same TV');
      final (d, _) = await launch();
      expect(d.tvChanges, isEmpty);
      // The backup is still the first one, although the old name for it changed with the firmware.
      expect(c.log.lines.where((l) => l.contains('kept the first record')), isNotEmpty);
    });

    test('the launcher was updated by another device', () async {
      final (_, c, _) = await changed((tv) => tv.version = '9.0');
      expect(c.tvChanges, [TvChange.launcher]);
      expect(c.canUpdateLauncher, isFalse);
    });

    test('the launcher is gone', () async {
      final (_, c, _) = await changed((tv) => tv.installed = false);
      expect(c.tvChanges, [TvChange.launcher]);
    });

    test('Home is another app again', () async {
      final (_, c, _) = await changed(
        (tv) => File('${tv.root.path}/home').writeAsStringSync('com.google.android.tvlauncher/.MainActivity\n'),
      );
      expect(c.tvChanges, [TvChange.home]);
    });
  });

  group('several TVs', () {
    test('a choice, last used first; each opens as itself; forgetting one leaves the other', () async {
      final a = net.at['192.168.1.50'] = tvA(), b = net.at['192.168.1.51'] = tvB();
      final c = await setUpTv('192.168.1.50');
      c.goTo(SetupStep.findTv);
      await setUpTv('192.168.1.51', on: app());

      final d = app()..openAtLaunch();
      expect(d.picking, isTrue);
      expect(d.editing, isFalse);
      expect(d.saved.all.map((t) => t.name), ['Bedroom', 'Living room']);
      d.openSaved(d.saved.all.last);
      final e = edit(d);
      unawaited(e.openFromSaved());
      await until(() => e.tvLoad == TvLoad.ready, d);
      expect(e.watch.titles, hasLength(4));
      expect(d.target!.host, '192.168.1.50');
      d.closeEditor();
      expect(d.connected, isFalse);
      expect(d.saved.all.map((t) => t.name), ['Living room', 'Bedroom'], reason: 'the last used one');

      // Two TVs of one model, each with its own way back.
      expect(Installer.tvIdOf(d.saved.all.first.info), Installer.tvIdOf(d.saved.all.last.info));
      final backups = Directory('${folder.path}/backups').listSync().whereType<File>().toList();
      expect(backups, hasLength(2));

      d.forget(d.saved.all.first);
      expect(SavedTvs(folder).all.single.name, 'Bedroom');
      expect(backups.every((f) => f.existsSync()), isTrue, reason: 'the copy for Undo everything stays');
      expect(a.installed && b.installed, isTrue);
      final last = app()..openAtLaunch();
      expect(last.editing, isTrue, reason: 'one left opens straight');
      last.closeEditor();
      last.forget(last.saved.all.single);
      expect(last.picking, isFalse);
      expect(last.step, SetupStep.findTv);
      expect((app()..openAtLaunch()).editing, isFalse);
    });

    test('a TV named after its model goes by its maker and model', () async {
      net.at['192.168.1.50'] = tvB(name: 'MiTV-MOOQ3');
      final c = await setUpTv('192.168.1.50');
      expect(c.tvName, 'Xiaomi MiTV-MOOQ3');
    });

    test('Undo everything forgets the TV', () async {
      final tv = net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      final (c, _) = await launch();
      expect(await c.undoEverything(removeLauncher: true), isNull);
      expect(tv.home, startsWith(studio));
      expect(SavedTvs(folder).isEmpty, isTrue);
    });

    test('a TV that doesn\'t say who it is goes through setup each time, as before', () async {
      net.at['192.168.1.50'] = ShTv();
      final c = await setUpTv('192.168.1.50');
      expect(c.saved.isEmpty, isTrue);
      expect(c.log.lines.join('\n'), contains('isn\'t remembered'));
      final again = app()..openAtLaunch();
      expect(again.editing, isFalse);
      expect(again.step, SetupStep.findTv);
    });
  });

  test('looking around works without the TV, from the choice of TVs too', () async {
    net.at['192.168.1.50'] = tvA();
    await setUpTv('192.168.1.50');
    net.at.clear();
    final c = app()..showPicker();
    c.openDemo();
    expect(c.demo && c.editing, isTrue);
    c.closeEditor();
    expect(c.picking, isTrue);
  });

  group('the record of how the TV was, from 1.0.4', () {
    test('found under its old name, and Undo everything uses it once', () async {
      final tv = net.at['192.168.1.50'] = tvA();
      final c = await setUpTv('192.168.1.50');
      // As 1.0.4 left it: filed under the model, nothing remembered, and no copy on the TV.
      final id = c.saved.all.single.id, old = Installer.tvIdOf(c.profile!.info);
      final b = '${folder.path}/backups';
      File('$b/$id.json').renameSync('$b/$old.json');
      if (Directory('$b/$id-theme').existsSync()) Directory('$b/$id-theme').renameSync('$b/$old-theme');
      File('${folder.path}/saved-tvs.json').deleteSync();
      File('${tv.root.path}/tmp/${Backup.remotePath.split('/').last}').deleteSync();

      final d = await setUpTv('192.168.1.50', on: app());
      expect(File('$b/$id.json').existsSync(), isTrue);
      expect(await d.undoEverything(removeLauncher: true), isNull, reason: d.log.lines.join('\n'));
      expect(tv.home, startsWith(studio));
      expect(File('$b/$id.json').existsSync() || File('$b/$old.json').existsSync(), isFalse);
    });

    test('never taken for another TV of the same model', () async {
      net.at['192.168.1.50'] = tvA();
      final c = await setUpTv('192.168.1.50');
      final id = c.saved.all.single.id, old = Installer.tvIdOf(c.profile!.info);
      final b = '${folder.path}/backups';
      File('$b/$id.json').renameSync('$b/$old.json');
      net.at['192.168.1.51'] = tvB();
      final d = await setUpTv('192.168.1.51', on: app());
      final record = jsonDecode(File('$b/${d.current!.id}.json').readAsStringSync()) as Map<String, Object?>;
      expect(jsonEncode(record), isNot(contains(studio)), reason: 'its own Home, not the other TV\'s');
    });
  });

  group('Update the TV\'s launcher', () {
    Future<(ShTv, SetupController, EditorController)> older() async {
      final tv = net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      // The TV got its launcher from an older app.
      tv.version = '2.0';
      final s = SavedTvs(folder), t = s.all.single;
      s.put(
        t.copyWith(
          info: DeviceInfo.parse(deviceDump(home: tv.home, launcherLine: '    versionName=2.0')),
        ),
      );
      final (c, e) = await launch();
      expect(c.tvChanges, isEmpty, reason: 'an older launcher isn\'t a change');
      return (tv, c, e);
    }

    test('offered, installed with the theme as it was, and Undo everything still goes all the way back', () async {
      final (tv, c, e) = await older();
      expect(c.canUpdateLauncher, isTrue);
      final before = {for (final f in tv.files(ours).entries) f.key: md5.convert(f.value).toString()};
      tv.commands.clear();
      expect(await c.updateLauncher(), isNull);
      expect(tv.version, LauncherInfo.current.versionName);
      expect({for (final f in tv.files(ours).entries) f.key: md5.convert(f.value).toString()}, before);
      expect(tv.commands.first, contains('dumpsys media_session'), reason: 'the playback check comes first');
      expect(c.canUpdateLauncher, isFalse);
      expect(c.tvChanges, isEmpty);
      expect(e.tvLoad, TvLoad.ready);
      expect(SavedTvs(folder).all.single.info.installedLauncherVersion, LauncherInfo.current.versionName);
      final (d, _) = await launch();
      expect(d.tvChanges, isEmpty);
      expect(await d.undoEverything(removeLauncher: true), isNull);
      expect(tv.home, startsWith(studio));
    });

    test('refused by the TV: said in words, and nothing else changed', () async {
      final (tv, c, _) = await older();
      tv.installAnswer = 'Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]';
      expect(await c.updateLauncher(), contains('out of space'));
      expect(tv.version, '2.0');
      expect(tv.home, startsWith(ours));
      expect(c.canUpdateLauncher, isTrue);
    });

    test('a newer launcher on the TV is never replaced by this one', () async {
      final tv = net.at['192.168.1.50'] = tvA();
      await setUpTv('192.168.1.50');
      tv.version = '9.0';
      final c = app();
      await c.connect(const FoundTv(host: '192.168.1.50', port: 5555, name: 'TV', by: FoundBy.typed));
      await c.goReview();
      expect(c.plan.map((p) => p.detail).join('\n'), contains('Version 9.0 is already on the TV.'));
      await c.makeChanges();
      expect(c.step, SetupStep.done, reason: c.failure);
      expect(tv.version, '9.0');
    });
  });

  group('versions', () {
    test('compared as numbers', () {
      expect(compareVersions('2.10', '2.9'), greaterThan(0));
      expect(compareVersions('2.9', '2.10'), lessThan(0));
      expect(compareVersions('2.10', '2.10'), 0);
      expect(compareVersions(null, '2.10'), isNull);
      expect(compareVersions('dev', '2.10'), isNull);
    });
  });

  group('Check for updates', () {
    const repo = 'https://github.com/sanskar-singh111/tvhome-setup';
    UpdateGet answers(int status, Object body) =>
        (url) async => (status: status, body: body is String ? body : jsonEncode(body));

    test('a newer version, with its page', () async {
      final f = await UpdateCheck.run(
        '1.0.5',
        get: answers(200, {'tag_name': 'v1.0.10', 'html_url': 'https://example.com/evil'}),
      );
      expect(f.version, '1.0.10');
      expect('${f.page}', '$repo/releases/tag/v1.0.10', reason: 'made here, never taken from the answer');
      expect(UpdateCheck.isReleasePage(f.page!), isTrue);
    });

    test('the same or an older version is no update', () async {
      for (final tag in ['v1.0.5', 'v1.0.4']) {
        final f = await UpdateCheck.run('1.0.5', get: answers(200, {'tag_name': tag}));
        expect((f.version, f.page), (null, null));
      }
    });

    test('anything else is said in words', () async {
      for (final get in <UpdateGet>[
        answers(500, ''),
        answers(403, ''),
        answers(200, 'nope'),
        answers(200, {'tag_name': '../../x'}),
        (url) async => throw const SocketException('offline'),
      ]) {
        await expectLater(UpdateCheck.run('1.0.5', get: get), throwsA(isA<UpdateProblem>()));
      }
    });

    test('nothing asks GitHub by itself', () async {
      final asked = <Uri>[];
      net.at['192.168.1.50'] = tvA();
      final c = SetupController(
        SetupEnvironment(
          supportFolder: folder,
          secrets: MemorySecretStore(),
          launcher: LauncherInfo.current,
          launcherApk: Uint8List(1),
          themes: themes,
          openLink: net.open,
          scan: net.scan,
          updates: (url) async {
            asked.add(url);
            return (status: 200, body: '{}');
          },
        ),
      );
      addTearDown(c.dispose);
      await setUpTv('192.168.1.50', on: c);
      expect(asked, isEmpty);
    });

    test('only this app\'s release pages and TMDB open in the browser', () {
      for (final ok in ['$repo/releases/tag/v1.0.6', 'https://www.themoviedb.org/authenticate/x']) {
        expect(mayOpen(Uri.parse(ok)), isTrue, reason: ok);
      }
      for (final no in [
        'http://github.com/sanskar-singh111/tvhome-setup/releases/tag/v1.0.6',
        'https://github.com/someone/else/releases/tag/v1.0.6',
        'https://github.com.evil.example/sanskar-singh111/tvhome-setup/releases/tag/v1.0.6',
        'https://x@github.com/sanskar-singh111/tvhome-setup/releases/tag/v1.0.6',
        '$repo/releases/tag/v1.0.6?x=1',
        '$repo/releases/tag/v1/../../../other',
        '$repo/releases',
        'https://github.com:8443/sanskar-singh111/tvhome-setup/releases/tag/v1.0.6',
        'file:///etc/hosts',
      ]) {
        expect(mayOpen(Uri.parse(no)), isFalse, reason: no);
      }
    });
  });
}
