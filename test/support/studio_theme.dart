// A made-up theme shaped like TV Studio's: cut-outs in a lineup of two pages, mood cards with posters and backdrops of
// their own, a layered scene instead of a wallpaper, dock logos, glass, a font under its own name, and keys this app
// doesn't know. Every picture is drawn in code; no title is a real film's.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'posters.dart';

/// A figure on a clear background.
Uint8List cutOut(int n, {int w = 60, int h = 120}) {
  final p = img.Image(width: w, height: h, numChannels: 4);
  img.fillCircle(p, x: w ~/ 2, y: h ~/ 4, radius: w ~/ 4, color: img.ColorRgba8(200, 60 + 30 * n, 80, 255));
  img.fillRect(p, x1: w ~/ 5, y1: h ~/ 2, x2: w - w ~/ 5, y2: h - 1, color: img.ColorRgba8(90, 60 + 30 * n, 160, 255));
  return img.encodePng(p);
}

Uint8List _hills(int n) {
  final p = img.Image(width: 192, height: 60, numChannels: 4);
  img.fillRect(p, x1: 0, y1: 20 + 10 * n, x2: 191, y2: 59, color: img.ColorRgba8(20 * n, 40, 50, 255));
  return img.encodePng(p);
}

const studioKeys = ['movie-910001', 'tv-910002', 'movie-910003', 'tv-910004'];

Map<String, Object?> _link(int n) => {
  'package': n.isEven ? 'com.netflix.ninja' : 'com.example.stream',
  'uri': 'https://example.com/title/$n',
  'component': n.isEven ? 'com.netflix.ninja/.MainActivity' : 'com.example.stream/.Main',
  if (n.isEven) 'flags': '0x10808000',
  if (n.isEven) 'extras': {'source': '30'},
  'app': n.isEven ? 'Netflix' : 'Example Stream',
};

/// The theme's files, config.json among them. [titles] of its lineup (four at most) and [deck] mood titles.
Map<String, Uint8List> studioTheme({int titles = 4, int deck = 6}) {
  final lineup = [
    for (var i = 0; i < titles; i++)
      {
        'title': 'Figure $i',
        'key': studioKeys[i],
        'image': 'watchlist/${studioKeys[i]}.png',
        'glow': 'watchlist/${studioKeys[i]}-glow.png',
        'scene': 'watchlist/${studioKeys[i]}-bg.jpg',
        'color': '#D9333D',
        'page': i ~/ 3,
        'row': i.isEven ? 1 : 0,
        'x': const [0.177, 0.55, 0.823, 0.61][i],
        'bottom': i.isEven ? 0.97 : 0.88,
        'height': 0.5342 - i * 0.01,
        ..._link(i),
        'effect': 'spider_sense',
        'head': [0.492, 0.194, 0.146],
      },
  ];
  // The first two are in the lineup too.
  final deckKeys = [for (var i = 0; i < deck; i++) i < 2 ? studioKeys[i] : 'movie-92000$i'];
  final config = <String, Object?>{
    'dock_apps': [
      'com.netflix.ninja',
      'com.google.android.youtube.tv',
      'in.startv.hotstar',
      'com.example.stream',
      'com.spotify.tv.android',
      'com.sonyliv',
    ],
    'hidden_apps': ['com.example.hidden'],
    'columns': 6,
    'app_labels': ['com.example.stream=Example'],
    'weather_city': 'Springfield',
    'scroll_dim': 35,
    'background_color': '#000000',
    'wallpaper': false,
    'big_clock': true,
    'big_clock_size': 34,
    'big_clock_top': 20,
    'plain_focus': true,
    'icon_dock': true,
    'glass_intensity': 60,
    'glass_strip': 'scene/glass.jpg',
    'glass_rim': 'scene/glass-rim.png',
    'big_clock_glass': 'scene/clock-glass.jpg',
    'scene': {'sky': 'scene/sky.jpg', 'clouds': 'scene/clouds.png', 'far': 'scene/far.png', 'front': 'scene/front.png'},
    'dock_logos': {'com.netflix.ninja': 'logos/netflix.png'},
    'watchlist': true,
    'watchlist_heading': 'Watchlist',
    'watchlist_effects': true,
    'watchlist_remove': true,
    'watchlist_items': lineup,
    'mood_deck': true,
    'mood_deck_heading': 'What now?',
    'mood_posters': true,
    'mood_surprise_reel': false,
    'mood_deck_titles': [
      for (final (i, k) in deckKeys.indexed)
        {
          'key': k,
          'title': i < 2 ? 'Figure $i' : 'Deck $i',
          'year': '2020',
          'poster': 'moods/$k-poster.jpg',
          'backdrop': 'moods/$k-backdrop.jpg',
          ..._link(i),
        },
    ],
    'mood_deck_moods': [
      {'name': 'Comedy', 'color': '#F2B84B', 'titles': deckKeys.take(3).toList()},
      {'name': 'Rainy day', 'color': '#5B7DB1', 'titles': deckKeys.skip(1).toList()},
      {'name': 'Anything at all', 'color': '#B8C0CC', 'titles': deckKeys},
    ],
    'fonts': {
      'clock': {
        'file': 'fonts/robotoflex.ttf',
        'axes': {'wdth': 100, 'wght': 200},
      },
    },
    'idle_key_app': 'com.android.tv.settings',
  };
  return {
    'config.json': Uint8List.fromList(utf8.encode(jsonEncode(config))),
    for (var i = 0; i < titles; i++) ...{
      'watchlist/${studioKeys[i]}.png': cutOut(i),
      'watchlist/${studioKeys[i]}-glow.png': cutOut(i + 4),
      'watchlist/${studioKeys[i]}-bg.jpg': placeholderPicture(i, w: 64, h: 36),
    },
    for (final (i, k) in deckKeys.indexed) ...{
      'moods/$k-poster.jpg': placeholderPicture(i + 2, w: 60, h: 90),
      'moods/$k-backdrop.jpg': placeholderPicture(i + 5, w: 64, h: 36),
    },
    'scene/sky.jpg': placeholderPicture(1, w: 192, h: 108),
    'scene/clouds.png': _hills(1),
    'scene/far.png': _hills(2),
    'scene/front.png': _hills(3),
    'scene/glass.jpg': placeholderPicture(3, w: 96, h: 18),
    'scene/glass-rim.png': cutOut(1),
    'scene/clock-glass.jpg': placeholderPicture(4, w: 96, h: 54),
    'logos/netflix.png': cutOut(2),
    'logos/unused.png': cutOut(3),
    'fonts/robotoflex.ttf': File('assets/fonts/RobotoFlexVariable.ttf').readAsBytesSync(),
  };
}
