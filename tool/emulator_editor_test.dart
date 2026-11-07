// The editor's Put on TV against an emulator (never a real TV), through the app's own controllers: connect, Model
// check, open the editor, change settings, Put on TV, then check on the emulator what arrived. Run as a Flutter test so
// the controllers (which use Flutter's foundation library) run as they do in the app:
//
//   EMU_HOST=127.0.0.1 EMU_PORT=5561 EMU_PEM=<adb key the emulator trusts> \
//     flutter test tool/emulator_editor_test.dart
//
// It changes the emulator's theme; put the emulator's own theme back afterwards.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/discovery.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'emulator_run.dart' show pemKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Put on TV on the emulator', () async {
    final env0 = Platform.environment;
    final host = env0['EMU_HOST'] ?? '127.0.0.1', port = int.parse(env0['EMU_PORT'] ?? '5561');
    final sw = Stopwatch()..start();
    void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');

    final secrets = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(pemKey(env0['EMU_PEM']!));
    final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
    final env = SetupEnvironment(
      supportFolder: Directory.systemTemp.createTempSync('tvsetup-emu-editor'),
      secrets: secrets,
      launcher: launcher,
      launcherApk: File('assets/launcher/launcher.apk').readAsBytesSync(),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );

    final c = SetupController(env);
    await c.connect(FoundTv(host: host, port: port, name: 'emulator', by: FoundBy.typed));
    say('connected ${c.connected}, model ${c.profile?.info.displayName}, playback ${c.playback?.block ?? 'clear'}');
    expect(c.connected, isTrue);

    // A second connection, only for reading back what arrived.
    final check = TvLink(host, port, pemKey(env0['EMU_PEM']!));
    expect(await check.open(), isTrue);
    Future<Map<String, dynamic>> tvConfig() async =>
        jsonDecode(await check.run('cat ${launcher.themeDir}/config.json')) as Map<String, dynamic>;
    Future<String> tvSum(String name) async =>
        (await check.run('md5sum ${launcher.themeDir}/$name')).split(' ').first.trim();

    c.openEditor();
    final e = EditorController(c);
    Adjustment adj(String key) => adjustments.firstWhere((a) => a.key == key);

    // 1. Settings on the default theme.
    say('theme ${e.theme.manifest.id}, unsent ${e.unsent}');
    e.set(adj('columns'), 6);
    e.set(adj('dock_opacity'), 50);
    e.set(adj('always_show_names'), true);
    expect(e.unsent, isTrue);
    var t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV (settings): ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms ${e.sendMessage ?? ''}');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    expect(e.unsent, isFalse);
    final cfg = await tvConfig();
    say(
      'TV config: columns ${cfg['columns']}, dock_opacity ${cfg['dock_opacity']}, '
      'always_show_names ${cfg['always_show_names']}, focus_overshoot ${cfg['focus_overshoot']}',
    );
    expect([cfg['columns'], cfg['dock_opacity'], cfg['always_show_names']], [6, 50, true]);
    expect(await tvSum('wallpaper.jpg'), md5.convert(e.theme.files['wallpaper.jpg']!).toString());
    await Future<void>.delayed(const Duration(seconds: 4));
    say('SHOT settings');
    await Future<void>.delayed(const Duration(seconds: 3));

    // 2. The other theme, untouched.
    e.chooseTheme(env.themes[1]);
    expect(e.unsent, isTrue);
    t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV (${e.theme.manifest.id}): ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms');
    expect(e.send, SendState.sent, reason: e.sendMessage);
    final cfg2 = await tvConfig();
    say('TV config: dock_opacity ${cfg2['dock_opacity']}, columns ${cfg2['columns']}');
    expect(cfg2['dock_opacity'], 70);
    expect(cfg2.containsKey('columns'), isFalse);
    expect(await tvSum('wallpaper.jpg'), md5.convert(env.themes[1].files['wallpaper.jpg']!).toString());
    await Future<void>.delayed(const Duration(seconds: 4));
    say('SHOT ruska');
    await Future<void>.delayed(const Duration(seconds: 3));

    // 3. Back to the first theme: its changes were kept, and only what differs is sent.
    e.chooseTheme(env.themes[0]);
    expect(e.valueOf(adj('columns')), 6);
    t0 = sw.elapsedMilliseconds;
    await e.putOnTv();
    say('put on TV (back to ${e.theme.manifest.id}): ${e.send.name} in ${sw.elapsedMilliseconds - t0} ms');
    expect((await tvConfig())['columns'], 6);

    say('log tail: ${c.log.lines.reversed.take(3).toList().reversed.join(' | ')}');

    await check.close();
    c.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
