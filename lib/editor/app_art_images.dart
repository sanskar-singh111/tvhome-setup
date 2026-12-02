// The TV's app pictures (setup's appArt, PNG bytes by package), decoded for the mini TV, with the glow colour the
// launcher takes from each (app_colour.dart). Decoding runs on the engine's image threads (instantiateImageCodec),
// never inside a frame; the mini TV gets everything new in one change, so the dock repaints once however many
// pictures arrive.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'app_colour.dart';

class AppArtImages extends ChangeNotifier {
  /// The decoded pictures by package. A new map each time something changes, so a painter can compare by identity.
  Map<String, ui.Image> images = const {};

  /// Each picture's glow colour as the launcher samples it, by package. A new map whenever [images] changes.
  Map<String, ui.Color> colors = const {};

  Map<String, Uint8List> _from = const {};
  int _run = 0;
  bool _gone = false;

  /// Decodes what's new or changed in [bytes] and drops what's gone. A picture that won't decode is left out (its
  /// app keeps the letter tile). True when the pictures shown changed.
  Future<bool> update(Map<String, Uint8List> bytes) async {
    if (identical(bytes, _from)) return false;
    final run = ++_run;
    final fresh = <String, ui.Image>{};
    final freshColors = <String, ui.Color>{};
    for (final e in bytes.entries) {
      if (identical(_from[e.key], e.value) && images.containsKey(e.key)) continue;
      final img = await decode(e.value);
      final colour = img == null ? null : await AppColour.fromPicture(e.value);
      if (colour != null) freshColors[e.key] = colour;
      if (_gone || run != _run) {
        img?.dispose();
        for (final i in fresh.values) {
          i.dispose();
        }
        return false;
      }
      if (img != null) fresh[e.key] = img;
    }
    final next = <String, ui.Image>{
      for (final k in bytes.keys)
        if (fresh[k] != null) k: fresh[k]! else if (images[k] != null && identical(_from[k], bytes[k])) k: images[k]!,
    };
    // A picture already drawn keeps its own reference; dropping ours only frees it once nothing draws it.
    for (final e in images.entries) {
      if (!identical(next[e.key], e.value)) e.value.dispose();
    }
    _from = bytes;
    if (mapEquals(next, images)) return false;
    colors = {for (final k in next.keys) k: ?(freshColors[k] ?? colors[k])};
    images = next;
    notifyListeners();
    return true;
  }

  static Future<ui.Image?> decode(Uint8List b) async {
    try {
      final codec = await ui.instantiateImageCodec(b);
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _gone = true;
    for (final i in images.values) {
      i.dispose();
    }
    images = const {};
    super.dispose();
  }
}
