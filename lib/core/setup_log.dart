// What happened, for "Export log". Nothing personal goes in: addresses lose their last part, the TV's serial and Wi-Fi
// names are never recorded, and the key fingerprint stays out.
//
// With a [file], every line is also appended there as it happens, so the log survives the app closing (frame times
// included). At about [maxBytes] the file rolls over: it becomes the one older file (".1") and a new one starts.
import 'dart:io';

class SetupLog {
  SetupLog({this.file, this.maxBytes = 2 * 1024 * 1024}) {
    _write('--- TV Setup started ${started.toUtc().toIso8601String()} ---');
  }

  final File? file;
  final int maxBytes;
  final _lines = <String>[];
  final DateTime started = DateTime.now();

  List<String> get lines => List.unmodifiable(_lines);

  /// Called with each message as it's added (the frame stats take them as the actions slow frames follow).
  void Function(String message)? onAdd;

  File? get olderFile => file == null ? null : File('${file!.path}.1');

  void add(String message) {
    final t = DateTime.now().difference(started);
    final stamp = '${(t.inMilliseconds / 1000).toStringAsFixed(1).padLeft(7)}s';
    final line = '$stamp  ${redact(message)}';
    _lines.add(line);
    _write(line);
    onAdd?.call(message);
  }

  /// An action too frequent to write down (a slider being dragged), passed on for matching slow frames only.
  void mark(String message) => onAdd?.call(message);

  void _write(String line) {
    final f = file;
    if (f == null) return;
    try {
      f.parent.createSync(recursive: true);
      if (f.existsSync() && f.lengthSync() > maxBytes) f.renameSync(olderFile!.path); // replaces the older one
      f.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // A log that can't be written must never stop setup; the lines are still kept in memory.
    }
  }

  static String redact(String s) => s
      .replaceAllMapped(RegExp(r'\b(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}\b'), (m) => '${m[1]}.x')
      .replaceAll(RegExp(r'([0-9A-F]{2}:){15}[0-9A-F]{2}'), '[key fingerprint]')
      .replaceAll(RegExp(r'adb-[A-Za-z0-9]+-[A-Za-z0-9]+'), 'adb-[serial]');

  /// The whole log: earlier sessions from the files first (older file, then current), else this session from memory.
  String export({required String appVersion}) {
    final f = file;
    if (f != null && f.existsSync()) {
      final older = olderFile!.existsSync() ? olderFile!.readAsStringSync() : '';
      return 'TV Setup $appVersion log\n\n$older${f.readAsStringSync()}';
    }
    return ['TV Setup $appVersion log, started ${started.toUtc().toIso8601String()}', '', ..._lines, ''].join('\n');
  }
}
