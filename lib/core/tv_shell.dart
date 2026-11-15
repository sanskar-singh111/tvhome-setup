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

/// The connection to the TV ended before a command's answer was complete (dropped, or closed by the app). What came
/// back is never used: the work that needed it stops, and is started again from the beginning once connected.
class LinkDropped implements Exception {
  const LinkDropped([this.detail = 'the connection ended before the answer was complete']);
  final String detail;
  @override
  String toString() => 'LinkDropped: $detail';
}

/// A folder listing that didn't arrive whole: its end marker is missing, or it has fewer files than the TV counted.
/// Never used as a partial count.
class IncompleteListing implements Exception {
  const IncompleteListing(this.detail);
  final String detail;
  @override
  String toString() => 'IncompleteListing: $detail';
}

/// True when [e] means the answer was cut off, so the work should reconnect and start again.
bool isCutOff(Object e) => e is LinkDropped || e is IncompleteListing;
