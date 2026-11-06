// Windows Credential Manager (CredWriteW / CredReadW), through package:win32, which keeps GetLastError reliable.
//
// A generic credential persisted for this user on this computer (CRED_PERSIST_LOCAL_MACHINE: it doesn't roam with the
// profile). It shows in Control Panel > Credential Manager > Windows Credentials as "<service>/<name>".
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'secret_store.dart';

class CredentialManagerStore implements SecretStore {
  CredentialManagerStore({required this.service});
  final String service;

  /// CRED_MAX_CREDENTIAL_BLOB_SIZE.
  static const maxBytes = 5 * 512;

  @override
  String get label => 'Windows Credential Manager';

  String _target(String name) => '$service/$name';

  @override
  Future<String?> read(String name) async => using((arena) {
    final out = arena<Pointer<CREDENTIAL>>();
    final r = CredRead(_target(name).toPcwstr(allocator: arena), CRED_TYPE_GENERIC, out);
    if (!r.value) {
      if (r.error == ERROR_NOT_FOUND) return null;
      throw SecretStoreError('Credential Manager could not be read (error ${r.error}).');
    }
    try {
      final c = out.value.ref;
      return utf8.decode(Uint8List.fromList(c.CredentialBlob.asTypedList(c.CredentialBlobSize)));
    } finally {
      CredFree(out.value);
    }
  });

  @override
  Future<void> write(String name, String value) async => using((arena) {
    final bytes = utf8.encode(value);
    if (bytes.length > maxBytes) throw SecretStoreError('The key is too big for Credential Manager.');
    final blob = arena<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
    final cred = arena<CREDENTIAL>();
    cred.ref
      ..Type = CRED_TYPE_GENERIC
      ..TargetName = _target(name).toPwstr(allocator: arena)
      ..Comment = 'TV Setup: key for talking to your TV'.toPwstr(allocator: arena)
      ..UserName = name.toPwstr(allocator: arena)
      ..CredentialBlobSize = bytes.length
      ..CredentialBlob = blob
      ..Persist = CRED_PERSIST_LOCAL_MACHINE;
    final r = CredWrite(cred, 0);
    if (!r.value) throw SecretStoreError('Credential Manager refused the key (error ${r.error}).');
  });

  @override
  Future<void> delete(String name) async => using((arena) {
    final r = CredDelete(_target(name).toPcwstr(allocator: arena), CRED_TYPE_GENERIC);
    if (!r.value && r.error != ERROR_NOT_FOUND) {
      throw SecretStoreError('Credential Manager could not delete the key (error ${r.error}).');
    }
  });
}
