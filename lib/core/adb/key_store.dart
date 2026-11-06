// One ADB key per install of the app, so the TV asks "Allow USB debugging?" once and not on every connection.
//
// Kept as a file only this user can read, in the app's support folder. Moving it to the OS's secure storage (Keychain,
// Credential Manager) is still to do in Phase 1; the format stays the same.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_adb/adb_crypto.dart';

class KeyStore {
  KeyStore(this.folder);
  final Directory folder;

  static const keyName = 'tvsetup';

  File get _file => File('${folder.path}/adb-key.json');

  AdbCrypto loadOrCreate() {
    final f = _file;
    if (f.existsSync()) {
      try {
        final map = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        return AdbCrypto(keyPair: AdbCrypto.keyPairFromStorageMap(map), adbKeyName: keyName);
      } catch (_) {
        // A damaged file: start over with a new key. The TV will ask Allow once more.
      }
    }
    final c = AdbCrypto(adbKeyName: keyName);
    final k = c.keyPair;
    folder.createSync(recursive: true);
    f.writeAsStringSync(
      jsonEncode({
        'modulus': k.publicKey.modulus!.toRadixString(16),
        'publicExponent': k.publicKey.publicExponent!.toRadixString(16),
        'privateExponent': k.privateKey.privateExponent!.toRadixString(16),
        'p': k.privateKey.p!.toRadixString(16),
        'q': k.privateKey.q!.toRadixString(16),
      }),
    );
    if (!Platform.isWindows) Process.runSync('chmod', ['600', f.path]);
    return c;
  }
}
