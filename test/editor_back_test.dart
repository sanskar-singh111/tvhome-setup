// Android's Back in the editor never closes the app: it closes the phone's sheet first, then goes back to the Theme
// page, and on the top level asks "Leave the editor?". Stay keeps the editor; Leave goes back to where it was opened.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/ui/form_factor.dart';

import 'support/fonts.dart';

void main() {
  late SetupEnvironment env;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-back'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
      fixedTime: DateTime(2026, 11, 9, 20, 15),
    );
  });

  Future<SetupController> open(WidgetTester t, FormFactor f, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // Looking around without a TV; scanning stands in for a scan, so leaving never touches the network.
    final c = SetupController(env)..openDemo();
    c.scanning = true;
    addTearDown(c.dispose);
    await t.pumpWidget(TvSetupApp(env: env, controller: c, formFactor: f, bakedGlass: false));
    await settle(t);
    return c;
  }

  Future<bool> back(WidgetTester t) async {
    final handled = await t.binding.handlePopRoute();
    await settle(t);
    return handled;
  }

  testWidgets('phone: the sheet closes first, then the Theme page, then the question; Stay stays', (t) async {
    final c = await open(t, FormFactor.phone, const Size(412, 915));
    await t.tap(find.text('Dock'));
    await settle(t);
    final sheetTop = t.getRect(find.text('Dock')).top;
    expect(sheetTop, lessThan(500), reason: 'the sheet is open');

    expect(await back(t), isTrue, reason: 'Back is the editor\'s, not the app\'s');
    expect(t.getRect(find.text('Dock')).top, greaterThan(800), reason: 'the sheet closed');
    expect(find.text('Leave the editor?'), findsNothing);
    expect(c.editing, isTrue);

    expect(await back(t), isTrue);
    expect(find.text('Leave the editor?'), findsNothing, reason: 'first back to the Theme page');

    expect(await back(t), isTrue);
    expect(find.text('Leave the editor?'), findsOneWidget);
    await t.tap(find.text('Stay'));
    await settle(t);
    expect(find.text('Leave the editor?'), findsNothing);
    expect(c.editing, isTrue);

    // Back on the question itself closes it, and the editor stays.
    expect(await back(t), isTrue);
    expect(find.text('Leave the editor?'), findsOneWidget);
    expect(await back(t), isTrue);
    expect(find.text('Leave the editor?'), findsNothing);
    expect(c.editing, isTrue);
  });

  testWidgets('phone: Leave goes back to where the editor was opened from', (t) async {
    final c = await open(t, FormFactor.phone, const Size(412, 915));
    expect(await back(t), isTrue);
    expect(find.text('Leave the editor?'), findsOneWidget);
    await t.tap(find.text('Leave'));
    await settle(t);
    expect(c.editing, isFalse);
    expect(c.step, SetupStep.findTv);
  });

  testWidgets('computer and tablet: the Wallpaper page goes back to Theme, then the question', (t) async {
    final c = await open(t, FormFactor.wide, const Size(1440, 900));
    await t.tap(find.text('Wallpaper'));
    await settle(t);
    expect(find.text('Use my own photo'), findsOneWidget);
    expect(await back(t), isTrue);
    expect(find.text('Use my own photo'), findsNothing);
    expect(find.text('Leave the editor?'), findsNothing);
    expect(await back(t), isTrue);
    expect(find.text('Leave the editor?'), findsOneWidget);
    await t.tap(find.text('Stay'));
    await settle(t);
    expect(c.editing, isTrue);
  });
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}
