// The macOS Keychain through Security.framework, called over FFI.
//
// A generic password in the login keychain, not the data protection keychain: that one needs a keychain-access-groups
// entitlement, which only a provisioning profile can grant, and our builds are ad hoc signed. Items aren't synced to
// iCloud (no kSecAttrSynchronizable).
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'secret_store.dart';

const _errSecSuccess = 0;
const _errSecItemNotFound = -25300;
const _errSecDuplicateItem = -25299;
const _utf8Encoding = 0x08000100; // kCFStringEncodingUTF8

typedef _CFRef = Pointer<Void>;

class KeychainStore implements SecretStore {
  KeychainStore({required this.service});
  final String service;

  @override
  String get label => 'the macOS Keychain';

  static final _sec = DynamicLibrary.open('/System/Library/Frameworks/Security.framework/Security');
  static final _cf = DynamicLibrary.open('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation');

  static final _stringCreate = _cf
      .lookupFunction<_CFRef Function(_CFRef, Pointer<Utf8>, Uint32), _CFRef Function(_CFRef, Pointer<Utf8>, int)>(
        'CFStringCreateWithCString',
      );
  static final _dataCreate = _cf
      .lookupFunction<_CFRef Function(_CFRef, Pointer<Uint8>, IntPtr), _CFRef Function(_CFRef, Pointer<Uint8>, int)>(
        'CFDataCreate',
      );
  static final _dataLength = _cf.lookupFunction<IntPtr Function(_CFRef), int Function(_CFRef)>('CFDataGetLength');
  static final _dataBytes = _cf.lookupFunction<Pointer<Uint8> Function(_CFRef), Pointer<Uint8> Function(_CFRef)>(
    'CFDataGetBytePtr',
  );
  static final _dictCreate = _cf
      .lookupFunction<
        _CFRef Function(_CFRef, Pointer<_CFRef>, Pointer<_CFRef>, IntPtr, Pointer<Void>, Pointer<Void>),
        _CFRef Function(_CFRef, Pointer<_CFRef>, Pointer<_CFRef>, int, Pointer<Void>, Pointer<Void>)
      >('CFDictionaryCreate');
  static final _release = _cf.lookupFunction<Void Function(_CFRef), void Function(_CFRef)>('CFRelease');

  static final _copyMatching = _sec
      .lookupFunction<Int32 Function(_CFRef, Pointer<_CFRef>), int Function(_CFRef, Pointer<_CFRef>)>(
        'SecItemCopyMatching',
      );
  static final _add = _sec
      .lookupFunction<Int32 Function(_CFRef, Pointer<_CFRef>), int Function(_CFRef, Pointer<_CFRef>)>('SecItemAdd');
  static final _update = _sec.lookupFunction<Int32 Function(_CFRef, _CFRef), int Function(_CFRef, _CFRef)>(
    'SecItemUpdate',
  );
  static final _delete = _sec.lookupFunction<Int32 Function(_CFRef), int Function(_CFRef)>('SecItemDelete');

  /// A CFStringRef constant exported by a framework, such as kSecClass.
  static _CFRef _const(DynamicLibrary lib, String name) => lib.lookup<_CFRef>(name).value;
  static final _keyCallBacks = _cf.lookup<Void>('kCFTypeDictionaryKeyCallBacks');
  static final _valueCallBacks = _cf.lookup<Void>('kCFTypeDictionaryValueCallBacks');

  /// Runs [body] with CF objects that are all released afterwards.
  T _scope<T>(T Function(_CFRef Function(_CFRef) keep, Arena arena) body) {
    final owned = <_CFRef>[];
    _CFRef keep(_CFRef r) {
      if (r == nullptr) throw SecretStoreError('The Keychain could not create a value.');
      owned.add(r);
      return r;
    }

    try {
      return using((arena) => body(keep, arena));
    } finally {
      owned.reversed.forEach(_release);
    }
  }

  _CFRef _string(String s, Arena arena) => _stringCreate(nullptr, s.toNativeUtf8(allocator: arena), _utf8Encoding);

  _CFRef _dict(Map<_CFRef, _CFRef> m, Arena arena) {
    final keys = arena<_CFRef>(m.length), values = arena<_CFRef>(m.length);
    var i = 0;
    for (final e in m.entries) {
      keys[i] = e.key;
      values[i++] = e.value;
    }
    return _dictCreate(nullptr, keys, values, m.length, _keyCallBacks, _valueCallBacks);
  }

  Map<_CFRef, _CFRef> _item(String name, _CFRef Function(_CFRef) keep, Arena arena) => {
    _const(_sec, 'kSecClass'): _const(_sec, 'kSecClassGenericPassword'),
    _const(_sec, 'kSecAttrService'): keep(_string(service, arena)),
    _const(_sec, 'kSecAttrAccount'): keep(_string(name, arena)),
  };

  @override
  Future<String?> read(String name) async => _scope((keep, arena) {
    final query = keep(
      _dict({
        ..._item(name, keep, arena),
        _const(_sec, 'kSecReturnData'): _const(_cf, 'kCFBooleanTrue'),
        _const(_sec, 'kSecMatchLimit'): _const(_sec, 'kSecMatchLimitOne'),
      }, arena),
    );
    final out = arena<_CFRef>();
    final status = _copyMatching(query, out);
    if (status == _errSecItemNotFound) return null;
    if (status != _errSecSuccess) throw SecretStoreError('The Keychain could not be read (OSStatus $status).');
    final data = keep(out.value);
    final bytes = Uint8List.fromList(_dataBytes(data).asTypedList(_dataLength(data)));
    return utf8.decode(bytes);
  });

  @override
  Future<void> write(String name, String value) async => _scope((keep, arena) {
    final bytes = utf8.encode(value);
    final buf = arena<Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
    final data = keep(_dataCreate(nullptr, buf, bytes.length));
    final label = keep(_string('TV Setup: key for talking to your TV', arena));
    final add = keep(
      _dict({
        ..._item(name, keep, arena),
        _const(_sec, 'kSecValueData'): data,
        _const(_sec, 'kSecAttrLabel'): label,
      }, arena),
    );
    var status = _add(add, nullptr);
    if (status == _errSecDuplicateItem) {
      final query = keep(_dict(_item(name, keep, arena), arena));
      final change = keep(_dict({_const(_sec, 'kSecValueData'): data}, arena));
      status = _update(query, change);
    }
    if (status != _errSecSuccess) throw SecretStoreError('The Keychain refused the key (OSStatus $status).');
  });

  @override
  Future<void> delete(String name) async => _scope((keep, arena) {
    final status = _delete(keep(_dict(_item(name, keep, arena), arena)));
    if (status != _errSecSuccess && status != _errSecItemNotFound) {
      throw SecretStoreError('The Keychain could not delete the key (OSStatus $status).');
    }
  });
}
