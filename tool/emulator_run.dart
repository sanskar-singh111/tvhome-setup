// ignore_for_file: avoid_print
// End-to-end run of the core against an emulator (never a real TV): connect and wait for Allow, read the model and the
// playback guard, make every planned change, apply the theme again (nothing should be sent), then Undo everything.
//
//   dart run tool/emulator_run.dart <host> <port> <key folder> [theme id] [--pem <adb key>] [--keep]
//
// It uses the same Installer the app uses, so what passes here is what the app does.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_adb/adb_crypto.dart';
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/adb/tv_link.dart';
import 'package:tvsetup/core/device_profile.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/playback_guard.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/core/theme_choice.dart';
import 'package:tvsetup/core/theme_pack.dart';

ThemePack theme(String id) {
  final base = 'assets/themes/$id';
  return ThemePack(
    ThemeManifest.fromJson(jsonDecode(File('$base/manifest.json').readAsStringSync()) as Map<String, dynamic>),
    {
      'config.json': File('$base/config.json').readAsBytesSync(),
      'wallpaper.jpg': File('$base/wallpaper.jpg').readAsBytesSync(),
    },
  );
}

/// An adb PEM key (PKCS#8, as adb writes it), for emulators that already trust one. Same reader as Phase 0.
AdbCrypto pemKey(String path) {
  final body = File(path).readAsLinesSync().where((l) => !l.startsWith('-----')).join();
  final top = ASN1Parser(base64.decode(body)).nextObject() as ASN1Sequence;
  final inner = (top.elements![2] as ASN1OctetString).valueBytes!;
  final n = (ASN1Parser(inner).nextObject() as ASN1Sequence).elements!.map((e) => (e as ASN1Integer).integer!).toList();
  return AdbCrypto(
    keyPair: AsymmetricKeyPair(RSAPublicKey(n[1], n[2]), RSAPrivateKey(n[1], n[3], n[4], n[5])),
    adbKeyName: 'tvsetup-test',
  );
}

