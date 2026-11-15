// A note on this device that setup has started on a TV and not finished, so a run that was cut off (the app killed, the
// phone switched off, the battery gone) is offered again at the next start: connect to that TV, then finish setup or
// undo everything. Every setup step can be run again safely, and the backup's first record wins.
//
// Written whole to a temporary file and renamed, like the TV backup on this device. Removed when setup reaches Done
// or Undo everything finishes; a step that failed keeps it, because the TV is then part way.
import 'dart:convert';
import 'dart:io';

class UnfinishedSetup {
  const UnfinishedSetup({
    required this.tvId,
    required this.name,
    required this.host,
    required this.port,
    required this.startedAt,
    required this.steps,
    required this.done,
  });

  final String tvId;

  /// What the TV is called (its model), for the note.
  final String name;
  final String host;
  final int port;
  final DateTime startedAt;

  /// The planned steps, by id and title, in order.
  final List<({String id, String title})> steps;

  /// The ids of the steps that finished.
  final Set<String> done;

  /// The first step that didn't finish, or null when all did (cut off right before Done).
  ({String id, String title})? get stoppedAt {
    for (final s in steps) {
      if (!done.contains(s.id)) return s;
    }
    return null;
  }

  /// True once a step that changes the TV has finished; only saving the backup changes nothing.
  bool get changedTv => done.any((d) => d != 'backup');

  Map<String, Object?> toJson() => {
    'tvId': tvId,
    'name': name,
    'host': host,
    'port': port,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'steps': [
      for (final s in steps) {'id': s.id, 'title': s.title},
    ],
    'done': done.toList(),
  };

  static UnfinishedSetup? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return UnfinishedSetup(
        tvId: j['tvId'] as String,
        name: j['name'] as String,
        host: j['host'] as String,
        port: j['port'] as int,
        startedAt: DateTime.parse(j['startedAt'] as String),
        steps: [for (final s in j['steps'] as List) (id: (s as Map)['id'] as String, title: s['title'] as String)],
        done: {for (final d in j['done'] as List) d as String},
      );
    } catch (_) {
      return null;
    }
  }

  UnfinishedSetup withDone(String id) => UnfinishedSetup(
    tvId: tvId,
    name: name,
    host: host,
    port: port,
    startedAt: startedAt,
    steps: steps,
    done: {...done, id},
  );
}

class SetupJournal {
  SetupJournal(this.folder);
  final Directory folder;

  File get file => File('${folder.path}/unfinished-setup.json');

  UnfinishedSetup? read() {
    try {
      if (!file.existsSync()) return null;
      return UnfinishedSetup.fromJson(jsonDecode(file.readAsStringSync()));
    } catch (_) {
      return null;
    }
  }

  void write(UnfinishedSetup s) {
    folder.createSync(recursive: true);
    final t = File('${file.path}.new')..writeAsStringSync(jsonEncode(s.toJson()), flush: true);
    t.renameSync(file.path);
  }

  void clear() {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}
