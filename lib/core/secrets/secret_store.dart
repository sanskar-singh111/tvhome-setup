// Where the app keeps secrets: the OS's own store. Keychain on macOS and Credential Manager on Windows now; Android's
// Keystore comes with the Android app. Plain Dart over FFI, so the same code runs in the app, in tests and in tools.
import 'dart:io';

import 'credential_manager_windows.dart';
import 'keychain_macos.dart';

abstract interface class SecretStore {
  /// Where the secret lives, in words for the log ("the macOS Keychain").
  String get label;

  /// The secret, or null when there is none. Throws [SecretStoreError] when the store can't be read.
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

class SecretStoreError implements Exception {
  SecretStoreError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The store for this computer, or null where there is none yet (Linux, Android until Phase 2).
SecretStore? platformSecretStore({String service = 'io.github.sanskar_singh111.tvsetup'}) {
  if (Platform.isMacOS) return KeychainStore(service: service);
  if (Platform.isWindows) return CredentialManagerStore(service: service);
  return null;
}

/// Keeps secrets for as long as the app runs. For tests and tools, and the fallback when the OS store fails.
class MemorySecretStore implements SecretStore {
  final values = <String, String>{};
  @override
  String get label => 'memory only';
  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async => values[name] = value;
  @override
  Future<void> delete(String name) async => values.remove(name);
}
