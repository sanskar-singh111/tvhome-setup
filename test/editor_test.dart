import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SetupEnvironment env;
  setUpAll(() async {
    env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-editor'),
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
  });

  Adjustment adj(String key) => adjustments.firstWhere((a) => a.key == key);
  Map<String, dynamic> config(EditorController e) =>
      jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;

  test('shows the theme\'s value, else the launcher\'s default', () {
    final e = EditorController(SetupController(env)); // Dusk Peaks: no dock_opacity, focus_overshoot false
    expect(e.valueOf(adj('dock_opacity')), 100);
    expect(e.valueOf(adj('columns')), 5);
    expect(e.valueOf(adj('focus_overshoot')), isTrue, reason: '"Calm focus" is on when overshoot is off');
    expect(e.unsent, isFalse, reason: 'what setup put on the TV is already there');
  });

  test('changes go into config.json, and setting a value back removes the override', () {
    final e = EditorController(SetupController(env));
    e.set(adj('columns'), 6);
    e.set(adj('focus_overshoot'), false); // Calm focus off
    expect(config(e)['columns'], 6);
    expect(config(e)['focus_overshoot'], isTrue);
    expect(config(e)['wallpaper'], isTrue, reason: 'the theme\'s own keys stay');
    expect(e.unsent, isTrue);
    e.set(adj('columns'), 5);
    e.set(adj('focus_overshoot'), true);
    expect(e.hasOverrides, isFalse);
    expect(e.unsent, isFalse);
  });

  test('each theme keeps its own changes; Reset drops them', () {
    final c = SetupController(env);
    final e = EditorController(c);
    e.set(adj('dock_opacity'), 50);
    e.chooseTheme(env.themes[1]);
    expect(e.valueOf(adj('dock_opacity')), 70, reason: 'Ruska sets 70 itself');
    e.chooseTheme(env.themes[0]);
    expect(e.valueOf(adj('dock_opacity')), 50);
    e.reset();
    expect(e.valueOf(adj('dock_opacity')), 100);
  });

  test('the draft still passes the theme checks', () {
    final e = EditorController(SetupController(env));
    for (final a in adjustments) {
      e.set(a, a.kind == AdjustKind.toggle ? !(e.valueOf(a) as bool) : a.min);
    }
    expect(e.draft().check(), isEmpty);
  });

  test('without a TV, Put on TV says so in plain words', () async {
    final e = EditorController(SetupController(env));
    e.set(adj('columns'), 7);
    await e.putOnTv();
    expect(e.send, SendState.failed);
    expect(e.sendMessage, contains('isn\'t connected'));
    expect(e.unsent, isTrue);
  });
}
