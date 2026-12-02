// Frame times of the whole editor while the dock is edited, against an Adjust change (where the editor already is),
// on the desktop layout and the phone's, with the TV's app pictures. Not part of the test suite: it times this machine.
//
//   flutter test tool/dock_frames_test.dart
//
// Each change is made the way the Dock page makes it (EditorController), then one frame is built and painted as in
// the app (build) and the whole window rasterized on the CPU (raster; a real build rasterizes on the GPU, so this is
// the pessimistic side). A focus glide after picking an app is timed frame by frame.
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/dock_page.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/editor_screen.dart';
import 'package:tvsetup/editor/mini_apps.dart';
import 'package:tvsetup/setup/setup_controller.dart';
import 'package:tvsetup/ui/form_factor.dart';

import '../test/support/app_pictures.dart';
import '../test/support/fonts.dart';

void main() {
  // Outside the tests' fake clock: assets read there only finish in the first test.
  late List<ThemePack> themes;
  setUpAll(() async {
    await loadFonts();
    themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
  });
  for (final (name, size, ff) in [
    ('desktop', const Size(1440, 900), FormFactor.wide),
    ('phone', const Size(412, 915), FormFactor.phone),
  ]) {
    testWidgets('dock edits on the $name editor', (t) async {
      // The wallpapers decode afresh: a picture still loading from the other layout's run would never finish here.
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final env = SetupEnvironment(
        supportFolder: Directory.systemTemp.createTempSync('tvsetup-dock-frames'),
        secrets: MemorySecretStore(),
        launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
        launcherApk: Uint8List(1),
        themes: themes,
        fixedTime: DateTime(2026, 12, 2, 20, 15),
      );
      final c = SetupController(env)
        ..editing = true
        ..homeApps = MiniApps.demoApps;
      c.appArt = (await t.runAsync(() => appPictures(MiniApps.forTv(MiniApps.demoApps))))!;
      await t.pumpWidget(TvSetupApp(env: env, controller: c, formFactor: ff));
      await t.runAsync(() async {
        for (final th in themes) {
          await precacheImage(MemoryImage(th.files['wallpaper.jpg']!), t.element(find.byType(TvSetupApp)));
        }
      });
      Future<void> idle([int n = 40]) async {
        for (var i = 0; i < n; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await t.pump(const Duration(milliseconds: 16));
        }
      }

      await idle();
      final e = t.widget<EditorScreen>(find.byType(EditorScreen)).e;

      final groups = <String, List<double>>{}, rasters = <String, List<double>>{};
      Future<void> frame(String group, [void Function()? change]) async {
        change?.call();
        final sw = Stopwatch()..start();
        await t.pump(const Duration(milliseconds: 16));
        (groups[group] ??= []).add(sw.elapsedMicroseconds / 1000);
        final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
        final r = await t.runAsync(() async {
          final s = Stopwatch()..start();
          final img = await layer.toImage(Offset.zero & size, pixelRatio: 2);
          img.dispose();
          return s.elapsedMicroseconds / 1000;
        });
        (rasters[group] ??= []).add(r!);
      }

      final opacity = adjustments.firstWhere((a) => a.key == 'dock_opacity');
      for (final round in [1, 2]) {
        groups.clear();
        rasters.clear();
        e.showPage(EditorPage.theme);
        await idle(10);
        for (final o in [30, 45, 60, 75, 90, 100]) {
          await frame('adjust (where it is)', () => e.set(opacity, o));
        }
        for (var i = 1; i <= 6; i++) {
          await frame('line, Theme page shown', () => e.setLines('com.netflix.ninja', ['Line $i']));
        }
        for (final s in glowSwatches.take(6)) {
          await frame('glow, Theme page shown', () => e.setGlow(e.dock.first, s));
        }
        await idle(10);
        for (var i = 0; i < 6; i++) {
          await frame('reorder, Theme page', () => e.moveInDock(i % 4, i % 4 + 1));
        }
        await idle(10);
        if (ff.isPhone) {
          // The Dock tab: the sheet rises on the Dock page.
          await t.tap(find.text('Dock'));
          await frame('open the Dock page');
          await idle(20);
        } else {
          await frame('open the Dock page', () => e.showPage(EditorPage.dock));
        }
        await idle(10);
        for (var i = 0; i < 6; i++) {
          await frame('reorder', () => e.moveInDock(i % 4, i % 4 + 1));
        }
        await idle(10);
        e.pick(e.dock[2]);
        for (var i = 0; i < 40; i++) {
          await frame('pick: focus glide');
        }
        for (final s in glowSwatches.take(6)) {
          await frame('glow colour', () => e.setGlow(e.picked!, s));
        }
        await idle(10);
        const line = 'Still watching?';
        for (var i = 1; i <= line.length; i++) {
          await frame('typing a line', () => e.setLines(e.picked!, [line.substring(0, i)]));
        }
        // A row dragged down the list (on a phone after touch and hold), frame by frame, then let go.
        final row = find.byType(DockRow).first;
        if (row.evaluate().isNotEmpty && t.getRect(row).bottom < size.height) {
          final from = t.getCenter(row);
          final g = await t.startGesture(from, kind: ff.isPhone ? PointerDeviceKind.touch : PointerDeviceKind.mouse);
          if (ff.isPhone) await t.pump(const Duration(milliseconds: 600));
          for (var i = 1; i <= 30; i++) {
            await g.moveTo(from + Offset(0, 6.0 * i));
            await frame('dragging a row');
          }
          await g.up();
          await frame('let go');
          await idle(20);
        }
        // Scrolling the page.
        final list = find.byType(Scrollable).last;
        final top = t.getCenter(list);
        final s = await t.startGesture(top);
        for (var i = 1; i <= 30; i++) {
          await s.moveTo(top - Offset(0, 8.0 * i));
          await frame('scrolling the page');
        }
        await s.up();
        await idle(20);
        await frame('add an app', () => e.addToDock(e.notInDock.first.package));
        await frame('take it out', () => e.removeFromDock(e.dock.last));
        e.setGlow(e.picked!, const Color(0xFF1DB954));
        e.reset();
        await idle(10);
        if (round == 1) continue;
        String sum(List<double> v) {
          final s = [...v]..sort();
          return 'avg ${(s.reduce((a, b) => a + b) / s.length).toStringAsFixed(2)} '
              'p95 ${s[((s.length - 1) * 0.95).round()].toStringAsFixed(2)} max ${s.last.toStringAsFixed(2)}';
        }

        print('$name editor (${size.width.toInt()} x ${size.height.toInt()} at 2x), ms per frame:');
        for (final g in groups.keys) {
          final b = groups[g]!;
          print(
            '  ${g.padRight(22)} ${b.length.toString().padLeft(3)} frames  build ${sum(b)}  '
            'over 8: ${b.where((x) => x > 8).length}   raster (CPU) ${sum(rasters[g]!)}',
          );
        }
      }
      await t.pumpWidget(const SizedBox());
      await idle(10);
      exitCode = 0;
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
