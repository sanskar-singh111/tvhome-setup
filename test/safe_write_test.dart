// The write the TV runs, run here with sh against a temporary folder: copies and provider writes are killed halfway,
// and the old file has to come through whole every time, with no empty file left behind.
@TestOn('mac-os || linux')
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/safe_write.dart';

late Directory root, dir, src, bin, old;
final rnd = Random(7);
Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (_) => rnd.nextInt(256)));
String sum(List<int> b) => md5.convert(b).toString();
const uri = 'content://test.theme';

/// Shims put ahead of the real tools: a cp and a provider ("content") that can be told to stop halfway.
void shims() {
  bin.createSync();
  // HALF_CP: write half, then die (or hang, with MARK set, until the test kills the whole shell).
  File('${bin.path}/cp').writeAsStringSync(r'''#!/bin/sh
if [ -z "$HALF_CP" ]; then exec /bin/cp "$@"; fi
n=$(( $(wc -c < "$1") / 2 )); head -c $n "$1" > "$2"
if [ -n "$MARK" ]; then echo "$$ $PPID" > "$MARK"; sleep 30; fi
kill -9 $$
''');
  // Writes in place with truncation, as the launcher's ThemeProvider does.
  File('${bin.path}/content').writeAsStringSync(r'''#!/bin/sh
n="${3#content://*/}"
case "$1" in
  write)
    if [ -n "$HALF_PROVIDER" ]; then
      head -c 4096 > "$FAKE/$n"
      if [ -n "$MARK" ]; then echo "$$ $PPID" > "$MARK"; sleep 30; fi
      kill -9 $$
    fi
    cat > "$FAKE/$n" ;;
  read) cat "$FAKE/$n" ;;
esac
''');
  for (final f in bin.listSync()) {
    Process.runSync('chmod', ['+x', f.path]);
  }
}

Map<String, String> env([Map<String, String> extra = const {}]) => {
  'PATH': '${bin.path}:${Platform.environment['PATH']}',
  'FAKE': dir.path,
  ...extra,
};

String script(List<String> names, Map<String, List<int>> data, {bool provider = false}) => SafeWrite.script(
  dir: dir.path,
  uri: uri,
  provider: provider,
  old: old.path,
  items: [for (final n in names) (src: '${src.path}/$n', name: n, sum: sum(data[n]!))],
);

Future<String> runSh(String s, [Map<String, String> extra = const {}]) async {
  final r = await Process.run('sh', ['-c', s], environment: env(extra));
  return '${r.stdout}${r.stderr}';
}

