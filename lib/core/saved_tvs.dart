// The TVs that finished setup on this device, so the next launch opens straight on the editor (saved-tvs.json in the
// app's support folder): each one's name, model, last address, and what the editor needs to open before the TV
// answers. "Forget this TV" removes it.
//
// A TV is told from every other by its identity: its serial number and Android ID, which only a factory reset changes,
// hashed on this device with a random key that never leaves it (tv-id-key). The numbers themselves are never kept,
// shown or logged, and neither is the hash. An address is only where to look first: a home router hands them out again,
// so a TV is used only once its identity matches (SetupController.connectSaved).
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'device_profile.dart';
import 'installer.dart';
import 'tv_theme.dart';

/// Reads who a TV is. Null means it couldn't be told, which is never taken for a match.
abstract final class TvIdentity {
  static const command =
      'echo @@serial; getprop ro.serialno; echo @@android; settings get secure android_id; '
      'echo @@name; settings get global device_name; echo @@end';

  /// Numbers makers leave on every TV of a model.
  static bool _generic(String v) =>
      v.length < 6 ||
      RegExp(r'^(.)\1*$').hasMatch(v) ||
      const {
        'unknown',
        '0123456789abcdef',
        '1234567890abcdef',
        '123456789',
        '1234567890',
        '9774d56d682e549c',
      }.contains(v);

  /// The identity in [command]'s answer under [key]. Null when neither number tells this TV from another, and when the
  /// answer isn't whole (a TV that is still starting answers with an error), so half an answer never looks like
  /// another TV.
  static String? of(String out, List<int> key) {
    final s = sections(out);
    if (!s.containsKey('end')) return null;
    final serial = (s['serial'] ?? '').trim().toLowerCase(), android = (s['android'] ?? '').trim().toLowerCase();
    if (android != 'null' && !RegExp(r'^[0-9a-f]{1,16}$').hasMatch(android)) return null;
    final parts = [
      if (RegExp(r'^[\x21-\x7e]+$').hasMatch(serial) && !_generic(serial)) 'serial $serial',
      if (android != 'null' && !_generic(android)) 'android $android',
    ];
    if (parts.isEmpty) return null;
    return Hmac(sha256, key).convert(utf8.encode(parts.join('\n'))).toString().substring(0, 32);
  }

  /// The name the person gave the TV, or null.
  static String? nameIn(String out) {
    final v = (sections(out)['name'] ?? '').replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
    if (v.isEmpty || v == 'null' || v.contains('Exception') || v.startsWith('cmd:')) return null;
    return v.length <= 40 ? v : '${v.substring(0, 40).trimRight()}...';
  }
}

class SavedTv {
  const SavedTv({
    required this.id,
    required this.name,
    required this.host,
    required this.port,
    required this.wireless,
    required this.lastUsed,
    required this.info,
    this.labels = const {},
    this.homeApps,
    this.art = const {},
    this.theme,
    this.picture,
    this.themeUnread = false,
  });

  /// [TvIdentity]. Never shown or logged.
  final String id;

  /// The name the TV goes by, or its model.
  final String name;

  /// Where it was last.
  final String host;
  final int port;

  /// It was paired over Wireless debugging, where the port is another one each time.
  final bool wireless;
  final DateTime lastUsed;

  /// The TV as Model check last saw it: its model, firmware and launcher version among it.
  final DeviceInfo info;

  /// Its app names, the apps its Home shows, and the app versions the pictures kept here are of.
  final Map<String, String> labels;
  final List<String>? homeApps;
  final Map<String, int> art;

  /// The theme it last had, as far as this device saw; its files are in TvFileCache. Null before the editor read it.
  final TvTheme? theme;

  /// The picture drawn from the theme's scene (editor/tv_picture.dart): what it's drawn from, and its MD5 in
  /// TvFileCache. Never one with the person's own photo in it.
  final ({String key, String sum})? picture;

  /// The TV doesn't let its theme be read, and the person kept it.
  final bool themeUnread;

  String get model => info.displayName;

