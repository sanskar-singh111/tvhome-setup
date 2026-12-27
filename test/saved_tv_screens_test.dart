@Tags(['golden'])
library;

// The screens of a saved TV, driven through the real app against fake TVs on a fake network (support/sh_tv.dart): the
// choice of TVs, the editor that opens before the TV answers, the few times it interrupts, Update the TV's launcher,
// and Check for updates. Rendered to test/goldens/, as in screens_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/saved_tvs.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/update_check.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/editor_screen.dart';
import 'package:tvsetup/editor/saved_tv_ui.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/setup/setup_flow.dart';
import 'package:tvsetup/ui/a11y.dart';
import 'package:tvsetup/ui/form_factor.dart';

import 'core_test.dart' show deviceDump;
import 'support/fonts.dart';
import 'support/sh_tv.dart';
import 'support/studio_theme.dart';

void main() {
  const desktop = Size(1440, 900), phone = Size(412, 915), small = Size(360, 640), short = Size(960, 640);
  const living = '192.168.1.50', bedroom = '192.168.1.51';
  late List<ThemePack> themes;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
  });

  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 14; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> golden(WidgetTester t, String name) async {
    expect(t.takeException(), isNull);
    await expectLater(find.byType(TvSetupApp), matchesGoldenFile('goldens/$name.png'));
  }

  SetupEnvironment env(ShNetwork net, Directory folder, {UpdateGet? updates}) => SetupEnvironment(
    supportFolder: folder,
    secrets: MemorySecretStore(),
    launcher: LauncherInfo.current,
    launcherApk: Uint8List(1),
    themes: themes,
    openLink: net.open,
    scan: net.scan,
    updates: updates ?? UpdateCheck.httpGet,
    fixedTime: DateTime(2026, 11, 9, 20, 15),
  );

  /// A device that set up the living room's TV, with its theme read; and the bedroom's when [two].
  Future<(ShNetwork, Directory)> device(WidgetTester t, {bool two = false}) async => (await t.runAsync(() async {
    final net = ShNetwork(), folder = Directory.systemTemp.createTempSync('tvsetup-phone');
    net.at[living] = ShTv(home: 'com.gathin.tvhome/.MainActivity')
      ..put('com.gathin.tvhome', studioTheme())
      ..identify(serial: 'MOOQ3SERIAL00017', androidId: 'a1b2c3d4e5f60718', name: 'Living room');
    if (two) net.at[bedroom] = ShTv()..identify(serial: 'MOOQ3SERIAL00042', androidId: '18f7e6d5c4b3a291');
    net.trusting.addAll(net.at.values);
    for (final host in [...net.at.keys].reversed) {
      final c = SetupController(env(net, folder));
      await c.connect(FoundTv(host: host, port: 5555, name: 'TV', by: FoundBy.typed));
      await c.goReview();
      await c.makeChanges();
      expect(c.step, SetupStep.done, reason: c.failure);
      c.openEditor();
      final e = EditorController(c);
      expect(await e.loadFromTv(), isTrue);
      e.dispose();
      c.dispose();
    }
    final s = SavedTvs(folder);
    for (final tv in s.all) {
      s.put(tv.copyWith(lastUsed: tv.host == living ? DateTime(2026, 11, 8, 19) : DateTime(2026, 9, 3, 12)));
    }
    return (net, folder);
  }))!;

  /// The app opens, as main() opens it: nothing but the environment.
  Future<SetupController> launch(WidgetTester t, SetupEnvironment env, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(
      TvSetupApp(
        key: UniqueKey(),
        env: env,
        a11y: const A11yPrefs(reduceMotion: true),
        formFactor: size.width < 600 ? FormFactor.phone : null,
      ),
    );
    await t.runAsync(() async {
      final context = t.element(find.byType(TvSetupApp));
      for (final p in themes) {
        await precacheImage(wallpaperOf(p), context);
      }
    });
    await settle(t);
    final flow = find.byType(SetupFlow).evaluate();
    return flow.isEmpty
        ? t.widget<EditorScreen>(find.byType(EditorScreen)).e.setup
        : (flow.first.widget as SetupFlow).c;
  }

  EditorController editorOf(WidgetTester t) => t.widget<EditorScreen>(find.byType(EditorScreen)).e;

  /// The badge's dot and what it says.
  (TvDot, String) badge(WidgetTester t) {
    final b = find.byType(TvStatusBadge);
    final dot = tvStatus(t.widget<TvStatusBadge>(b).e.setup).dot;
    expect(
      find.descendant(
        of: b,
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.decoration == BoxDecoration(color: dot.color, shape: BoxShape.circle),
        ),
      ),
      findsOneWidget,
    );
    return (dot, t.widget<Text>(find.descendant(of: b, matching: find.byType(Text))).data!);
  }

  Future<void> more(WidgetTester t) async {
    await t.tap(find.bySemanticsLabel('More'));
    await settle(t);
  }

  for (final (prefix, size) in [('', desktop), ('p', phone)]) {
    final isPhone = size == phone;

    testWidgets('${prefix}32 Your TVs, then the editor before the TV answers, then connected', (t) async {
      final (net, folder) = await device(t, two: true);
      final tvs = {...net.at};
      net.at.clear();
      final c = await launch(t, env(net, folder), size);
      expect(find.text('Your TVs'), findsOneWidget);
      expect(find.text('Xiaomi MiTV-MOOQ3, used yesterday'), findsOneWidget);
      expect(find.text('Used on 3 Sep'), findsOneWidget);
      await golden(t, '${prefix}32-your-tvs');

      await t.tap(isPhone ? find.bySemanticsLabel('Forget Living room') : find.text('Forget').first);
      await settle(t);
      await golden(t, '${prefix}32b-forget');
      await t.tap(find.text('Cancel'));
      await settle(t);
      expect(c.saved.all, hasLength(2));

      await t.tap(find.text('Living room'));
      await until(
        t,
        () => find.text('Living room wasn\'t found').evaluate().isNotEmpty && editorOf(t).tvLoad == TvLoad.saved,
      );
      await settle(t);
      await golden(t, '${prefix}33-tv-not-found');
      await t.tap(find.text('Keep editing'));
      await settle(t);
      expect(badge(t), (TvDot.off, 'Living room'));
      expect(find.bySemanticsLabel('Living room, TV not found'), findsOneWidget);
      expect(find.text('Put on TV'), findsOneWidget, reason: 'nothing is claimed before the TV is read');
      expect(editorOf(t).tvLoad, TvLoad.saved);
      await golden(t, '${prefix}33b-editor-before-the-tv');

      // The badge says so, and tapping it tries again.
      net.at.addAll(tvs);
      await t.tap(find.byType(TvStatusBadge));
      await settle(t);
      await t.tap(find.text('Try again'));
      await until(t, () => editorOf(t).tvLoad == TvLoad.ready);
      await settle(t);
      expect(badge(t), (TvDot.on, 'Living room'));
      expect(find.bySemanticsLabel('Living room, Connected'), findsOneWidget);
      expect(find.text('Up to date'), findsOneWidget);
      expect(find.text('Put on TV'), findsNothing);
      if (isPhone) {
        await more(t);
        await golden(t, 'p34-more');
      } else {
        await golden(t, '34-editor-saved-tv');
      }
      // Back to the choice: from the badge on the desktop, from More on a phone.
      await t.tap(isPhone ? find.text('Your TVs') : find.byType(TvStatusBadge));
      await settle(t);
      expect(c.picking, isTrue);
      expect(c.connected, isFalse);
      expect(t.takeException(), isNull);
    });

    testWidgets('${prefix}35 it interrupts only for Allow, and for a TV that changed', (t) async {
      final (net, folder) = await device(t);
      net.trusting.clear();
      net.allow = Completer<bool>();
      await launch(t, env(net, folder), size);
      await until(
        t,
        () =>
            find.text('Press Allow on your TV').evaluate().isNotEmpty &&
            find.text('Press Allow on your TV.').evaluate().isNotEmpty &&
            editorOf(t).tvLoad == TvLoad.saved,
      );
      await settle(t);
      expect(badge(t).$1, TvDot.waiting);
      await golden(t, '${prefix}35-allow-again');
      net.at[living]!.firmware = '5678';
      net.allow.complete(true);
      // The dialog goes by itself, and the next thing the TV needs takes its place.
      await until(t, () => find.textContaining('Its firmware was updated.').evaluate().isNotEmpty);
      await settle(t);
      await golden(t, '${prefix}36-tv-changed');
      await t.tap(find.text('Check the TV'));
      await until(t, () => find.text('Changed since last time').evaluate().isNotEmpty);
      await settle(t);
      await golden(t, '${prefix}36b-model-check-changed');
    });

    testWidgets('${prefix}37 Update the TV\'s launcher', (t) async {
      final (net, folder) = await device(t);
      final tv = net.at[living]!..version = '2.0';
      final s = SavedTvs(folder);
      s.put(
        s.all.single.copyWith(
          info: DeviceInfo.parse(deviceDump(home: tv.home, launcherLine: '    versionName=2.0')),
        ),
      );
      final c = await launch(t, env(net, folder), size);
      await until(t, () => editorOf(t).tvLoad == TvLoad.ready);
      await settle(t);
      if (isPhone) {
        await more(t);
        await t.tap(find.text('Update the TV\'s launcher'));
      } else {
        await t.tap(find.text('Update launcher'));
      }
      await settle(t);
      await golden(t, '${prefix}37-update-launcher');
      await t.tap(find.text('Update'));
      await until(t, () => find.text('The TV\'s launcher is updated').evaluate().isNotEmpty);
      await settle(t);
      expect(tv.version, LauncherInfo.current.versionName);
      expect(c.canUpdateLauncher, isFalse);
      await t.tap(find.text('Close'));
      await settle(t);
      expect(find.text('Update launcher'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('${prefix}38 Check for updates', (t) async {
      final (net, folder) = await device(t);
      var asked = 0;
      ({int status, String body}) answer = (status: 200, body: jsonEncode({'tag_name': 'v9.1.0'}));
      final e = env(
        net,
        folder,
        updates: (_) async {
          asked++;
          return answer;
        },
      );
      await launch(t, e, size);
      await until(t, () => editorOf(t).tvLoad == TvLoad.ready);
      await settle(t);
      expect(asked, 0, reason: 'never by itself');
      Future<void> check() async {
        if (isPhone) {
          await more(t);
          await t.ensureVisible(find.text('Check for updates'));
        } else {
          await t.tap(find.text('Credits and privacy'));
        }
        await settle(t);
        await t.tap(find.text('Check for updates'));
        await settle(t);
      }

      await check();
      expect(asked, 1);
      expect(find.text('Version 9.1.0 is out'), findsOneWidget);
      await golden(t, '${prefix}38-update-found');
      await t.tap(find.text('Close'));
      await settle(t);
      answer = (status: 200, body: jsonEncode({'tag_name': 'v$tvSetupVersion'}));
      await check();
      expect(find.text('You have the latest version'), findsOneWidget);
      await t.tap(find.text('Close'));
      await settle(t);
      answer = (status: 503, body: '');
      await check();
      expect(find.text('Try again'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  for (final (name, size) in [('the smallest phone', small), ('the shortest window', short)]) {
    testWidgets('everything fits on $name', (t) async {
      final (net, folder) = await device(t, two: true);
      final tvs = {...net.at};
      net.at.clear();
      final c = await launch(t, env(net, folder), size);
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('Living room'));
      await t.tap(find.text('Living room'));
      await until(t, () => find.text('Living room wasn\'t found').evaluate().isNotEmpty);
      await settle(t);
      expect(t.takeException(), isNull);
      net.at.addAll(tvs);
      tvs[living]!.version = '2.0';
      c.saved.put(
        c.saved
            .byId(c.current!.id)!
            .copyWith(
              info: DeviceInfo.parse(deviceDump(home: tvs[living]!.home, launcherLine: '    versionName=2.0')),
            ),
      );
      c.current = c.saved.byId(c.current!.id);
      await t.tap(find.text('Try again'));
      await until(t, () => c.canUpdateLauncher && editorOf(t).tvLoad == TvLoad.ready);
      await settle(t);
      expect(t.takeException(), isNull);
      if (size == small) {
        await more(t);
        expect(t.takeException(), isNull);
      }
      final update = find.textContaining(RegExp('^Update (launcher|the TV\'s launcher)\$'));
      await t.ensureVisible(update);
      await settle(t);
      await t.tap(update);
      await settle(t);
      expect(find.text('Update the TV\'s launcher?'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
