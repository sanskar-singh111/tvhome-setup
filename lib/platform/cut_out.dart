// Cutting a character out of a picture: Apple's Vision, through the Mac runner (CutOut.swift, CutOutChannel.swift), off
// the main thread. Only on macOS 14 or newer; everywhere else [CutOutMaker.available] is false and nothing is asked.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A cut-out to choose from: the whole figure (a PNG at its picture's size), where its face is, and its glow's colour.
typedef FoundCutOut = ({Uint8List png, double faceTop, double faceHeight, double faceX, String color});

/// Vision couldn't work on this Mac (as opposed to finding no one, which is an empty list).
class CutOutFailed implements Exception {
  const CutOutFailed(this.code);
  final String code;
}

class CutOutMaker {
  static const _channel = MethodChannel('tvsetup/cutout');
  static int _run = 0;
  static final Map<int, void Function(int done)> _progress = {};

  Future<bool> available() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return false;
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The best characters in [pictures], best first; empty when there is none. [lead] is a photo of the lead actor, to
  /// find them among the others. [progress] says how many pictures have been looked at.
  Future<List<FoundCutOut>> find(List<Uint8List> pictures, {Uint8List? lead, void Function(int done)? progress}) async {
    final run = ++_run;
    if (progress != null) _progress[run] = progress;
    _channel.setMethodCallHandler((call) async {
      final a = call.arguments;
      if (call.method == 'progress' && a is Map && a['done'] is int) _progress[a['run']]?.call(a['done'] as int);
    });
    try {
      final list = await _ask<List<Object?>>('find', {'pictures': pictures, 'lead': lead, 'run': run});
      return [
        for (final f in list)
          if (f case {
            'png': final Uint8List png,
            'color': final String color,
            'face': [final double top, final double height, final double x],
          })
            (png: png, faceTop: top, faceHeight: height, faceX: x, color: color),
      ];
    } finally {
      _progress.remove(run);
    }
  }

  /// [figure] as the TV gets it: [height] pixels tall, only its top [rows], with its glow.
  Future<({Uint8List image, Uint8List glow})> render(Uint8List figure, {required int height, required int rows}) async {
    final r = await _ask<Map<Object?, Object?>>('render', {'figure': figure, 'height': height, 'rows': rows});
    if (r case {'png': final Uint8List png, 'glow': final Uint8List glow}) return (image: png, glow: glow);
    throw const CutOutFailed('answer');
  }

  /// The scene behind the lineup, from [picture].
  Future<Uint8List> scene(Uint8List picture) => _ask<Uint8List>('scene', {'picture': picture});

  Future<T> _ask<T>(String method, Map<String, Object?> args) async {
    try {
      final r = await _channel.invokeMethod<T>(method, args);
      return r ?? (throw const CutOutFailed('answer'));
    } on PlatformException catch (e) {
      throw CutOutFailed(e.code);
    } on MissingPluginException {
      throw const CutOutFailed('missing');
    }
  }
}
