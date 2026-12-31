// ignore_for_file: avoid_print
// Night light's engine (launcher 2.12) on the tv-preview emulator, never a real TV, with tool/fake_xiaomi.sh in the
// part of the Xiaomi picture service: on, another picture mode, a crash, a force stop, an update, a TV that won't say
// what it shows, and (with "reboot") a restart. After each, every picture mode must be exactly as it was.
//
//   dart run tool/emulator_night_light.dart <adb key> [colours|tint|keys|fade|reboot]
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tvsetup/core/adb/tv_link.dart';

import 'emulator_run.dart' show pemKey;

const pkg = 'io.github.sanskar_singh111.tvhome', service = '$pkg/com.gathin.tvhome.NightLightService';
const fake = '/data/local/tmp/fake_xiaomi.sh', uri = 'content://$pkg.theme';
late TvLink tv;
final sw = Stopwatch()..start();
var failed = 0;

void say(String s) => print('[${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(5)}s] $s');
Future<String> sh(String c) async => (await tv.run(c, timeout: const Duration(seconds: 25))).trim();
void check(String what, bool ok, [Object? got]) {
  if (!ok) failed++;
  say('${ok ? 'ok  ' : 'FAIL'} $what${ok || got == null ? '' : ': $got'}');
}

Future<TvLink> connect(String pem) async {
  final l = TvLink('127.0.0.1', 5561, pemKey(pem));
  if (!await l.open() || !(await l.run('getprop ro.product.model')).contains('sdk_google_atv')) {
    print('not the tv-preview emulator');
    exit(2);
  }
  return l;
}

Future<String> now() => sh(
  'echo \$(for k in mode color_temperature red_gain green_gain blue_gain; do settings get global picture_\$k; done)',
);
Future<String> notes() => sh('settings get global tvsetup_night_light');
Future<String> state() async =>
    RegExp(r'"state":"([^"]+)"')
        .firstMatch(await sh('content read --uri $uri/night_light_state.json 2>/dev/null'))?[1] ??
    '';

Future<bool> tinted() async => (await sh('dumpsys window windows | grep -c "Window{.*Night light"')) != '0';

/// How Android routes keys: whether anything filters them, and which services asked to.
Future<String> keyRoute() async {
  final filter = await sh("dumpsys input | grep -iE 'InputFilterEnabled|input filter' | head -3");
  final asks = await sh("dumpsys accessibility | grep -c 'FLAG_REQUEST_FILTER_KEY_EVENTS'");
  return '$filter / $asks';
}

Future<bool> until(Future<bool> Function() f, int seconds) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    if (await f()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  return f();
}

Future<void> shows(String what, String want, [int seconds = 30]) async {
  final from = sw.elapsedMilliseconds;
  final ok = await until(() async => await now() == want, seconds);
  check(
    '$what (${((sw.elapsedMilliseconds - from) / 1000).toStringAsFixed(0)} s)',
    ok,
    '${await now()}, wanted $want, state ${await state()}',
  );
}

Future<void> set(Map<String, Object> j) async {
  final text = base64.encode(utf8.encode(jsonEncode(j)));
  await sh('echo $text | base64 -d | content write --uri $uri/night_light.json');
}

Future<void> helper(bool on) => sh(
  on
      ? 'settings put secure enabled_accessibility_services $service; settings put secure accessibility_enabled 1'
      : 'settings delete secure enabled_accessibility_services',
);

/// A from-to that holds now, by the TV's clock.
Future<Map<String, Object>> night(int warmth) async {
  final t = (await sh('date +%H:%M')).split(':').map(int.parse).toList(), m = t[0] * 60 + t[1];
  return {'schedule': 'custom', 'from': (m + 1320) % 1440, 'to': (m + 120) % 1440, 'warmth': warmth};
}

Future<void> main(List<String> a) async {
  final what = a.length > 1 ? a[1] : 'colours';
  tv = await connect(a[0]);
  final apk = Uint8List.fromList(File('assets/launcher/launcher.apk').readAsBytesSync());
  final hadA11y = await sh('settings get secure enabled_accessibility_services'),
      home = await sh(
        'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -1',
      );
  say('before: helpers $hadA11y, home $home');
  check('installed', (await tv.install(apk)).contains('Success'));
  try {
    await sh('pm grant $pkg android.permission.WRITE_SECURE_SETTINGS; pm grant $pkg android.permission.DUMP');
    await tv.push(File('tool/fake_xiaomi.sh').readAsBytesSync(), fake);
    if (what == 'tint') {
      await tint();
    } else if (what == 'keys') {
      await keys();
    } else {
      await sh('sh $fake init; setsid sh $fake run >/dev/null 2>&1 </dev/null &');
      final was = await sh('sh $fake show');
      await switch (what) {
        'reboot' => reboot(a[0], was),
        'fade' => fade(was),
        _ => colours(apk, was),
      };
    }
  } catch (e) {
    check('no error', false, e);
  } finally {
    say('state at the end: ${await state()}, notes "${await notes()}"');
    await sh('am force-stop $pkg');
    await tv.run('pm uninstall $pkg');
    await sh('sh $fake end; rm -f $fake; settings delete global tvsetup_night_light');
    await sh(
      hadA11y == 'null' || hadA11y.isEmpty
          ? 'settings delete secure enabled_accessibility_services'
          : "settings put secure enabled_accessibility_services '$hadA11y'",
    );
    await sh('sync');
    await tv.close();
  }
  print(failed == 0 ? 'ALL OK' : '$failed FAILED');
  exit(failed == 0 ? 0 : 1);
}

