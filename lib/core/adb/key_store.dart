// One ADB key per install of the app, so the TV asks "Allow USB debugging?" once and not on every connection.
//
// The key lives in the OS's secret store (Keychain, Credential Manager). Builds before this kept it as a plain file,
// adb-key.json in the app's support folder: that file is moved into the store, read back to check, and then wiped.
import '../host_services.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter_adb/adb_crypto.dart';

import '../secrets/secret_store.dart';

enum KeyHome {
  /// In the OS's secret store.
  secure,

  /// Still in the old plain file, because the secret store failed. Nothing was lost; it moves on a later start.
  legacyFile,

  /// Only in memory for this run: no secret store and no old file. The TV will ask Allow again next time.
  memory,
}

class LoadedKey {
  const LoadedKey(this.crypto, this.home, {this.migrated = false, this.problem});
  final AdbCrypto crypto;
  final KeyHome home;

  /// True when this start moved the old plain file into the secret store.
  final bool migrated;
  final String? problem;
}

class KeyStore {
  KeyStore({required this.secrets, required this.legacyFolder});

  /// Null where the platform has no store yet.
  final SecretStore? secrets;
  final Directory legacyFolder;

  static const keyName = 'tvsetup';
  static const secretName = 'adb-key';

  File get legacyFile => File('${legacyFolder.path}/adb-key.json');

  static String encode(AdbCrypto c) {
    final k = c.keyPair;
    return jsonEncode({
      'modulus': k.publicKey.modulus!.toRadixString(16),
      'publicExponent': k.publicKey.publicExponent!.toRadixString(16),
      'privateExponent': k.privateKey.privateExponent!.toRadixString(16),
      'p': k.privateKey.p!.toRadixString(16),
      'q': k.privateKey.q!.toRadixString(16),
    });
  }

  static AdbCrypto? decode(String? text) {
    if (text == null) return null;
    try {
      final map = jsonDecode(text) as Map<String, dynamic>;
      return AdbCrypto(keyPair: AdbCrypto.keyPairFromStorageMap(map), adbKeyName: keyName);
    } catch (_) {
      return null;
    }
  }

  Future<LoadedKey> load() async {
    final store = secrets;
    String? problem;

    if (store != null) {
      try {
        final stored = decode(await store.read(secretName));
        if (stored != null) {
          // A start that stopped between storing and wiping leaves the file behind; it's a copy, so wipe it now.
          if (legacyFile.existsSync()) await wipe(legacyFile);
          return LoadedKey(stored, KeyHome.secure);
        }
      } on SecretStoreError catch (e) {
        problem = e.message;
      }
    }

    final legacyText = legacyFile.existsSync() ? legacyFile.readAsStringSync() : null;
    final legacy = decode(legacyText);
    final crypto = legacy ?? AdbCrypto(adbKeyName: keyName);

    if (store != null && problem == null) {
      final text = encode(crypto);
      try {
        await store.write(secretName, text);
        if (await store.read(secretName) != text)
          throw SecretStoreError('The key read back from ${store.label} differs.');
        // Only wiped once the store has given the same key back. A damaged file has nothing worth keeping either.
        if (legacyText != null) await wipe(legacyFile);
        return LoadedKey(crypto, KeyHome.secure, migrated: legacy != null);
      } on SecretStoreError catch (e) {
        problem = e.message;
      }
    }

    if (legacy != null) return LoadedKey(crypto, KeyHome.legacyFile, problem: problem);
    return LoadedKey(
      crypto,
      KeyHome.memory,
      problem: problem ?? 'The ${thisDevice.substring(5)} has no secret store this app can use.',
    );
  }

  /// Overwrites the file before deleting it. On an SSD the old blocks may survive, so this is a courtesy; the real
  /// protection is that new keys never touch the disk outside the secret store.
  static Future<void> wipe(File f) async {
    final length = f.lengthSync();
    final raf = f.openSync(mode: FileMode.writeOnly);
    try {
      raf.writeFromSync(List.filled(length, 0));
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    f.deleteSync();
  }
}