Future<void> main(List<String> a) async {
  final pem = a.indexOf('--pem');
  final crypto = pem >= 0 ? pemKey(a[pem + 1]) : null;
  a = [
    for (var i = 0; i < a.length; i++)
      if (pem < 0 || (i != pem && i != pem + 1)) a[i],
  ];
  final sw = Stopwatch()..start();
  void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(6)}s] $s');
  final keys = Directory(a[2]);
  // Without --pem: a key kept in memory for this run only, so emulator keys never land in your Keychain.
  final link = TvLink(
    a[0],
    int.parse(a[1]),
    crypto ?? (await KeyStore(secrets: MemorySecretStore(), legacyFolder: keys).load()).crypto,
  );
  say('fingerprint ${link.fingerprint}');
  link.states.listen((s) => say('link $s'));
  if (!await link.open()) {
    say('not connected: ${link.state}');
    exit(2);
  }
  final launcher = LauncherInfo.fromJson(File('assets/launcher/launcher.json').readAsStringSync());
  final apk = Uint8List.fromList(File('assets/launcher/launcher.apk').readAsBytesSync());
  final info = DeviceInfo.parse(await link.run(DeviceInfo.command(launcher.package)));
  final profile = DeviceProfile(info, launcher);
  say('model ${info.displayName}, Android ${info.android}, sdk ${info.sdk}, firmware ${info.firmwareLine}');
  say('home ${info.homeComponent}, stock ${profile.stockLauncher}, launcher ${info.installedLauncherVersion}');
  for (final c in profile.capabilities) {
    say('  ${c.support.name.padRight(7)} ${c.title}: ${c.detail}');
  }
  final p = Playback.parse(await link.run(Playback.command));
  say('playback: front ${p.front}, media ${p.media}, inputs ${p.tvSessions}, block ${p.block}');

  final log = SetupLog();
  final copy = a.contains('--copy-theme');
  final t = theme(a.length > 3 && !a[3].startsWith('--') ? a[3] : 'dusk-peaks');
  // The launcher of the same family that's Home now (com.gathin.tvhome): checked before and after, never touched.
  final old = profile.previousLauncher ?? (LauncherInfo.others.intersection(info.packages).firstOrNull);
  Future<Map<String, String>> oldTheme() async => old == null
      ? const {}
      : {
          for (final e
              in ((await Installer(
                        tv: link,
                        profile: profile,
                        launcher: launcher,
                        apk: apk,
                        theme: null,
                        backupFolder: Directory('${keys.path}/backups'),
                        log: SetupLog(),
                      ).remoteSumsOf(Installer.themeDirOf(old))) ??
                      const <String, String>{})
                  .entries)
            e.key: e.value,
        };
  Future<String> oldState() async => old == null
      ? 'none'
      : '${(await link.run('pm list packages -e $old | grep -c "^package:$old\$"; pm list packages -d $old | grep -c "^package:$old\$"')).trim().replaceAll('\n', ' enabled, ')} disabled';
  final oldBefore = await oldTheme();
  say('old launcher $old: ${oldBefore.length} theme files, ${await oldState()}');
  final keeping = copy && old != null ? ExistingPictures.from(oldBefore, const [], fromLauncher: old) : null;
  final installer = Installer(
    tv: link,
    profile: profile,
    launcher: launcher,
    apk: apk,
    theme: copy ? null : t,
    backupFolder: Directory('${keys.path}/backups'),
    log: log,
  );
  final plan = installer.plan(remoteSums: await installer.remoteSums(), keeping: keeping);
  say(
    'plan: ${plan.map((c) => c.id).join(', ')}${copy ? ' (keeping your theme: copy it)' : ' (theme ${t.manifest.id})'}',
  );
  for (final c in plan) {
    final s = Stopwatch()..start();
    try {
      await installer.runStep(c.id);
      say('ok   ${c.title} (${s.elapsedMilliseconds} ms)');
    } on StepFailed catch (e) {
      say('FAIL ${c.title}: $e');
      log.lines.forEach(print);
      exit(1);
    }
  }
  final mid = DeviceInfo.parse(await link.run(DeviceInfo.command(launcher.package)));
  say('after setup: home ${mid.homeComponent}, new launcher ${mid.installedLauncherVersion}, old ${await oldState()}');
  say('a11y now: ${(await link.run('settings get secure enabled_accessibility_services')).trim()}');
  final mine = await installer.remoteSums() ?? const {};
  if (copy) {
    final copied = {
      for (final e in oldBefore.entries)
        if (Installer.themeOwned(e.key) && e.key != 'theme_revision') e.key: e.value,
    };
    final wrong = copied.keys.where((n) => mine[n] != copied[n]).toList();
    say(
      wrong.isEmpty
          ? 'new launcher has all ${copied.length} files of your theme, checksums equal'
          : 'new launcher theme differs in ${wrong.length} files',
    );
  } else {
    say('new launcher theme: ${mine.keys.where(Installer.managed).toList()}');
  }
  final oldMid = await oldTheme();
  say('old launcher theme during: ${_same(oldBefore, oldMid)}');
  if (a.contains('--shot')) {
    say('SHOT');
    await Future<void>.delayed(const Duration(seconds: 6));
  }

  if (a.contains('--keep')) {
    log.lines.forEach(print);
    await link.close();
    return;
  }
  final b = await installer.readBackup();
  for (final l in installer.undoPlan(b!, removeLauncher: true)) {
    say('undo plan: $l');
  }
  final s = Stopwatch()..start();
  await installer.undoEverything(removeLauncher: true);
  say('ok   Undo everything (${s.elapsedMilliseconds} ms)');
  final after = DeviceInfo.parse(await link.run(DeviceInfo.command(launcher.package)));
  say(
    'after undo: home ${after.homeComponent}, new launcher ${after.installedLauncherVersion ?? 'removed'}, '
    'old ${await oldState()}, a11y ${(await link.run('settings get secure enabled_accessibility_services')).trim()}',
  );
  say('old launcher theme after undo: ${_same(oldBefore, await oldTheme())}');
  print('\n--- log ---');
  log.lines.forEach(print);
  await link.close();
}

String _same(Map<String, String> a, Map<String, String> b) {
  final differ = {...a.keys, ...b.keys}.where((n) => a[n] != b[n]).toList();
  return differ.isEmpty ? 'all ${a.length} files unchanged' : '${differ.length} files CHANGED: ${differ.take(5)}';
}
