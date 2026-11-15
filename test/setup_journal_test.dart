// The note an unfinished setup leaves on this device, and how setup writes and clears it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/setup_journal.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('tvsetup-journal'));
  tearDown(() => tmp.deleteSync(recursive: true));

  UnfinishedSetup note({Set<String> done = const {}}) => UnfinishedSetup(
    tvId: 'abc',
    name: 'Living Room TV',
    host: '192.168.1.42',
    port: 5555,
    startedAt: DateTime.utc(2026, 11, 15, 8),
    steps: const [(id: 'backup', title: 'Save'), (id: 'install', title: 'Install'), (id: 'home', title: 'Home')],
    done: done,
  );

  test('written whole and read back', () {
    final j = SetupJournal(tmp);
    expect(j.read(), isNull);
    j.write(note().withDone('backup').withDone('install'));
    final back = j.read()!;
    expect(back.host, '192.168.1.42');
    expect(back.port, 5555);
    expect(back.done, {'backup', 'install'});
    expect(back.stoppedAt?.id, 'home');
    expect(back.changedTv, isTrue);
    expect(File('${j.file.path}.new').existsSync(), isFalse);
    j.clear();
    expect(j.read(), isNull);
  });

  test('only the backup done: nothing on the TV changed yet', () {
    expect(note(done: {'backup'}).changedTv, isFalse);
    expect(note(done: {'backup', 'install', 'home'}).stoppedAt, isNull);
  });

  test('a damaged note is ignored, not a crash', () {
    final j = SetupJournal(tmp);
    j.file.writeAsStringSync('{"tvId": 1');
    expect(j.read(), isNull);
  });
}