  SavedTv copyWith({
    String? name,
    String? host,
    int? port,
    bool? wireless,
    DateTime? lastUsed,
    DeviceInfo? info,
    Map<String, String>? labels,
    List<String>? homeApps,
    Map<String, int>? art,
    TvTheme? theme,
    ({String key, String sum})? picture,
    bool? themeUnread,
  }) => SavedTv(
    id: id,
    name: name ?? this.name,
    host: host ?? this.host,
    port: port ?? this.port,
    wireless: wireless ?? this.wireless,
    lastUsed: lastUsed ?? this.lastUsed,
    info: info ?? this.info,
    labels: labels ?? this.labels,
    homeApps: homeApps ?? this.homeApps,
    art: art ?? this.art,
    theme: theme ?? this.theme,
    picture: picture ?? this.picture,
    themeUnread: themeUnread ?? this.themeUnread,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'port': port,
    'wireless': wireless,
    'lastUsed': lastUsed.toUtc().toIso8601String(),
    'info': info.toSaved(),
    'labels': labels,
    'homeApps': homeApps,
    'art': art,
    'themeUnread': themeUnread,
    'picture': picture == null ? null : [picture!.key, picture!.sum],
    'theme': switch (theme) {
      null => null,
      final t => {
        'package': t.package,
        'sums': t.sums,
        'config': t.configBytes == null ? null : base64Encode(t.configBytes!),
        'removed': t.removed.toList(),
      },
    },
  };

  /// Null for anything that isn't a whole record: it's left out, and that TV goes through setup again.
  static SavedTv? fromJson(Object? j) {
    try {
      final m = j as Map<String, Object?>;
      final t = m['theme'] as Map<String, Object?>?;
      final id = m['id'] as String, package = t?['package'] as String?;
      if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id) || package != null && !packageRe.hasMatch(package)) return null;
      return SavedTv(
        id: id,
        name: m['name'] as String,
        host: m['host'] as String,
        port: m['port'] as int,
        wireless: m['wireless'] as bool,
        lastUsed: DateTime.parse(m['lastUsed'] as String),
        info: DeviceInfo.fromSaved(m['info'] as Map<String, Object?>),
        labels: Map<String, String>.from(m['labels'] as Map),
        homeApps: (m['homeApps'] as List?)?.cast<String>().toList(),
        art: Map<String, int>.from(m['art'] as Map),
        themeUnread: m['themeUnread'] as bool,
        picture: switch (m['picture']) {
          [final String key, final String sum] => (key: key, sum: sum),
          _ => null,
        },
        theme: t == null
            ? null
            : TvTheme(
                package: package!,
                sums: Map<String, String>.from(t['sums'] as Map),
                configBytes: t['config'] == null ? null : base64Decode(t['config'] as String),
                removed: {...(t['removed'] as List).cast<String>()},
              ),
      );
    } catch (_) {
      return null;
    }
  }
}

class SavedTvs {
  SavedTvs(this.folder) {
    _read();
  }
  final Directory folder;

  File get file => File('${folder.path}/saved-tvs.json');
  File get _keyFile => File('${folder.path}/tv-id-key');

  final _tvs = <SavedTv>[];

  /// Last used first.
  List<SavedTv> get all => List.unmodifiable(_tvs);
  bool get isEmpty => _tvs.isEmpty;
  SavedTv? byId(String? id) => _tvs.where((t) => t.id == id).firstOrNull;

  void _read() {
    try {
      final j = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      _tvs.addAll((j['tvs'] as List).map(SavedTv.fromJson).nonNulls);
      _sort();
    } catch (_) {} // none yet, or not readable: setup then runs as the first time
  }

  void _sort() => _tvs.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));

  void _write() => _whole(file, jsonEncode({'format': 1, 'tvs': _tvs}));

  /// Written whole to a temporary name and flushed, then renamed, like every record here.
  void _whole(File f, String text) {
    folder.createSync(recursive: true);
    final t = File('${f.path}.new')..writeAsStringSync(text, flush: true);
    t.renameSync(f.path);
  }

  /// Saves [t], in place of what was saved of the same TV.
  void put(SavedTv t) {
    _tvs
      ..removeWhere((o) => o.id == t.id)
      ..add(t);
    _sort();
    _write();
  }

  void forget(String id) {
    _tvs.removeWhere((t) => t.id == id);
    _write();
  }

  /// The random key this device's identities are made with; made once.
  late final List<int> key = () {
    try {
      final k = _keyFile.readAsStringSync().trim();
      if (RegExp(r'^[0-9a-f]{64}$').hasMatch(k)) return utf8.encode(k);
    } catch (_) {}
    final r = Random.secure();
    final k = [for (var i = 0; i < 32; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    _whole(_keyFile, k);
    return utf8.encode(k);
  }();

  /// The MD5s of every saved theme's files, for what TvFileCache keeps.
  Set<String> get themeFiles => {
    for (final t in _tvs) ...{...?t.theme?.themeSums.values, ?t.picture?.sum},
  };
}
