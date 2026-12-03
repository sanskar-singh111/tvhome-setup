// "Use my own photo": the system's own picker, so the app never needs access to every photo.
//
// On a phone it's Android's photo picker (Android 13 and later, and Android 11 and 12 with its update), else the
// system's Choose an image screen, which offers the gallery. On a computer it's the Open dialog, opened at Pictures;
// inside the macOS sandbox the file the person chose is readable (com.apple.security.files.user-selected.read-write).
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'save_log.dart' show downloadsOutsideContainer;

/// The picked photo's bytes, or null when the person cancelled.
Future<Uint8List?> pickPhoto() async {
  if (Platform.isAndroid) {
    try {
      return await const MethodChannel('tvsetup/android').invokeMethod<Uint8List>('pickPhoto');
    } on PlatformException catch (e) {
      if (e.code == 'too-big') throw const PickProblem('This photo is bigger than 80 MB.');
      throw const PickProblem('The photo couldn\'t be read from the phone.');
    }
  }
  final file = await openFile(
    initialDirectory: await _pictures(),
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Photos',
        extensions: ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'gif', 'bmp'],
        uniformTypeIdentifiers: ['public.image'],
      ),
    ],
    confirmButtonText: 'Use this photo',
  );
  if (file == null) return null;
  if (await file.length() > 80 * 1024 * 1024) throw const PickProblem('This photo is bigger than 80 MB.');
  return file.readAsBytes();
}

class PickProblem implements Exception {
  const PickProblem(this.message);
  final String message;
}

/// The Pictures folder (beside Downloads), when there is one.
Future<String?> _pictures() async {
  try {
    final d = (await getDownloadsDirectory())?.path;
    if (d == null) return null;
    final pictures = Directory('${Directory(downloadsOutsideContainer(d)).parent.path}/Pictures');
    return pictures.existsSync() ? pictures.path : null;
  } catch (_) {
    return null;
  }
}
