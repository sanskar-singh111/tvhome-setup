import 'dart:io';

import 'package:flutter_adb/adb_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/adb/key_store.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';

/// A store that fails the way a locked or refused Keychain does.
class BrokenStore implements SecretStore {
  BrokenStore({this.failRead = false});
  final bool failRead;
  @override
  String get label => 'a broken store';
  @override
  Future<String?> read(String name) async => failRead ? throw SecretStoreError('locked') : null;
  @override
  Future<void> write(String name, String value) async => throw SecretStoreError('refused');
  @override
  Future<void> delete(String name) async {}
}

String publicKey(AdbCrypto c) => c.keyPair.publicKey.modulus!.toRadixString(16);

void main() {
  late Directory folder;
  late AdbCrypto old;

  setUpAll(() => old = AdbCrypto(adbKeyName: 'old'));
  setUp(() => folder = Directory.systemTemp.createTempSync('tvsetup-keys'));
  tearDown(() => folder.deleteSync(recursive: true));

  void writeLegacy() => File('${folder.path}/adb-key.json').writeAsStringSync(KeyStore.encode(old));

  group('migration', () {
    test('moves the old plain file into the store, then wipes the file', () async {
      writeLegacy();
      final store = MemorySecretStore();
      final k = await KeyStore(secrets: store, legacyFolder: folder).load();
      expect(k.home, KeyHome.secure);
      expect(k.migrated, isTrue);
      expect(publicKey(k.crypto), publicKey(old), reason: 'same key, so the TV does not ask Allow again');
      expect(File('${folder.path}/adb-key.json').existsSync(), isFalse);
      expect(store.values[KeyStore.secretName], KeyStore.encode(old));

      final again = await KeyStore(secrets: store, legacyFolder: folder).load();
      expect(again.migrated, isFalse);
      expect(publicKey(again.crypto), publicKey(old));
    });

    test('a file left behind after the key is already stored is wiped', () async {
      final store = MemorySecretStore()..values[KeyStore.secretName] = KeyStore.encode(old);
      writeLegacy();
      final k = await KeyStore(secrets: store, legacyFolder: folder).load();
      expect(k.home, KeyHome.secure);
      expect(File('${folder.path}/adb-key.json').existsSync(), isFalse);
    });

    test('a first start makes a new key straight into the store, with no file', () async {
      final store = MemorySecretStore();
      final k = await KeyStore(secrets: store, legacyFolder: folder).load();
      expect(k.home, KeyHome.secure);
      expect(k.migrated, isFalse);
      expect(folder.listSync(), isEmpty);
      expect(KeyStore.decode(store.values[KeyStore.secretName]), isNotNull);
    });

    test('when the store refuses, the old file is kept and still used', () async {
      writeLegacy();
      final k = await KeyStore(secrets: BrokenStore(), legacyFolder: folder).load();
      expect(k.home, KeyHome.legacyFile);
      expect(k.problem, 'refused');
      expect(publicKey(k.crypto), publicKey(old));
      expect(File('${folder.path}/adb-key.json').existsSync(), isTrue);
    });

    test('when the store can\'t be read, nothing is overwritten', () async {
      writeLegacy();
      final k = await KeyStore(secrets: BrokenStore(failRead: true), legacyFolder: folder).load();
      expect(k.home, KeyHome.legacyFile);
      expect(File('${folder.path}/adb-key.json').existsSync(), isTrue);
    });

    test('with no store and no file, the key lives in memory only', () async {
      final k = await KeyStore(secrets: null, legacyFolder: folder).load();
      expect(k.home, KeyHome.memory);
      expect(folder.listSync(), isEmpty, reason: 'never falls back to writing a plain file');
    });
  });

  // The real OS stores, on the platform that has them: the Keychain here on a Mac, Credential Manager on the Windows
  // CI runner. A separate service name, removed afterwards, so the app's own key is never touched.
  final os = platformSecretStore(service: 'io.github.sanskar_singh111.tvsetup.test');
  group('${os?.label ?? 'OS store'} (real)', () {
    tearDown(() async => os?.delete(KeyStore.secretName));

    test('stores, replaces, reads back and deletes', () async {
      await os!.delete(KeyStore.secretName);
      expect(await os.read(KeyStore.secretName), isNull);
      await os.write(KeyStore.secretName, 'first');
      await os.write(KeyStore.secretName, 'second');
      expect(await os.read(KeyStore.secretName), 'second');
      await os.delete(KeyStore.secretName);
      expect(await os.read(KeyStore.secretName), isNull);
    });

    test('migrates a real key file into it', () async {
      writeLegacy();
      final k = await KeyStore(secrets: os, legacyFolder: folder).load();
      expect(k.home, KeyHome.secure);
      expect(k.migrated, isTrue);
      expect(File('${folder.path}/adb-key.json').existsSync(), isFalse);
      final back = KeyStore.decode(await os!.read(KeyStore.secretName))!;
      expect(publicKey(back), publicKey(old));
    });
  }, skip: os == null ? 'no OS secret store on this platform' : false);
}
