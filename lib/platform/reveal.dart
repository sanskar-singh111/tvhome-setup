// Opens a folder in Finder or File Explorer.
import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('tvsetup/files');

/// True when the folder was shown.
Future<bool> revealFolder(Directory folder) async {
  try {
    folder.createSync(recursive: true);
    if (Platform.isMacOS) return await _channel.invokeMethod<bool>('reveal', folder.path) ?? false;
    if (Platform.isWindows) {
      await Process.run('explorer.exe', [folder.path]);
      return true; // explorer.exe's exit code is 1 even when it opened the folder
    }
  } catch (_) {}
  return false;
}

/// The folder for people to read: the home folder shown as ~ on macOS.
String friendlyPath(Directory folder) {
  final home = Platform.environment['HOME'];
  final p = folder.path;
  if (Platform.isMacOS && home != null && p.startsWith(home)) return '~${p.substring(home.length)}';
  return p;
}
