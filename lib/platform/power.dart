// Whether the device is saving power: Low Power Mode (macOS), battery saver (Windows, Android), or a battery below
// 20%. The Night Wave stands still while it is, and always on a low-end phone (lowEndDevice).
import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

/// True while the background should save power. Starts false; [watchPower] keeps it current.
final powerSaving = ValueNotifier<bool>(false);

/// Why this device always gets a still background (a low-end phone), or null. Set once at start on Android.
final lowEndDevice = ValueNotifier<String?>(null);

const _channel = MethodChannel('tvsetup/power');
bool _watching = false;
Timer? _windowsPoll;

/// Starts following the power state. On macOS and Android the runner tells us when it changes (MainFlutterWindow.swift,
/// TvSetupPlugin.kt); Windows has no such notice for the battery level, so it's read once a minute.
void watchPower() {
  if (_watching) return;
  _watching = true;
  if (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.android) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _apply(call.arguments);
    });
    _channel.invokeMethod<Object?>('read').then(_apply, onError: (_) {});
  } else if (defaultTargetPlatform == TargetPlatform.windows) {
    _readWindows();
    _windowsPoll = Timer.periodic(const Duration(minutes: 1), (_) => _readWindows());
  }
}

@visibleForTesting
void stopWatchingPower() {
  _windowsPoll?.cancel();
  _watching = false;
}

/// What the state means for the background, from the parts the platforms report.
bool savesPower({required bool lowPowerMode, int? batteryPercent}) =>
    lowPowerMode || (batteryPercent != null && batteryPercent < 20);

void _apply(Object? a) {
  if (a is! Map) return;
  final battery = a['battery'];
  powerSaving.value = savesPower(lowPowerMode: a['lowPower'] == true, batteryPercent: battery is int ? battery : null);
}

void _readWindows() {
  using((arena) {
    final s = arena<SYSTEM_POWER_STATUS>();
    if (!GetSystemPowerStatus(s).value) return;
    // SystemStatusFlag 1 is battery saver on; BatteryLifePercent 255 means no battery or unknown.
    final percent = s.ref.BatteryLifePercent;
    powerSaving.value = savesPower(
      lowPowerMode: s.ref.SystemStatusFlag == 1,
      batteryPercent: percent == 255 ? null : percent,
    );
  });
}
