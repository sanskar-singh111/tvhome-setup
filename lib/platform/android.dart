// The Android app's side of the platform: MainActivity.kt and TvSetupPlugin.kt answer on 'tvsetup/android'.
//
//  - The ADB key in Android's Keystore: an AES key that never leaves it encrypts the secret, and only the encrypted
//    copy is stored in the app's private preferences.
//  - The multicast lock mDNS needs (Android's Wi-Fi drops multicast without it), and the local network permission
//    Android 17 asks for (only once the app targets Android 17).
//  - The work guard: a foreground service with a notification, a partial wake lock while setup, Put on
//    TV or Undo everything runs, so the work reaches its end when the app goes to the background; the screen stays on
//    while the app is in front. The Flutter engine outlives the activity (MainActivity), so even closing the app from
//    Recents doesn't stop the work half way.
//  - Whether this is a low-end phone, where the Night Wave stands still.
//  - The system's Save dialog for Export log.

import 'package:flutter/services.dart';

import '../core/host_services.dart';
import '../core/secrets/secret_store.dart';

const _channel = MethodChannel('tvsetup/android');

class AndroidSecretStore implements SecretStore {
  const AndroidSecretStore();

  @override
  String get label => 'the Android Keystore';

  Future<T?> _call<T>(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw SecretStoreError('${e.code}: ${e.message}');
    } on MissingPluginException {
      throw SecretStoreError('The Android Keystore is not reachable from here.');
    }
  }

  @override
  Future<String?> read(String name) => _call<String>('secretRead', {'name': name});
  @override
  Future<void> write(String name, String value) => _call<void>('secretWrite', {'name': name, 'value': value});
  @override
  Future<void> delete(String name) => _call<void>('secretDelete', {'name': name});
}

class AndroidNetworkAccess implements NetworkAccess {
  const AndroidNetworkAccess();

  @override
  Future<bool> ensureAllowed() async {
    try {
      return await _channel.invokeMethod<bool>('localNetwork') ?? true;
    } catch (_) {
      return true; // without an answer, try anyway: the connection itself says if it's blocked
    }
  }

  @override
  Future<void> holdMulticast() async {
    try {
      await _channel.invokeMethod<void>('multicast', {'hold': true});
    } catch (_) {}
  }

  @override
  Future<void> releaseMulticast() async {
    try {
      await _channel.invokeMethod<void>('multicast', {'hold': false});
    } catch (_) {}
  }
}

class AndroidWorkGuard implements WorkGuard {
  int _depth = 0;

  static const _titles = {
    'setup': 'Setting up your TV',
    'theme': 'Putting the theme on your TV',
    'undo': 'Putting your TV back as it was',
  };

  @override
  Future<void> begin(String what) async {
    if (_depth++ > 0) return;
    final ok = await _channel.invokeMethod<bool>('workBegin', {
      'title': _titles[what] ?? 'Working on your TV',
      'text': 'Keep the TV on. This finishes even if you leave the app.',
    });
    // The screen is kept on either way; without the service only the background part is missing.
    if (ok != true) throw StateError('the foreground service did not start');
  }

  @override
  Future<void> end() async {
    if (_depth == 0 || --_depth > 0) return;
    await _channel.invokeMethod<void>('workEnd');
  }
}

/// Why this phone gets a still background, or null when it can take the moving one.
Future<String?> androidLowEndReason() async {
  try {
    final m = await _channel.invokeMapMethod<String, Object?>('deviceClass');
    return m?['lowEnd'] == true ? m!['reason'] as String? ?? 'low-end device' : null;
  } catch (_) {
    return null;
  }
}

/// Saves [bytes] where the person chooses in the system's Save dialog. True when saved, false when cancelled.
Future<bool> androidSaveDocument(String name, Uint8List bytes, {String mime = 'text/plain'}) async =>
    await _channel.invokeMethod<bool>('saveDocument', {'name': name, 'bytes': bytes, 'mime': mime}) ?? false;

/// Asks Android for [hz] screen refreshes a second for this window (the nearest the screen has), or its default with 0.
/// Ignored where unsupported.
Future<void> androidPreferRefreshRate(double hz) async {
  try {
    await _channel.invokeMethod<void>('preferredRefreshRate', {'hz': hz});
  } catch (_) {}
}
