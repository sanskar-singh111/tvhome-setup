// Nothing risky happens while something is playing. Checked right before every step that changes the TV.
//
// Ported from TV Studio (MonitorParse.media, MonitorParse.tvSessions, MonitorStop.liveTVBlock). Anything the TV
// doesn't say counts as "playing": the guard only lets a step through when the TV positively says nothing is on.
import 'device_profile.dart' show sections;

enum MediaKind { nothing, paused, playing }

class Playback {
  const Playback({required this.front, required this.media, required this.mediaPackage, required this.tvSessions});

  /// The app in front, or null when the TV didn't say.
  final String? front;
  final MediaKind? media;
  final String? mediaPackage;

  /// Open sessions on HDMI, the tuner or Live TV; null when the TV didn't say.
  final int? tvSessions;

  static const command =
      "echo @@front; dumpsys window displays | grep -E 'mCurrentFocus|mFocusedApp'; "
      "echo @@media; dumpsys media_session | grep -E 'Sessions Stack|package=|state=PlaybackState'; "
      "echo @@tvinput; dumpsys tv_input 2>&1 | sed -n \"/Can't find service/p; /sessionStateMap/,/mCallbacks/p\"";

  static Playback parse(String out) {
    final s = sections(out);
    final media = parseMedia(s['media'] ?? '');
    return Playback(
      front: parseFront(s['front'] ?? ''),
      media: media?.$1,
      mediaPackage: media?.$2,
      tvSessions: parseTvSessions(s['tvinput'] ?? ''),
    );
  }

  static String? parseFront(String text) {
    for (final key in ['mCurrentFocus=', 'mFocusedApp=']) {
      for (final line in text.split('\n').where((l) => l.contains(key))) {
        for (final word in line.split(RegExp(r'[ {}]'))) {
          if (!word.contains('/')) continue;
          final pkg = word.substring(0, word.indexOf('/'));
          if (pkg.contains('.')) return pkg;
        }
      }
    }
    return null;
  }

  /// Playing wins over paused; paused counts too, since it matters as much.
  static (MediaKind, String?)? parseMedia(String text) {
    if (!text.contains('Sessions Stack')) return null;
    String? package, paused;
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('package=')) package = line.substring(8);
      final i = line.indexOf('PlaybackState {state=');
      if (i < 0) continue;
      final state = int.tryParse(RegExp(r'^\d+').stringMatch(line.substring(i + 21)) ?? '') ?? 0;
      // 3 playing, 4 and 5 winding, 6 buffering, 8 connecting, 9 skipping, 10 next, 11 queue item
      if (const {3, 4, 5, 6, 8, 9, 10, 11}.contains(state)) return (MediaKind.playing, package);
      if (state == 2) paused ??= package;
    }
    return paused != null ? (MediaKind.paused, paused) : (MediaKind.nothing, null);
  }

  static int? parseTvSessions(String text) {
    // A TV without the TV input framework has no inputs that could be showing anything.
    if (text.contains("Can't find service")) return 0;
    if (!text.contains('sessionStateMap')) return null;
    return text.split('\n').where((l) => l.trim().startsWith('inputId:')).length;
  }

  /// Why a change must wait, in words for the person at the TV, or null when it's clear to go ahead.
  String? get block {
    if (front == null) return "The TV didn't say what's on screen.";
    if (media == null) return "The TV didn't say whether anything is playing.";
    if (media == MediaKind.playing) return 'Something is playing on the TV. Stop it first.';
    if (media == MediaKind.paused) return 'Something is paused on the TV. Stop it or close the app first.';
    if (tvSessions == null) return "The TV didn't say whether an input is showing.";
    if (tvSessions! > 0) return 'An input or Live TV is showing. Switch to Home first.';
    return null;
  }
}