Future<void> colours(Uint8List apk, String was) async {
  await helper(true);
  await Future<void>.delayed(const Duration(seconds: 3));
  check('off by default: nothing noted, nothing changed', await notes() == 'null' && await sh('sh $fake show') == was);
  await set(await night(600));
  await shows('on: only blue is lowered', '9 0 1024 977 600');
  check('noted on the TV', (await notes()).contains('9:3,1024,977,816:1024,1010,1100:'), await notes());
  // The real TV's HDR mode: neither its colours nor a tint, although nothing on the screen says HDR.
  await sh('settings put global picture_mode 15');
  check('paused in the HDR mode', await until(() async => await state() == 'skip-hdr', 10), await state());
  var clear = true;
  for (var i = 0; i < 6; i++) {
    clear = clear && !await tinted() && await now() == '15 2 1024 1024 1024';
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  check('neither changed nor tinted, nothing noted', clear && !(await notes()).contains('|15:'), await notes());
  // HDR can start before the TV has kept the last change: back in mode 9 it then shows an older blue, which isn't
  // someone's own choice.
  await sh('echo "1024 977 640" > /data/local/tmp/fake-xiaomi/9.0');
  await sh('settings put global picture_mode 9');
  await shows('an older blue after HDR: taken up again', '9 0 1024 977 600', 20);
  check('and still noted', (await notes()).contains('9:3,1024,977,816'), await notes());
  // A mode it was never tried in: its colours stay, and the tint comes once the mode has settled.
  await sh('settings put global picture_mode 4');
  await Future<void>.delayed(const Duration(seconds: 2));
  check('nothing at first in an untried mode', !await tinted());
  check('then the tint', await until(tinted, 15), await state());
  check(
    'and none of its colours changed or noted',
    await now() == '4 2 1024 1024 1024' && !(await notes()).contains('|4:') && await state() == 'on',
    '${await now()} ${await state()} ${await notes()}',
  );
  await sh('pm revoke $pkg android.permission.DUMP'); // Android ends the app with it, as it does for any permission
  await helper(true);
  await Future<void>.delayed(const Duration(seconds: 14));
  check('unsure what is showing: no tint', !await tinted() && await state() == 'skip-unknown', await state());
  await sh('pm grant $pkg android.permission.DUMP');
  check('sure again: the tint', await until(tinted, 20), await state());
  await sh('settings put global picture_mode 9');
  check('gone at once in a mode it knows', await until(() async => !await tinted(), 2));
  await shows('which is as warm as it was', '9 0 1024 977 600');
  await Future<void>.delayed(const Duration(seconds: 2));

  final pid = await sh('pidof $pkg');
  await sh('am crash $pkg');
  check(
    'it crashed and came back',
    await until(() async {
      final p = await sh('pidof $pkg');
      return p.isNotEmpty && p != pid;
    }, 20),
  );
  await Future<void>.delayed(const Duration(seconds: 8));
  check(
    'warm again after the crash, notes kept',
    await now() == '9 0 1024 977 600' && (await notes()).contains('9:3,1024,977,816'),
    await now(),
  );

  check('updated in place', (await tv.install(apk)).contains('Success'));
  await helper(true);
  await Future<void>.delayed(const Duration(seconds: 6));
  await set({...await night(600), 'schedule': 'off'});
  await shows('off after an update: this mode is back', '9 3 1024 977 816');
  await Future<void>.delayed(const Duration(seconds: 4)); // it checks that it took before forgetting the note
  check('every mode exactly as it was', await sh('sh $fake show') == was, '\n${await sh('sh $fake show')}\nwas\n$was');
  await set(await night(600));
  await shows('on again', '9 0 1024 977 600');
  await sh('settings put global picture_mode 15');
  await Future<void>.delayed(const Duration(seconds: 2));
  await set({...await night(600), 'schedule': 'off'});
  check('turned off during HDR: still owed', await until(() async => await state() == 'owes', 10), await state());
  await sh('settings put global picture_mode 9');
  await shows('and back once that mode shows', '9 3 1024 977 816');
  await Future<void>.delayed(const Duration(seconds: 4));
  check('exactly', await sh('sh $fake show') == was);
  check('nothing owed', await until(() async => const {'', 'null'}.contains(await notes()), 10), await notes());

  // Can't tell what's on the screen (no DUMP): nothing may change.
  await sh('pm revoke $pkg android.permission.DUMP');
  await helper(false);
  await helper(true);
  await Future<void>.delayed(const Duration(seconds: 3));
  await set(await night(700));
  await Future<void>.delayed(const Duration(seconds: 12));
  check(
    'unsure what is showing: left alone',
    await sh('sh $fake show') == was && await state() == 'skip-unknown',
    await state(),
  );
  await sh('pm grant $pkg android.permission.DUMP');
  await shows('and goes on once it can tell', '9 0 1024 977 700', 40);

  // A force stop takes the helper away with the picture warm; Home opening puts it back.
  await sh('am force-stop $pkg');
  await Future<void>.delayed(const Duration(seconds: 3));
  check('stopped with the picture warm', await now() == '9 0 1024 977 700');
  await sh('am start -n $pkg/com.gathin.tvhome.MainActivity');
  await shows('Home alone puts it back', '9 3 1024 977 816');
  check('exactly', await sh('sh $fake show') == was);
}

/// Night light on a TV without the Home button helper: keys go where they went. With that helper they don't, which
/// shows that the check can tell.
Future<void> keys() async {
  await sh('settings delete secure enabled_accessibility_services; settings put secure accessibility_enabled 0');
  await Future<void>.delayed(const Duration(seconds: 2));
  final before = await keyRoute();
  say('keys before: $before');
  await helper(true);
  await set(await night(600));
  check('the tint is on', await until(tinted, 70), await state());
  check('keys go where they went before', await keyRoute() == before, await keyRoute());
  await sh('settings put secure enabled_accessibility_services $pkg/com.gathin.tvhome.HomeKeyService');
  await Future<void>.delayed(const Duration(seconds: 3));
  check('the Home button helper would change that', await keyRoute() != before, await keyRoute());
}

/// The start of a schedule takes about a minute, although every change wakes the launcher again.
Future<void> fade(String was) async {
  await helper(true);
  final t = (await sh('date +%H:%M:%S')).split(':').map(int.parse).toList(), m = t[0] * 60 + t[1];
  final lead = t[2] > 45 ? 2 : 1; // time for the first turn, which is quick, to be over
  await set({'schedule': 'custom', 'from': (m + lead) % 1440, 'to': (m + lead + 60) % 1440, 'warmth': 600});
  Future<int> blue() async => int.parse((await now()).split(' ').last);
  check('waits for its time', await until(() async => await state() == 'fading', 125), await state());
  final took = Stopwatch()..start();
  await until(() async => await blue() == 600, 100);
  final s = took.elapsed.inSeconds;
  check('fades over about a minute ($s s)', s >= 45 && s <= 90, await now());
  await set({'schedule': 'off'});
  await shows('off: back as it was', '9 3 1024 977 816');
  check('exactly', await sh('sh $fake show') == was);
}

Future<void> reboot(String pem, String was) async {
  await helper(true);
  await Future<void>.delayed(const Duration(seconds: 2));
  await set(await night(500));
  await shows('on', '9 0 1024 977 500');
  await sh('sync');
  await tv.run('reboot').catchError((_) => '');
  await tv.close();
  await Future<void>.delayed(const Duration(seconds: 15));
  for (var i = 0; ; i++) {
    final l = TvLink('127.0.0.1', 5561, pemKey(pem));
    if (await l.open() && (await l.run('getprop sys.boot_completed')).trim() == '1') {
      tv = l;
      break;
    }
    await l.close();
    if (i > 40) throw StateError('it did not come back');
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  say('restarted');
  await sh('setsid sh $fake run >/dev/null 2>&1 </dev/null &');
  check('it runs again by itself', await until(() async => (await sh('pidof $pkg')).isNotEmpty, 40));
  check('notes survived', (await notes()).contains('9:3,1024,977,816:1024,1010,1100:'), await notes());
  await Future<void>.delayed(const Duration(seconds: 5));
  await set({'schedule': 'off'});
  await shows('off: back as it was', '9 3 1024 977 816', 60);
  check('exactly', await sh('sh $fake show') == was, await sh('sh $fake show'));
}

Future<void> tint() async {
  await helper(true);
  await Future<void>.delayed(const Duration(seconds: 2));
  Future<void> shot(String name) async =>
      File('work/$name.png').writeAsBytesSync(await tv.runBytes('screencap -p', timeout: const Duration(seconds: 20)));
  Future<String> window() => sh("dumpsys window windows | grep -A3 'Night light' | head -4");
  Future<String> memory() => sh("dumpsys meminfo $pkg | grep -E 'TOTAL PSS|Graphics:|TOTAL:' | head -3");
  await shot('night-off');
  check('no window while off', (await window()).isEmpty);
  final front = await sh('dumpsys window | grep mCurrentFocus');
  say(await memory());
  await set(await night(600));
  check('the tint is there', await until(() async => await state() == 'on', 20), await state());
  await shot('night-on');
  say(await memory());
  check('the focus stays where it was', await sh('dumpsys window | grep mCurrentFocus') == front);
  await set({'schedule': 'off'});
  check('and gone', await until(() async => (await window()).isEmpty, 20), await window());
  await shot('night-off-again');
}
