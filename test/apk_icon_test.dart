// An app's own icon, read from its APK on the TV in pieces (core/apk_icon.dart) and drawn as the launcher's icon dock
// draws it (editor/icon_draw.dart). The APKs are the launcher this app ships and a made-up one (fixtures/icon).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/apk_icon.dart';
import 'package:tvsetup/core/app_art.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/editor/icon_draw.dart';

/// A TV with one app, whose APK is [bytes].
class _ApkTv implements TvShell {
  _ApkTv(this.bytes, {this.paths = const ['/data/app/~~x==/com.example.icon-y==/base.apk']});
  final Uint8List bytes;
  final List<String> paths;
  final commands = <String>[];
  int sent = 0;

  @override
  Future<String> run(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    if (command.startsWith('pm path ')) return [for (final p in paths) 'package:$p'].join('\n');
    if (command.startsWith('stat -c %s ')) return [for (final _ in "'/".allMatches(command)) bytes.length].join('\n');
    throw StateError(command);
  }

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    commands.add(command);
    final m = RegExp(r"^dd if='([^']+)' bs=(\d+) skip=(\d+) count=(\d+) 2>/dev/null$").firstMatch(command)!;
    final bs = int.parse(m[2]!), from = int.parse(m[3]!) * bs, to = from + int.parse(m[4]!) * bs;
    final part = Uint8List.sublistView(bytes, from, to > bytes.length ? bytes.length : to);
    sent += part.length;
    return part;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Future<({int width, int height, ui.Color Function(double x, double y) at})> pixels(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final i = (await codec.getNextFrame()).image;
  final d = (await i.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  return (
    width: i.width,
    height: i.height,
    at: (double x, double y) {
      final o = ((y * i.height).floor() * i.width + (x * i.width).floor()) * 4;
      return ui.Color.fromARGB(d.getUint8(o + 3), d.getUint8(o), d.getUint8(o + 1), d.getUint8(o + 2));
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final made = File('test/fixtures/icon/icon.apk').readAsBytesSync();
  // Fetched by tool/fetch_launcher.sh and not in the repository, so CI's test job doesn't have it.
  final launcher = File('assets/launcher/launcher.apk');

  test('the TV activity\'s adaptive icon, drawn full bleed: its two layers, a circle and a gradient', () async {
    final tv = _ApkTv(made);
    final art = await ApkIcon.read(tv, 'com.example.icon', sdk: 34);
    expect(art, isA<AdaptiveArt>().having((a) => a.layers, 'layers', hasLength(2)));
    final p = await pixels((await IconDraw.png(art!))!);
    expect((p.width, p.height), (IconDraw.side, IconDraw.side));
    expect(p.at(0.02, 0.02), const ui.Color(0xFF2040E0), reason: 'the background reaches the corners, no mask');
    expect(p.at(0.5, 0.25), const ui.Color(0xFFFFFFFF), reason: 'the circle: 24 of the 36 units that show');
    expect(p.at(0.5, 0.12), const ui.Color(0xFF2040E0));
    // The square in the middle is twice as wide as high, green at its left end and red at its right.
    final left = p.at(0.41, 0.5), right = p.at(0.59, 0.5);
    expect(left.g > left.r && right.r > right.g, isTrue, reason: '$left $right');
    expect(p.at(0.5, 0.42), const ui.Color(0xFFFFFFFF));
  });

  test('a picture at the highest density, read in a few pieces', () async {
    final shipped = launcher.readAsBytesSync();
    final tv = _ApkTv(shipped);
    final art = await ApkIcon.read(tv, 'io.github.sanskar_singh111.tvhome', sdk: 31);
    expect(art, isA<PictureArt>());
    final png = (await IconDraw.png(art!))!;
    expect(AppArt.pngSize(png), (width: 192, height: 192));
    expect(tv.sent, lessThan(shipped.length ~/ 2));
    expect(tv.commands.every((c) => c.startsWith(RegExp('pm path |stat -c %s |dd if='))), isTrue, reason: 'only reads');
  }, skip: launcher.existsSync() ? false : 'no launcher APK in this checkout');

  test('an old-style icon is trimmed and laid on its own edge\'s colour; one with no clear margin stays', () async {
    Future<Uint8List> draw(int size, void Function(ui.Canvas) f) async {
      final rec = ui.PictureRecorder();
      f(ui.Canvas(rec));
      final i = await rec.endRecording().toImage(size, size);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }

    const red = ui.Color(0xFFE02020);
    final round = await draw(96, (c) => c.drawCircle(const ui.Offset(48, 48), 30, ui.Paint()..color = red));
    final p = await pixels((await IconDraw.png(PictureArt(round)))!);
    expect(p.width, 96, reason: 'its own size, which says how sharp it is');
    expect(p.at(0, 0), red);
    expect(p.at(0.5, 0.5), red);
    final full = await draw(48, (c) => c.drawColor(red, ui.BlendMode.src));
    expect((await pixels((await IconDraw.png(PictureArt(full)))!)).width, 48);
    expect(await IconDraw.png(PictureArt(Uint8List.fromList([1, 2, 3]))), isNull);
  });

  test('what can\'t be read gives nothing, says why, and never throws', () async {
    final said = <String>[];
    expect(await ApkIcon.read(_ApkTv(made), 'x;reboot', sdk: 34), isNull);
    expect(await ApkIcon.read(_ApkTv(made, paths: const []), 'com.example.icon', sdk: 34), isNull);
    final odd = _ApkTv(made, paths: const ["/data/app/a'b/base.apk"]);
    expect(await ApkIcon.read(odd, 'com.example.icon', sdk: 34), isNull);
    expect(odd.commands, hasLength(1), reason: 'a path that isn\'t a plain one never reaches a command');
    final junk = Uint8List.fromList(List.filled(9000, 7));
    expect(await ApkIcon.read(_ApkTv(junk), 'com.example.icon', sdk: 34, log: said.add), isNull);
    expect(said.single, contains('not a zip'));
    for (var cut = 200; cut < made.length; cut += 97) {
      final broken = Uint8List.fromList(made)..fillRange(cut, cut + 40, 0xFF);
      await ApkIcon.read(_ApkTv(broken), 'com.example.icon', sdk: 34, log: said.add);
    }
  });

  test('paths in every form of SVG\'s line language', () {
    ui.Rect box(String d) => IconDraw.path(d).getBounds();
    expect(box('M1,2h8v6h-8z'), const ui.Rect.fromLTRB(1, 2, 9, 8));
    expect(box('m1 2 8 0 0 6-8 0Z'), const ui.Rect.fromLTRB(1, 2, 9, 8));
    final circle = box('M54,54m-24,0a24,24 0,1 1,48 0a24,24 0,1 1,-48 0');
    expect(circle.width, closeTo(48, 0.5));
    expect(circle.height, closeTo(48, 0.5));
    expect(box('M0 0a1 1 0 0110 0').width, closeTo(10, 0.2), reason: 'arc flags written without spaces');
    expect(box('M0 0C0 5 10 5 10 0S20-5 20 0').right, closeTo(20, 0.01));
  });
}
