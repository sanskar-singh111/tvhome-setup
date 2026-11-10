import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/app_art.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/tv_shell.dart';
import 'package:tvsetup/editor/app_art_images.dart';

/// A real PNG of [w] x [h] in one colour, made the way the engine writes one.
Future<Uint8List> png(int w, int h, ui.Color color) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = color);
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

class _ArtTv implements TvShell {
  _ArtTv(this.pictures);
  final Map<String, Uint8List> pictures;
  final asked = <String>[];

  @override
  Future<Uint8List> runBytes(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    asked.add(command);
    for (final e in pictures.entries) {
      if (command.contains('/app_art/${e.key}.png ')) return e.value;
    }
    return Uint8List(0); // what `content read` prints for a refused URI, with its error sent to /dev/null
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const launcher = LauncherInfo(package: 'io.github.sanskar_singh111.tvhome', versionName: '2.8', minSdk: 26);

  test('only launcher 2.8 and later are asked', () {
    expect(AppArt.serves('2.8'), isTrue);
    expect(AppArt.serves('2.9'), isTrue);
    expect(AppArt.serves('2.10'), isTrue);
    expect(AppArt.serves('3.0'), isTrue);
    expect(AppArt.serves('2.8.1'), isTrue);
    expect(AppArt.serves('2.7'), isFalse);
    expect(AppArt.serves('2'), isFalse);
    expect(AppArt.serves('1.9'), isFalse);
    expect(AppArt.serves(null), isFalse);
    expect(AppArt.serves('2.8-beta'), isFalse);
    expect(AppArt.serves(''), isFalse);
  });

  test('package names are checked before they reach a command or a file name', () {
    expect(AppArt.validPackage('com.netflix.ninja'), isTrue);
    expect(AppArt.validPackage('org.x_b.Kodi2'), isTrue);
    for (final bad in ['netflix', '../x.y', 'a.b;reboot', 'a.b c', 'a..b', '.a.b', 'a.1b', 'a.b/c', r'a.b$(id)', '']) {
      expect(AppArt.validPackage(bad), isFalse, reason: bad);
    }
    expect(
      AppArt.command(launcher, 'com.netflix.ninja'),
      'content read --uri content://io.github.sanskar_singh111.tvhome.theme/app_art/com.netflix.ninja.png 2>/dev/null',
    );
  });

  test('a PNG is checked: its signature, its header and its size', () async {
    final banner = await png(400, 225, const ui.Color(0xFFE50914));
    expect(AppArt.pngSize(banner), (width: 400, height: 225));
    expect(AppArt.isBanner(400, 225), isTrue);
    expect(AppArt.isBanner(128, 128), isFalse);
    expect(AppArt.pngSize(Uint8List(0)), isNull);
    expect(AppArt.pngSize(Uint8List.fromList('Error: no such file'.codeUnits + List.filled(40, 32))), isNull);
    final huge = Uint8List.fromList(banner)..buffer.asByteData().setUint32(16, 5000);
    expect(AppArt.pngSize(huge), isNull, reason: 'wider than any tile picture');
    expect(AppArt.pngSize(Uint8List(AppArt.maxBytes + 1)..setRange(0, banner.length, banner)), isNull);
  });

  test('reads each picture once, keeps it per TV, and leaves out what the TV refuses', () async {
    final dir = Directory.systemTemp.createTempSync('tvsetup-art');
    addTearDown(() => dir.deleteSync(recursive: true));
    final netflix = await png(400, 225, const ui.Color(0xFFE50914));
    final vlc = await png(128, 128, const ui.Color(0xFFFF8800));
    final tv = _ArtTv({
      'com.netflix.ninja': netflix,
      'org.videolan.vlc': vlc,
      'com.broken.app': Uint8List.fromList([1, 2, 3]),
    });
    final art = AppArt(AppArt.folderFor(dir, 'abc123'));
    final r = await art.fetch(tv, launcher, [
      'com.netflix.ninja',
      'org.videolan.vlc',
      'com.broken.app',
      'x;rm -rf',
      'com.gone.app',
    ]);
    expect(r.got.keys, ['com.netflix.ninja', 'org.videolan.vlc']);
    expect(r.missing, ['com.broken.app', 'x;rm -rf', 'com.gone.app']);
    expect(tv.asked.length, 4, reason: 'a bad package name is never sent');
    expect(tv.asked.any((c) => c.contains('rm -rf')), isFalse);
    expect(File('${dir.path}/app-art/abc123/com.netflix.ninja.png').readAsBytesSync(), netflix);
    expect(dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.new')), isEmpty);
    // Next time, from this computer: a second TV sees none of them.
    expect((await art.cached(['com.netflix.ninja', 'org.videolan.vlc', 'com.broken.app'])).keys, [
      'com.netflix.ninja',
      'org.videolan.vlc',
    ]);
    expect(await AppArt(AppArt.folderFor(dir, 'other')).cached(['com.netflix.ninja']), isEmpty);
  });

  test('pictures are decoded once, and a broken one is left out', () async {
    final a = AppArtImages();
    final netflix = await png(400, 225, const ui.Color(0xFFE50914));
    var notified = 0;
    a.addListener(() => notified++);
    final first = {'com.netflix.ninja': netflix, 'com.broken.app': Uint8List.fromList(List.filled(64, 7))};
    expect(await a.update(first), isTrue);
    expect(a.images.keys, ['com.netflix.ninja']);
    expect([a.images['com.netflix.ninja']!.width, a.images['com.netflix.ninja']!.height], [400, 225]);
    final shown = a.images;
    expect(await a.update(first), isFalse, reason: 'the same bytes: nothing to do');
    expect(identical(a.images, shown), isTrue);
    expect(await a.update({...first}), isFalse, reason: 'a new map with the same pictures: nothing decoded again');
    final vlc = await png(128, 128, const ui.Color(0xFFFF8800));
    expect(await a.update({'com.netflix.ninja': netflix, 'org.videolan.vlc': vlc}), isTrue);
    expect(identical(a.images['com.netflix.ninja'], shown['com.netflix.ninja']), isTrue);
    expect(await a.update(const {}), isTrue);
    expect(a.images, isEmpty);
    expect(notified, 3);
    a.dispose();
  });
}
