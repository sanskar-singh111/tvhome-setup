// A photo of the person's own as the wallpaper and the app opened again, against tv-preview (never a real TV): the
// whole app as main() opens it, over a real connection. The photo isn't kept on this computer, so the editor opens
// without it and reads it from the TV; the mini TV must then show it and the Wallpaper page say whose it is. The same
// on a fake TV: test/own_photo_reopen_test.dart.
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> [EMU_SHOT=<png>] \
//     flutter test tool/emulator_own_photo_test.dart
//
// It refuses anything but the tv-preview emulator, and a TV that already has this app's backup or launcher; it ends in
// Undo everything, with TV Studio's launcher Home again and its files as they were. The network is never searched.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/editor_screen.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/ui/a11y.dart';

import '../test/support/fonts.dart';
import '../test/support/own_photo.dart';
import '../test/support/photos.dart';
import 'emulator_run.dart' show pemKey;

void main() {
  testWidgets('my own photo comes back from the TV when the app opens again', (t) async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final key = pemKey(env0['EMU_PEM']!);
    await loadFonts();
    final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
    final apk = File('assets/launcher/launcher.apk').readAsBytesSync();
    final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
    final support = Directory.systemTemp.createTempSync('own-photo');
    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(key);
    SetupEnvironment env() => SetupEnvironment(
      supportFolder: support,
      secrets: secrets,
      launcher: launcher,
      launcherApk: apk,
      themes: themes,
      scan: () => const Stream.empty(),
    );
    const studio = 'com.gathin.tvhome';
    final check = TvLink(host, port, key);
    Future<Map<String, String>> studioSums() async {
      final dir = Installer.themeDirOf(studio);
      return Installer.parseSums(await check.run(Installer.sumsCommand(dir)), dir) ?? {};
    }

    late final Map<String, String> studio0;
    await t.runAsync(() async {
      expect(await check.open(), isTrue);
      expect(await check.run('getprop ro.product.model'), contains('sdk_google_atv'), reason: 'not tv-preview');
      expect((await check.run('cat ${Backup.remotePath} 2>/dev/null')).trim(), isEmpty, reason: 'a backup is there');
      expect((await check.run('pm path ${launcher.package}')).trim(), isEmpty, reason: 'the launcher is there');
      studio0 = await studioSums();
    });

    SetupController? undo;
    try {
      await t.runAsync(() async {
        final c = undo = SetupController(env());
        await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
        await c.goReview();
        expect(c.step, SetupStep.review, reason: c.checkError);
        await c.makeChanges();
        expect(c.failure, isNull);
        c.openEditor();
        final e = EditorController(c);
        expect(await e.loadFromTv(), isTrue, reason: e.loadProblem);
        e.chooseTheme(c.themes.firstWhere((x) => x.manifest.id == 'glass'));
        await e.usePhoto(testPhoto());
        await e.putOnTv();
        expect(e.send, SendState.sent, reason: e.sendMessage);
        e.dispose();
        print('put on tv-preview: the glass theme with a test photo');
      });

      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (var i = 1; i <= 3; i++) {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(TvSetupApp(key: UniqueKey(), env: env(), a11y: const A11yPrefs(reduceMotion: true)));
        await pumpUntil(t, () => find.byType(EditorScreen).evaluate().isNotEmpty);
        final e = t.widget<EditorScreen>(find.byType(EditorScreen)).e;
        await pumpUntil(t, () => e.tvLoad == TvLoad.ready, why: () => e.setup.log.lines.join('\n'));
        e.showPage(EditorPage.wallpaper);
        await settleFrames(t);
        final shown = await miniTvWallpaper(t);
        print('launch $i: the mini TV\'s wallpaper is ${shown.round()} of 255 bright');
        expect(shown, greaterThan(150), reason: 'the photo\'s pale sky');
        expect(find.text('Your own photo is on the TV.'), findsOneWidget);
        expect(find.text('The theme\'s own picture is on the TV.'), findsNothing);
        expect(t.takeException(), isNull);
      }
      if (env0['EMU_SHOT'] case final shot?) {
        await t.runAsync(() async {
          final image = await captureImage(t.element(find.byType(TvSetupApp)));
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(shot).writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.runAsync(() async {
        if (undo case final c?) {
          print('Undo everything: ${await c.undoEverything(removeLauncher: true) ?? 'ok'}');
          c.dispose();
        }
        expect(await studioSums(), studio0, reason: 'TV Studio\'s files');
        expect(await check.run('$homeQuery | tail -1'), startsWith('$studio/'));
        await check.run('sync');
        await check.close();
      });
      support.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
