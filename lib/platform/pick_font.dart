// "Use my own font": the system's own picker for one file, so the app needs no access to the person's files.
//
// On a phone it's Android's Open screen (ACTION_OPEN_DOCUMENT, any type: font files rarely carry a font type, and what's
// in the file is checked anyway). On a computer it's the Open dialog for .ttf and .otf files. The file is read into
// memory only, never copied anywhere on this device; what's in it is checked by core/font_file.dart.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../core/font_file.dart';
import 'pick_photo.dart' show PickProblem;

const _tooBig = PickProblem('This font is bigger than 32 MB. The TV takes fonts up to 32 MB.');

/// The picked file's bytes, or null when the person cancelled.
Future<Uint8List?> pickFont() async {
  if (Platform.isAndroid) {
    try {
      return await const MethodChannel('tvsetup/android')
          .invokeMethod<Uint8List>('pickFont', {'maxBytes': FontFile.maxBytes});
    } on PlatformException catch (e) {
      if (e.code == 'too-big') throw _tooBig;
      throw const PickProblem('The font couldn\'t be read from the phone.');
    }
  }
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Fonts',
        extensions: ['ttf', 'otf'],
        uniformTypeIdentifiers: ['public.truetype-ttf-font', 'public.opentype-font'],
      ),
    ],
    confirmButtonText: 'Use this font',
  );
  if (file == null) return null;
  if (await file.length() > FontFile.maxBytes) throw _tooBig;
  return file.readAsBytes();
}
