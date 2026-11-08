// Export log through the system's Save dialog. The person picks the place, so the macOS sandbox lets the app write
// there (com.apple.security.files.user-selected.read-write); writing to Downloads on its own is blocked.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';

/// The Downloads folder to open the dialog in. Inside the macOS sandbox, HOME and path_provider's Downloads point into
/// the app's container, so the real one is worked out from the container path.
Future<String?> realDownloads() async {
  final d = (await getDownloadsDirectory())?.path;
  return d == null ? null : downloadsOutsideContainer(d);
}

/// `/Users/me/Library/Containers/APP/Data/Downloads` is `/Users/me/Downloads`; any other path is kept as it is.
String downloadsOutsideContainer(String path) {
  final i = path.indexOf('/Library/Containers/');
  return i > 0 ? '${path.substring(0, i)}/Downloads' : path;
}

/// The file the person chose, or null when they cancelled.
Future<File?> chooseLogFile() async {
  final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
  final where = await getSaveLocation(
    initialDirectory: await realDownloads(),
    suggestedName: 'tv-setup-log-$stamp.txt',
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Text', extensions: ['txt']),
    ],
    confirmButtonText: 'Save',
  );
  return where == null ? null : File(where.path);
}

/// What to tell the person when saving failed, from the real cause. Only a full disk mentions free space.
String exportErrorMessage(FileSystemException e) {
  final code = e.osError?.errorCode;
  final text = '${e.osError?.message ?? ''} ${e.message}'.toLowerCase();
  // ENOSPC is 28 on macOS and Linux; Windows says ERROR_DISK_FULL (112) or ERROR_HANDLE_DISK_FULL (39).
  final full = (Platform.isWindows ? (code == 112 || code == 39) : code == 28) || text.contains('no space left');
  return full
      ? 'There isn\'t enough free space there. Free some up or choose another place, then try again.'
      : 'The log could not be saved there. Try another folder.';
}
