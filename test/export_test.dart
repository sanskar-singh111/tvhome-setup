import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/platform/save_log.dart';
import 'package:tvsetup/setup/setup_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the message matches the real cause', () {
    test('a full disk says so', () {
      final e = FileSystemException('Cannot open file', '/x/log.txt', const OSError('No space left on device', 28));
      expect(exportErrorMessage(e), contains('free space'));
    });

    test('the sandbox refusing a folder does not blame free space', () {
      // What the first build hit: writing into the container's Downloads, which the sandbox doesn't allow.
      final e = FileSystemException(
        'Cannot open file',
        '/Users/me/Library/Containers/io.github.sanskar-singh111.tvsetup/Data/Downloads/tv-setup-log.txt',
        const OSError('Operation not permitted', 1),
      );
      expect(exportErrorMessage(e), 'The log could not be saved there. Try another folder.');
    });

    test('an error with no OS detail is not called a full disk either', () {
      expect(exportErrorMessage(const FileSystemException('Cannot open file')), contains('Try another folder'));
    });
  });

  test('the Save dialog opens in the real Downloads, not the sandbox container\'s', () {
    expect(
      downloadsOutsideContainer('/Users/me/Library/Containers/io.github.sanskar-singh111.tvsetup/Data/Downloads'),
      '/Users/me/Downloads',
    );
    expect(downloadsOutsideContainer(r'C:\Users\me\Downloads'), r'C:\Users\me\Downloads');
  });

  test('export writes the whole log, redacted, to the chosen file', () async {
    final dir = Directory.systemTemp.createTempSync('tvsetup-export');
    final env = SetupEnvironment(
      supportFolder: dir,
      secrets: MemorySecretStore(),
      launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.6', minSdk: 26),
      launcherApk: Uint8List(1),
      themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
    );
    final c = SetupController(env)..log.add('scan: found 192.168.1.42:5555');
    final out = File('${dir.path}/chosen/log.txt')..parent.createSync();
    await c.exportLogTo(out);
    final text = out.readAsStringSync();
    expect(text, contains('192.168.1.x:5555'));
    expect(text, isNot(contains('192.168.1.42')));
    dir.deleteSync(recursive: true);
  });
}
