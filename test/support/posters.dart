// Placeholder posters and scenes for the watchlist's tests and screenshots, drawn in code: a flat colour, a lighter
// band and a big letter-like block. Nothing here comes from TMDB or shows a real film.
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tvsetup/core/tmdb.dart';
import 'package:tvsetup/core/watchlist.dart';

/// Colours the placeholders take in turn.
const _colours = [
  (0xC0, 0x3A, 0x2B),
  (0x2B, 0x6C, 0xC0),
  (0x3A, 0x9A, 0x5B),
  (0xC0, 0x8A, 0x2B),
  (0x7A, 0x3A, 0xC0),
  (0x2B, 0xA0, 0xA8),
  (0xA8, 0x2B, 0x7A),
];

/// A placeholder picture [w] x [h] in colour [n], as a JPEG.
Uint8List placeholderPicture(int n, {int w = 300, int h = 450}) {
  final (r, g, b) = _colours[n % _colours.length];
  final p = img.Image(width: w, height: h);
  img.fill(p, color: img.ColorRgb8(r, g, b));
  img.fillRect(
    p,
    x1: 0,
    y1: (h * 0.62).round(),
    x2: w - 1,
    y2: h - 1,
    color: img.ColorRgb8((r * 0.5).round(), (g * 0.5).round(), (b * 0.5).round()),
  );
  img.fillRect(
    p,
    x1: (w * 0.3).round(),
    y1: (h * 0.18).round(),
    x2: (w * 0.7).round(),
    y2: (h * 0.5).round(),
    color: img.ColorRgb8(240, 240, 235),
  );
  return img.encodeJpg(p, quality: 80);
}

/// The pictures for a title, made from placeholders the way the app makes them from TMDB's.
TitlePictures placeholderPictures(int n) => (
  poster: WatchPictures.poster(placeholderPicture(n, w: 200, h: 300)),
  scene: WatchPictures.scene(placeholderPicture(n + 3, w: 320, h: 180)),
);

/// Made-up titles, with TMDB's genre ids so they fall into moods. No real film's facts.
final sampleTitles = <TmdbTitle>[
  const TmdbTitle(kind: 'movie', id: 900001, title: 'The Night Garden', year: '2021', genres: [27, 53]),
  const TmdbTitle(kind: 'movie', id: 900002, title: 'Orbit Nine', year: '2019', genres: [878, 28]),
  const TmdbTitle(kind: 'tv', id: 900003, title: 'Laugh Lines', year: '2022', genres: [35]),
  const TmdbTitle(kind: 'movie', id: 900004, title: 'Harbour Lights', year: '2018', genres: [18]),
  const TmdbTitle(kind: 'tv', id: 900005, title: 'The Long Case', year: '2020', genres: [80, 9648]),
  const TmdbTitle(kind: 'movie', id: 900006, title: 'Fast Lane', year: '2023', genres: [28]),
  const TmdbTitle(kind: 'movie', id: 900007, title: 'Paper Moons', year: '2017', genres: [35, 18]),
  const TmdbTitle(kind: 'tv', id: 900008, title: 'Static', year: '2024', genres: [10765]),
];
