// What happened, for "Export log". Nothing personal goes in: addresses lose their last part, the TV's serial and Wi-Fi
// names are never recorded, and the key fingerprint stays out.
class SetupLog {
  final _lines = <String>[];
  final DateTime started = DateTime.now();

  List<String> get lines => List.unmodifiable(_lines);

  void add(String message) {
    final t = DateTime.now().difference(started);
    final stamp = '${(t.inMilliseconds / 1000).toStringAsFixed(1).padLeft(7)}s';
    _lines.add('$stamp  ${redact(message)}');
  }

  static String redact(String s) => s
      .replaceAllMapped(RegExp(r'\b(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}\b'), (m) => '${m[1]}.x')
      .replaceAll(RegExp(r'([0-9A-F]{2}:){15}[0-9A-F]{2}'), '[key fingerprint]')
      .replaceAll(RegExp(r'adb-[A-Za-z0-9]+-[A-Za-z0-9]+'), 'adb-[serial]');

  String export({required String appVersion}) =>
      ['TV Setup $appVersion log, started ${started.toUtc().toIso8601String()}', '', ..._lines, ''].join('\n');
}
