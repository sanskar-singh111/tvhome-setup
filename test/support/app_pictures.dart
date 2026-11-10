// Stand-in app pictures for tests, the sizes launcher 2.8 sends: a 400 x 225 banner for the first app and 128 px
// icons for the rest, each a plain shape in the app's colour (no real app's artwork).
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:tvsetup/editor/mini_apps.dart';

Future<Uint8List> pictureOf(MiniApp app, {required bool banner}) async {
  final w = banner ? 400 : 128, h = banner ? 225 : 128;
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  final all = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  c.drawRect(all, ui.Paint()..color = banner ? const ui.Color(0xFFF4F4F4) : app.color);
  c.drawCircle(
    all.center,
    h * 0.24,
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = h * 0.06
      ..color = banner ? app.color : const ui.Color(0xFFFFFFFF),
  );
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

/// PNG bytes for [apps], as setup's appArt holds them.
Future<Map<String, Uint8List>> appPictures(List<MiniApp> apps) async => {
  for (var i = 0; i < apps.length; i++) apps[i].package: await pictureOf(apps[i], banner: i == 0),
};
