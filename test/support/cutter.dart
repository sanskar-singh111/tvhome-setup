// A stand-in for the Mac's Vision (platform/cut_out.dart): figures drawn in code, sized and cut the way CutOut.swift
// does it, and a TMDB whose pictures are placeholders. Nothing here comes from TMDB or shows a real film.
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tvsetup/core/tmdb.dart';
import 'package:tvsetup/platform/cut_out.dart';

import '../watchlist_test.dart' show FakeTmdb, goodTmdb, json;
import 'posters.dart';

/// A plain figure, head, shoulders and body in flat colours, on a clear background.
Uint8List placeholderFigure(int n, {int w = 240, int h = 480}) {
  final p = img.Image(width: w, height: h, numChannels: 4);
  final body = [
    img.ColorRgba8(192, 58, 43, 255),
    img.ColorRgba8(43, 108, 192, 255),
    img.ColorRgba8(58, 154, 91, 255),
    img.ColorRgba8(192, 138, 43, 255),
  ][n % 4];
  img.fillCircle(p, x: w ~/ 2, y: (h * 0.42).round(), radius: (w * 0.42).round(), color: body, antialias: true);
  img.fillRect(p, x1: (w * 0.08).round(), y1: (h * 0.42).round(), x2: (w * 0.92).round(), y2: h - 1, color: body);
  final skin = img.ColorRgba8(224, 214, 200, 255);
  img.fillCircle(p, x: w ~/ 2, y: (h * 0.16).round(), radius: (h * 0.12).round(), color: skin, antialias: true);
  return img.encodePng(p);
}

class FakeCutter extends CutOutMaker {
  FakeCutter({this.can = true, this.people = 3, this.fails = false, this.renderFails = false, List<Uint8List>? figures})
    : figures = figures ?? [for (var i = 0; i < people; i++) placeholderFigure(i)];

  bool can, fails, renderFails;
  final int people;
  final List<Uint8List> figures;

  /// What was asked for.
  final looked = <int>[], rendered = <({int height, int rows})>[];
  bool sawLead = false;

  @override
  Future<bool> available() async => can;

  @override
  Future<List<FoundCutOut>> find(List<Uint8List> pictures, {Uint8List? lead, void Function(int done)? progress}) async {
    looked.add(pictures.length);
    sawLead = lead != null;
    progress?.call(1);
    if (fails) throw const CutOutFailed('vision');
    return [
      for (final (i, f) in figures.indexed)
        (png: f, faceTop: 0.05 + i * 0.01, faceHeight: 0.2, faceX: 0.5, color: const ['#D9333D', '#4587D9'][i % 2]),
    ];
  }

  @override
  Future<({Uint8List image, Uint8List glow})> render(Uint8List figure, {required int height, required int rows}) async {
    if (renderFails) throw const CutOutFailed('render');
    rendered.add((height: height, rows: rows));
    final whole = img.copyResize(img.decodePng(figure)!, height: height);
    final top = img.copyCrop(whole, x: 0, y: 0, width: whole.width, height: rows);
    final small = img.Image(width: top.width ~/ 4 + 54, height: rows ~/ 4 + 54, numChannels: 4);
    return (image: img.encodePng(top), glow: img.encodePng(small));
  }

  @override
  Future<Uint8List> scene(Uint8List picture) async => placeholderPicture(2, w: 1280, h: 720);
}

/// [goodTmdb], with pictures: two posters without words, one in English, one in another language, two backdrops.
FakeTmdb picturesTmdb({bool none = false}) {
  final good = goodTmdb();
  return FakeTmdb((url, headers) {
    if (url.host == TmdbClient.imageHost)
      return (status: 200, body: placeholderPicture(url.path.length, w: 78, h: 117));
    if (!RegExp(r'^/3/(movie|tv)/\d+$').hasMatch(url.path)) return good.answer(url, headers);
    Map<String, Object?> pic(String path, String? lang, num votes) => {
      'file_path': '/$path.jpg',
      'iso_639_1': lang,
      'vote_average': votes,
      'vote_count': 3,
      'width': 2000,
    };
    final tv = url.path.startsWith('/3/tv/');
    return json(200, {
      'images': none
          ? {'posters': <Object>[], 'backdrops': <Object>[]}
          : {
              'posters': [
                pic('plain2', null, 4),
                pic('english', 'en', 9),
                pic('plain1', 'xx', 6),
                pic('hindi', 'hi', 9),
              ],
              'backdrops': [pic('scene2', null, 3), pic('worded', 'en', 9), pic('scene1', null, 8)],
            },
      tv ? 'aggregate_credits' : 'credits': {
        'cast': [
          {'name': 'Someone', 'profile_path': '/lead.jpg'},
          {'name': 'Someone else', 'profile_path': '/other.jpg'},
        ],
      },
    });
  });
}
