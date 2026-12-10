// Builds small stand-in TV apps for tool/emulator_many_apps_test.dart: each has no code at all (hasCode false; its one
// activity is the framework's own android.app.Activity), a TV launcher entry (LEANBACK_LAUNCHER), a label "Test NN"
// and a coloured icon with its number, so the launcher lists it as an app like any other. Signed with the Mac's debug
// key; for the tv-preview emulator only.
//
//   dart run tool/dummy_apps.dart [count]     (default 24, into build/dummy-apps/)
//
// Needs the Android command-line tools (build-tools 34 or later and platform android-34).
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:image/image.dart' as img;

/// Package names: test.tvsetup.dummy01 and on.
const dummyPrefix = 'test.tvsetup.dummy';

String dummyPackage(int i) => '$dummyPrefix${i.toString().padLeft(2, '0')}';

Future<void> main(List<String> args) async {
  final count = args.isEmpty ? 24 : int.parse(args.first);
  final sdk = Platform.environment['ANDROID_HOME'] ?? '/opt/homebrew/share/android-commandlinetools';
  final tools = (Directory('$sdk/build-tools').listSync().map((d) => d.path).toList()..sort()).last;
  final androidJar = '$sdk/platforms/android-34/android.jar';
  final keystore = '${Platform.environment['HOME']}/.android/debug.keystore';
  final out = Directory('build/dummy-apps')..createSync(recursive: true);
  final work = Directory.systemTemp.createTempSync('dummy-apps');

  Future<void> run(String exe, List<String> a) async {
    final r = await Process.run(exe, a);
    if (r.exitCode != 0) throw StateError('$exe ${a.join(' ')}\n${r.stdout}\n${r.stderr}');
  }

  for (var i = 1; i <= count; i++) {
    final n = i.toString().padLeft(2, '0');
    final dir = Directory('${work.path}/$n')..createSync();
    Directory('${dir.path}/res/drawable-xhdpi').createSync(recursive: true);
    // A colour of its own round the hue circle, its number in white.
    final icon = img.Image(width: 192, height: 192);
    final c = <num>[0, 0, 0];
    img.hsvToRgb(i * 49.3 % 360, 0.62, 0.86, c); // degrees in, 0 to 1 out
    img.fill(icon, color: img.ColorRgb8((c[0] * 255).round(), (c[1] * 255).round(), (c[2] * 255).round()));
    img.drawString(icon, n, font: img.arial48, x: 64, y: 72, color: img.ColorRgb8(255, 255, 255));
    File('${dir.path}/res/drawable-xhdpi/icon.png').writeAsBytesSync(img.encodePng(icon));
    File('${dir.path}/AndroidManifest.xml').writeAsStringSync('''<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="${dummyPackage(i)}">
  <uses-feature android:name="android.software.leanback" android:required="false" />
  <uses-feature android:name="android.hardware.touchscreen" android:required="false" />
  <application android:label="Test $n" android:icon="@drawable/icon" android:hasCode="false">
    <activity android:name="android.app.Activity" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LEANBACK_LAUNCHER" />
      </intent-filter>
    </activity>
  </application>
</manifest>
''');
    await run('$tools/aapt2', ['compile', '--dir', '${dir.path}/res', '-o', '${dir.path}/res.zip']);
    await run('$tools/aapt2', [
      'link', '-o', '${dir.path}/unsigned.apk', '-I', androidJar, '--manifest', '${dir.path}/AndroidManifest.xml',
      '--min-sdk-version', '21', '--target-sdk-version', '31', '${dir.path}/res.zip', //
    ]);
    await run('$tools/zipalign', ['-f', '4', '${dir.path}/unsigned.apk', '${dir.path}/aligned.apk']);
    await run('$tools/apksigner', [
      'sign', '--ks', keystore, '--ks-pass', 'pass:android', '--ks-key-alias', 'androiddebugkey',
      '--out', '${out.path}/${dummyPackage(i)}.apk', '${dir.path}/aligned.apk', //
    ]);
  }
  work.deleteSync(recursive: true);
  print('$count apps in ${out.path}');
}
