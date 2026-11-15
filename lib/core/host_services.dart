// What the device running the app adds around talking to the TV. Plain interfaces, so lib/core stays plain Dart:
// the desktop needs none of it, and the Android app fills them in (lib/platform/android.dart).
import 'dart:io';

/// Local network access: asked for where the OS needs it, and the multicast lock mDNS needs on Android.
abstract interface class NetworkAccess {
  /// True when the app may reach devices on the home network. Android 17 asks the person once (Nearby devices).
  Future<bool> ensureAllowed();

  /// Lets multicast packets in while mDNS looks for TVs; Android's Wi-Fi drops them otherwise.
  Future<void> holdMulticast();
  Future<void> releaseMulticast();
}

/// Keeps work on the TV going to its end once it has started: setup, Put on TV and Undo everything. On Android that
/// is a notification that keeps the app running in the background, the CPU and Wi-Fi awake, and the screen on while
/// the app is in front. Calls nest; the last [end] lets go.
abstract interface class WorkGuard {
  Future<void> begin(String what);
  Future<void> end();
}

/// The desktop's: a computer doesn't stop an app that's in the background.
class NoWorkGuard implements WorkGuard {
  const NoWorkGuard();
  @override
  Future<void> begin(String what) async {}
  @override
  Future<void> end() async {}
}

/// What the app runs on, in words: "this computer" on the desktop, "this device" on a phone or tablet.
String get thisDevice => _android ? 'this device' : 'this computer';
final bool _android = Platform.isAndroid;
