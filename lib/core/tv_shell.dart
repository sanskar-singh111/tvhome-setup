import 'dart:typed_data';

/// What the app needs from a TV connection. TvLink is the real one; tests use a fake that records commands.
abstract interface class TvShell {
  Future<String> run(String command, {Duration timeout});

  /// [run] with the output as bytes, untouched (a picture).
  Future<Uint8List> runBytes(String command, {Duration timeout});
  Future<void> push(Uint8List data, String remote);
  Future<String> install(Uint8List apk);
  Future<Uint8List> pull(String remote);
}