/// Starts [s], waits until a shim says it's halfway, then kills the shell and everything it started, as a lost
/// connection or a TV switched off would.
Future<void> killHalfway(String s, Map<String, String> extra) async {
  final mark = File('${root.path}/mark');
  if (mark.existsSync()) mark.deleteSync();
  final p = await Process.start('sh', ['-c', s], environment: env({...extra, 'MARK': mark.path}));
  for (var i = 0; i < 200 && !(mark.existsSync() && mark.readAsStringSync().contains(' ')); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  expect(mark.existsSync(), isTrue, reason: 'the write reached halfway');
  for (final pid in mark.readAsStringSync().trim().split(' ')) {
    Process.killPid(int.parse(pid), ProcessSignal.sigkill);
  }
  p.kill(ProcessSignal.sigkill);
  await p.exitCode;
}

/// No file in the folder is empty, and none is left under a temporary name unless [temp] allows it.
void noEmptyFiles({bool temp = false}) {
  for (final f in dir.listSync(recursive: true).whereType<File>()) {
    if (f.path.endsWith(SafeWrite.suffix)) {
      expect(temp, isTrue, reason: '${f.path} left behind');
      continue;
    }
    expect(f.lengthSync(), greaterThan(0), reason: '${f.path} is empty');
  }
}

void main() {
  final before = bytes(1 << 20), after = bytes(1 << 20);
  late Map<String, List<int>> data;

  setUp(() {
    root = Directory.systemTemp.createTempSync('safe-write');
    dir = Directory('${root.path}/files')..createSync();
    src = Directory('${root.path}/src')..createSync();
    bin = Directory('${root.path}/bin');
    old = Directory('${root.path}/old');
    shims();
    Directory('${dir.path}/wallpapers').createSync();
    File('${dir.path}/wallpapers/a.jpg').writeAsBytesSync(before);
    Directory('${src.path}/wallpapers').createSync();
    File('${src.path}/wallpapers/a.jpg').writeAsBytesSync(after);
    final cfg = bytes(2000);
    File('${src.path}/config.json').writeAsBytesSync(cfg);
    data = {'wallpapers/a.jpg': after, 'config.json': cfg};
  });
  tearDown(() => root.deleteSync(recursive: true));

  final target = 'wallpapers/a.jpg';
  List<int> now() => File('${dir.path}/$target').readAsBytesSync();

  test('a normal write puts every file in place, checked, and syncs', () async {
    final out = await runSh(script(['config.json', target], data));
    final r = SafeWrite.parse(out);
    expect(r.ok, {'config.json', target});
    expect(r.synced, isTrue);
    expect(sum(now()), sum(after));
    noEmptyFiles();
  });

  test('the old way (truncate, then copy) loses the file when the copy is killed halfway', () async {
    // Why this file exists: what the installer did before. Kept here to show the test can tell the difference.
    await runSh('rm -f ${dir.path}/$target; cp ${src.path}/$target ${dir.path}/$target', {'HALF_CP': '1'});
    expect(now().length, lessThan(after.length));
    expect(sum(now()), isNot(sum(before)));
  });

  test('a copy killed halfway leaves the old file whole', () async {
    final r = SafeWrite.parse(await runSh(script([target], data), {'HALF_CP': '1'}));
    expect(r.bad, {target});
    expect(sum(now()), sum(before));
    noEmptyFiles();
  });

  test('the whole shell killed halfway leaves the old file whole, and the next write cleans up', () async {
    await killHalfway(script([target], data), {'HALF_CP': '1'});
    expect(sum(now()), sum(before));
    expect(File('${dir.path}/$target${SafeWrite.suffix}').existsSync(), isTrue, reason: 'only the temporary copy');
    noEmptyFiles(temp: true);

    final r = SafeWrite.parse(await runSh(script([target], data)));
    expect(r.ok, {target});
    expect(sum(now()), sum(after));
    noEmptyFiles();
  });

  test('a source that is not what was sent is never put in place', () async {
    File('${src.path}/$target').writeAsBytesSync(after.sublist(0, 1000));
    final r = SafeWrite.parse(await runSh(script([target], data)));
    expect(r.bad, {target});
    expect(sum(now()), sum(before));
    final p = SafeWrite.parse(await runSh(script([target], data, provider: true)));
    expect(p.bad, {target});
    expect(sum(now()), sum(before));
    noEmptyFiles();
  });

  group('through the provider', () {
    test('a normal write reads back through the provider', () async {
      final r = SafeWrite.parse(await runSh(script(['config.json', target], data, provider: true)));
      expect(r.ok, {'config.json', target});
      expect(sum(now()), sum(after));
      noEmptyFiles();
      expect(old.existsSync(), isFalse);
    });

    test('a provider write killed halfway falls back to copy and rename', () async {
      final r = SafeWrite.parse(await runSh(script([target], data, provider: true), {'HALF_PROVIDER': '1'}));
      expect(r.ok, {target});
      expect(sum(now()), sum(after));
      noEmptyFiles();
    });

    test('provider and copy both killed halfway: the old file goes back', () async {
      final r = SafeWrite.parse(
        await runSh(script([target], data, provider: true), {'HALF_PROVIDER': '1', 'HALF_CP': '1'}),
      );
      expect(r.bad, {target});
      expect(sum(now()), sum(before));
      noEmptyFiles();
    });

    test('the shell killed during a provider write: the next write puts the old file back first', () async {
      await killHalfway(script([target], data, provider: true), {'HALF_PROVIDER': '1'});
      // The provider writes in place, so here the file really is cut short; the old one is kept aside.
      expect(now().length, 4096);
      final r = SafeWrite.parse(await runSh(script(const [], data, provider: true)));
      expect(r.recovered, {target});
      expect(sum(now()), sum(before));
      noEmptyFiles();
    });
  });
}
