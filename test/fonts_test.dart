// The Fonts page: every fonts place as the launcher reads it (ThemeFonts.java, launcher 2.9), "Use my own font" and its
// checks (a file is judged by what's in it: a fake or broken font is refused in words), what the editor writes and
// sends (an own font only into the theme's fonts/ folder, and only while a place uses it), and the theme check.
//
// The own font here is one of the free fonts this app already carries (Inter, Outfit): no other font is ever added to
// the repository. Broken files are made from them, or built byte by byte.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/font_file.dart';
import 'package:tvsetup/core/installer.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/editor/clock_room.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/font_look.dart';
import 'package:tvsetup/setup/setup_controller.dart';

import 'support/fonts.dart';

final inter = File('assets/fonts/Inter.ttf').readAsBytesSync();
final outfit = File('assets/fonts/Outfit.ttf').readAsBytesSync();
final digits = File('assets/fonts/ClockDigits.ttf').readAsBytesSync();

/// A TrueType file of [tables], each padded to four bytes, with a table directory as the format has it.
Uint8List sfnt(Map<String, List<int>> tables, {int kind = 0x00010000}) {
  final tags = tables.keys.toList()..sort();
  final out = BytesBuilder();
  void u16(int v) => out.add([v >> 8 & 255, v & 255]);
  void u32(int v) => out.add([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);
  u32(kind);
  u16(tags.length);
  u16(0);
  u16(0);
  u16(0);
  var offset = 12 + 16 * tags.length;
  for (final t in tags) {
    out.add(ascii.encode(t));
    u32(0);
    u32(offset);
    u32(tables[t]!.length);
    offset += (tables[t]!.length + 3) & ~3;
  }
  for (final t in tags) {
    out.add(tables[t]!);
    out.add(List.filled(((tables[t]!.length + 3) & ~3) - tables[t]!.length, 0));
  }
  return out.toBytes();
}

List<int> _be(List<(int, int)> values) => [
  for (final (v, size) in values)
    for (var i = size - 1; i >= 0; i--) v >> (8 * i) & 255,
];

/// A small font whose character map has exactly [chars], each to its own glyph.
Uint8List tinyFont(String chars) {
  final codes = chars.runes.toList()..sort();
  final segs = codes.length + 1;
  final cmap4 = _be([
    (4, 2),
    (16 + 8 * segs, 2),
    (0, 2),
    (2 * segs, 2),
    (0, 2),
    (0, 2),
    (0, 2),
    for (final c in codes) (c, 2),
    (0xFFFF, 2),
    (0, 2),
    for (final c in codes) (c, 2),
    (0xFFFF, 2),
    for (var i = 0; i < codes.length; i++) ((i + 1 - codes[i]) & 0xFFFF, 2),
    (1, 2),
    for (var i = 0; i < segs; i++) (0, 2),
  ]);
  return sfnt({
    'cmap': [
      ..._be([(0, 2), (1, 2), (3, 2), (1, 2), (12, 4)]),
      ...cmap4,
    ],
    'head': [
      ...List.filled(18, 0),
      ..._be([(1000, 2)]),
      ...List.filled(34, 0),
    ],
    'maxp': _be([(0x5000, 4), (200, 2)]),
    'glyf': List.filled(16, 0),
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  group('a font of my own is checked by what is in it', () {
    test('a real font passes, and is named by its content, as the launcher allows', () {
      final i = FontFile.inspect(inter);
      expect(i.family, 'Inter');
      expect(i.openType, isFalse);
      expect(i.weight!.min, 100);
      expect(i.weight!.max, 900);
      expect(i.digitShare, closeTo(TvFont.inter.digitShare, 0.001), reason: 'as BigClock measures it');
      expect(i.path, 'fonts/own-${md5.convert(inter).toString().substring(0, 12)}.ttf');
      expect(FontFile.ownPath.hasMatch(i.path), isTrue);
      // The launcher's own name rule for a font file (ThemeFiles.FONT) and its folder.
      expect(RegExp(r'^fonts/[A-Za-z0-9_.-]+\.(ttf|otf)$').hasMatch(i.path), isTrue);
      expect(FontFile.inspect(tinyFont(FontFile.needed)).digitShare, isNull, reason: 'no outline to measure');
    });

    void refused(Uint8List bytes, String why) {
      expect(
        () => FontFile.inspect(bytes),
        throwsA(isA<FontProblem>().having((p) => p.message, 'message', contains(why))),
      );
    }

    test('a fake font, such as a text file or a picture named .ttf, is refused', () {
      refused(Uint8List.fromList(utf8.encode('This is not a font, whatever its name says.')), 'isn\'t a font');
      refused(Uint8List.fromList(utf8.encode('<html><head><title>Download')), 'isn\'t a font');
      refused(File('assets/themes/ruska/wallpaper.jpg').readAsBytesSync(), 'isn\'t a font');
      refused(Uint8List(0), 'isn\'t a font');
    });

    test('a broken font is refused: cut short, a table past its end, its tables missing', () {
      refused(Uint8List.sublistView(inter, 0, inter.length ~/ 2), 'damaged');
      final pastEnd = Uint8List.fromList(inter);
      pastEnd.buffer.asByteData().setUint32(12 + 8, inter.length); // the first table starts at the end
      refused(pastEnd, 'damaged');
      refused(sfnt({'head': List.filled(54, 0)}), 'damaged');
      refused(sfnt({}), 'damaged');
    });

    test('web fonts and collections are refused by name of what they are', () {
      refused(Uint8List.fromList([...ascii.encode('wOFF'), ...inter.skip(4)]), 'web font');
      refused(Uint8List.fromList([...ascii.encode('wOF2'), ...inter.skip(4)]), 'web font');
      refused(Uint8List.fromList([...ascii.encode('ttcf'), ...inter.skip(4)]), 'collection');
    });

    test('up to the launcher\'s own 32 MB is taken; over it is refused, whatever is in it', () {
      expect(FontFile.maxBytes, 32 * 1024 * 1024, reason: 'ThemeFonts.MAX_BYTES in launcher 2.9');
      // A real font padded to 6 MB and to exactly 32 MB: over the old 5 MB limit, within the launcher's.
      for (final size in [6 * 1024 * 1024, FontFile.maxBytes]) {
        final large = Uint8List(size)..setAll(0, inter);
        expect(FontFile.inspect(large).bytes, size);
        expect(FontFile.wellFormed(large), isTrue, reason: 'the launcher takes it too');
      }
      final big = Uint8List(FontFile.maxBytes + 1)..setAll(0, inter);
      refused(big, 'This font is 32.0 MB. The TV takes fonts up to 32 MB.');
    });

    test('a font without every letter and digit the launcher draws is refused, naming what it lacks', () {
      refused(digits, 'no capital letters or small letters');
      refused(tinyFont(FontFile.needed.replaceAll('q', '')), 'This font has no q.');
      refused(tinyFont(FontFile.needed.replaceAll(':', '').replaceAll('7', '')), 'no 7 or the colon');
      expect(FontFile.inspect(tinyFont(FontFile.needed)).glyphs, 200);
    });

    test('the launcher\'s own start check agrees with ThemeFonts.wellFormed', () {
      expect(FontFile.wellFormed(inter), isTrue);
      expect(FontFile.wellFormed(Uint8List(8)), isFalse);
      expect(FontFile.wellFormed(sfnt({'head': List.filled(54, 0)}, kind: 0x74746366)), isFalse);
      expect(FontFile.wellFormed(sfnt({'head': List.filled(54, 0)}, kind: 0x4F54544F)), isTrue);
    });
  });

  group('the fonts keys', () {
    test('each place, each free font, written as the launcher reads it and nothing where it is its own', () {
      for (final big in [false, true]) {
        for (final place in FontPlace.values) {
          for (final f in TvFont.freeFor(place).map(PlaceFont.new)) {
            final encoded = FontKeys.encode(f, place, big: big);
            if (f == FontKeys.fallback(place, big: big)) {
              expect(encoded, isNull, reason: '$f in $place');
              continue;
            }
            expect(FontKeys.pickOf({place.key: encoded}, place)?.font, f.font, reason: '$f in $place');
          }
        }
      }
      expect(TvFont.freeFor(FontPlace.labels), isNot(contains(TvFont.clockDigits)), reason: 'digits only');
      expect(FontKeys.encode(PlaceFont.outfit, FontPlace.line, big: true), {
        'file': 'fonts/outfit.ttf',
        'axes': {'wght': 400},
      });
      expect(FontKeys.fallback(FontPlace.line, big: true).font, TvFont.inter, reason: 'BigClock\'s line');
    });

    test('an own font is its file with its axes; any other file is the theme\'s, kept as it is', () {
      final path = FontFile.inspect(inter).path;
      final own = PlaceFont(TvFont.own, file: path, axes: const {'wght': 650});
      final enc = FontKeys.encode(own, FontPlace.taglines, big: false);
      expect(enc, {
        'file': path,
        'axes': {'wght': 650},
      });
      expect(FontKeys.pickOf({'taglines': enc}, FontPlace.taglines), own);
      expect(
        FontKeys.pickOf({
          'labels': {'file': 'fonts/Theirs.otf'},
        }, FontPlace.labels)!.font,
        TvFont.theme,
      );
      expect(FontKeys.pickOf({'labels': 'inter'}, FontPlace.labels), isNull);
      expect(
        FontKeys.pickOf({
          'labels': {'bundled': 'comic'},
        }, FontPlace.labels),
        isNull,
      );
      final config = {
        'fonts': {
          'clock': {'file': 'fonts/clock_digits.ttf'},
          'labels': {'file': path},
          'line': {'file': 'fonts/Theirs.otf'},
        },
      };
      expect(FontKeys.appFilesFor(config), {'fonts/clock_digits.ttf'});
      expect(FontKeys.ownFilesFor(config), {path});
    });

    test('FontLook shows each place\'s font, else the launcher\'s own there', () {
      final l = FontLook.fromConfig(const {
        'big_clock': true,
        'fonts': {
          'labels': {'bundled': 'roboto_flex'},
        },
      });
      expect(l.shown(FontPlace.labels).font, TvFont.robotoFlex);
      expect(l.shown(FontPlace.clock).font, TvFont.clockDigits);
      expect(l.shown(FontPlace.line).font, TvFont.inter);
      expect(l.shown(FontPlace.taglines).font, TvFont.outfit);
      expect(l[FontPlace.taglines], isNull);
    });
  });

  group('the editor', () {
    late SetupEnvironment env;
    setUpAll(() async {
      env = SetupEnvironment(
        supportFolder: Directory.systemTemp.createTempSync('tvsetup-fonts'),
        secrets: MemorySecretStore(),
        launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
        launcherApk: Uint8List(1),
        themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
      );
    });
    EditorController editor() => EditorController(SetupController(env)..openDemo());
    Map<String, dynamic> sent(EditorController e) =>
        jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;
    final path = FontFile.inspect(inter).path;

    test('my own font: into fonts/ only, the exact file, only what changed is sent, and the check passes', () async {
      final e = editor();
      final before = e.draft();
      await e.addOwnFont(inter, FontPlace.labels);
      expect(e.fontProblem, isNull);
      expect(e.ownFonts, [path]);
      expect(sent(e)['fonts'], {
        'labels': {
          'file': path,
          'axes': {'wght': 400},
        },
      });
      final d = e.draft();
      expect(md5.convert(d.files[path]!), md5.convert(inter), reason: 'the file as chosen, byte for byte');
      expect(d.files.keys.where((k) => k.startsWith('fonts/')), [path], reason: 'nowhere else');
      expect(d.check(), isEmpty);
      expect(Installer.themePlan(d, before.sums).send, unorderedEquals(['config.json', path]));
      expect(e.unsent, isTrue);
      // The same font for a second place is still one file.
      e.setPlaceFont(FontPlace.taglines, OwnFonts.pick(path));
      expect(e.draft().files.keys.where((k) => k.startsWith('fonts/')), [path]);
      expect(e.fontLook.shown(FontPlace.taglines).title, 'Inter', reason: 'the font\'s own name on the page');
      // The log has sizes, never the font's name.
      expect(e.setup.log.lines.where((l) => l.contains('own font added')).single, isNot(contains('Inter')));
    });

    test('a fake or broken font is refused in words, and nothing changes', () async {
      final e = editor();
      final before = jsonEncode(sent(e));
      await e.addOwnFont(Uint8List.fromList(utf8.encode('not a font')), FontPlace.clock);
      expect(e.fontProblem, contains('isn\'t a font'));
      expect(e.fontPlace, FontPlace.clock);
      expect(e.ownFonts, isEmpty);
      await e.addOwnFont(digits, FontPlace.taglines);
      expect(e.fontProblem, contains('no capital letters'));
      expect(e.fontPlace, FontPlace.taglines);
      expect(jsonEncode(sent(e)), before);
      expect(e.unsent, isFalse);
    });

    test('a variable own font has a weight, always written, regular to start with', () async {
      final e = editor();
      await e.addOwnFont(inter, FontPlace.taglines);
      expect(sent(e)['fonts']['taglines'], {
        'file': path,
        'axes': {'wght': 400},
      });
      e.setOwnWeight(FontPlace.taglines, 700);
      expect(sent(e)['fonts']['taglines'], {
        'file': path,
        'axes': {'wght': 700},
      });
      e.setOwnWeight(FontPlace.taglines, 2000);
      expect(sent(e)['fonts']['taglines']['axes'], {'wght': 900}, reason: 'within the font\'s range');
      e.setOwnWeight(FontPlace.taglines, 0);
      expect(sent(e)['fonts']['taglines']['axes'], {'wght': 100});
    });

    test('an own font no place uses isn\'t sent; Remove and Reset take it out', () async {
      final e = editor();
      await e.addOwnFont(inter, FontPlace.clock);
      e.setPlaceFont(FontPlace.clock, PlaceFont.outfit);
      expect(e.ownFonts, [path], reason: 'still offered');
      expect(e.draft().files.keys.where((k) => k.startsWith('fonts/')), isEmpty);
      expect(sent(e).containsKey('fonts'), isFalse);
      e.setPlaceFont(FontPlace.line, OwnFonts.pick(path));
      e.removeOwnFont(path);
      expect(e.ownFonts, isEmpty);
      expect(sent(e).containsKey('fonts'), isFalse);
      await e.addOwnFont(inter, FontPlace.labels);
      e.reset();
      expect(e.ownFonts, isEmpty);
      expect(e.hasOverrides, isFalse);
    });

    test('the free fonts each place may have; the clock digits only on the clock', () {
      final e = editor()
        ..setPlaceFont(FontPlace.labels, const PlaceFont(TvFont.clockDigits))
        ..setPlaceFont(FontPlace.line, const PlaceFont(TvFont.robotoFlex))
        ..setPlaceFont(FontPlace.taglines, const PlaceFont(TvFont.inter))
        ..setPlaceFont(FontPlace.clock, const PlaceFont(TvFont.clockDigits));
      expect(sent(e)['fonts'], {
        'line': {'bundled': 'roboto_flex'},
        'taglines': {'bundled': 'inter'},
        'clock': {'file': 'fonts/clock_digits.ttf'},
      });
      e.setPlaceFont(FontPlace.labels, PlaceFont(TvFont.own, file: 'fonts/own-000000000000.ttf'));
      expect(sent(e)['fonts'].containsKey('labels'), isFalse, reason: 'not a font this theme has');
    });

    test('a date line font chosen stays through Small and Big; one not chosen leaves each clock its own', () {
      final e = editor()..setBigClock(true);
      expect(sent(e)['fonts'].containsKey('line'), isFalse, reason: 'Inter is the big clock\'s own line');
      e.setPlaceFont(FontPlace.line, const PlaceFont(TvFont.robotoFlex));
      e.setBigClock(false);
      expect(e.fontLook.shown(FontPlace.line).font, TvFont.robotoFlex);
      e.setPlaceFont(FontPlace.line, PlaceFont.outfit);
      e.setBigClock(true);
      expect(e.fontLook.shown(FontPlace.line).font, TvFont.inter);
    });

    test('the big clock\'s room is measured in the line\'s font', () {
      final plain = ClockRoom.of(const {'big_clock': true}).lineWidth;
      final flex = ClockRoom.of(const {
        'big_clock': true,
        'fonts': {
          'line': {'bundled': 'roboto_flex'},
        },
      }).lineWidth;
      expect(flex, isNot(plain));
    });
  });

  group('an own font already on the TV, after the app restarts', () {
    late SetupEnvironment env;
    setUpAll(() async {
      env = SetupEnvironment(
        supportFolder: Directory.systemTemp.createTempSync('tvsetup-fonts-kept'),
        secrets: MemorySecretStore(),
        launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
        launcherApk: Uint8List(1),
        themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
      );
    });
    // A new editor is the app after a restart: the font chosen before isn't in memory, and the draft doesn't name it.
    EditorController editor() => EditorController(SetupController(env)..openDemo());
    final path = FontFile.inspect(outfit).path;
    final clockOnTv = {
      'file': path,
      'axes': {'wght': 600},
    };
    Map<String, Object?> tvConfig(ThemePack d) => {
      ...d.config,
      'fonts': {'clock': clockOnTv},
    };
    Map<String, String> remote(ThemePack d, {String? fontSum}) => {
      ...d.sums,
      'config.json': '0' * 32,
      path: fontSum ?? md5.convert(outfit).toString(),
    };
    Map<String, dynamic> configOf(ThemePack t) =>
        jsonDecode(utf8.decode(t.files['config.json']!)) as Map<String, dynamic>;

    test('Put on TV keeps it: the place as the TV has it, the file neither sent nor deleted', () {
      final e = editor();
      final d = e.draft();
      expect(configOf(d)['fonts'], isNull, reason: 'the draft after a restart has no own font');
      expect(e.fontPlacesToKeep, {'clock', 'line', 'labels', 'taglines'});
      final r = Installer.keepOwnFonts(d, tvConfig(d), remote(d), e.fontPlacesToKeep);
      expect(r.kept, {'clock': clockOnTv});
      expect(configOf(r.theme)['fonts'], {'clock': clockOnTv});
      expect(r.theme.onTv, {path});
      expect(r.theme.files.containsKey(path), isFalse, reason: 'never sent: the TV has it');
      expect(r.theme.check(), isEmpty);
      final plan = Installer.themePlan(r.theme, remote(d));
      expect(plan.delete, isNot(contains(path)));
      expect(plan.send, isNot(contains(path)));
      // Everything else in the config is the draft's.
      expect({...configOf(r.theme)}..remove('fonts'), {...configOf(d)}..remove('fonts'));
    });

    test('it says so in one line', () {
      expect(
        EditorController.keptFontsLine(['clock']),
        'On your TV now. Your own font already on the TV stays for the clock.',
      );
      expect(
        EditorController.keptFontsLine(['taglines', 'clock', 'labels']),
        'On your TV now. Your own font already on the TV stays for the clock, app names and the line above the dock.',
      );
      expect(EditorController.keptFontsLine(const []), isNull);
      expect(EditorController.keptFontsLine(['clock']), isNot(contains('\n')));
    });

    test('a place chosen again here is not kept: the person\'s new choice goes', () {
      final e = editor()..setPlaceFont(FontPlace.clock, const PlaceFont(TvFont.inter));
      expect(e.fontPlacesToKeep, {'line', 'labels', 'taglines'});
      final d = e.draft();
      final r = Installer.keepOwnFonts(d, tvConfig(d), remote(d), e.fontPlacesToKeep);
      expect(r.kept, isEmpty);
      expect(configOf(r.theme)['fonts'], {
        'clock': {'bundled': 'inter'},
      });
      expect(Installer.themePlan(r.theme, remote(d)).delete, contains(path), reason: 'no longer used, so removed');
      // Reset forgets the choice: the font on the TV is kept again.
      e.reset();
      expect(e.fontPlacesToKeep, hasLength(4));
    });

    test('kept only when the TV really has that file, whole, for that place', () {
      final d = editor().draft();
      final all = {'clock', 'line', 'labels', 'taglines'};
      // Damaged on the TV: its MD5 isn't the one its name carries.
      expect(Installer.keepOwnFonts(d, tvConfig(d), remote(d, fontSum: 'f' * 32), all).kept, isEmpty);
      // Not on the TV at all.
      expect(Installer.keepOwnFonts(d, tvConfig(d), {...remote(d)}..remove(path), all).kept, isEmpty);
      // The folder can't be read, or the TV's config can't.
      expect(Installer.keepOwnFonts(d, tvConfig(d), null, all).kept, isEmpty);
      expect(Installer.keepOwnFonts(d, null, remote(d), all).kept, isEmpty);
      // A free font on the TV isn't an own font: the draft's goes.
      final free = {
        ...d.config,
        'fonts': {
          'clock': {'bundled': 'inter'},
        },
      };
      expect(Installer.keepOwnFonts(d, free, remote(d), all).kept, isEmpty);
      // Only the places asked for.
      expect(Installer.keepOwnFonts(d, tvConfig(d), remote(d), {'labels'}).kept, isEmpty);
    });
  });

  group('the theme check', () {
    ThemePack pack(Map<String, List<int>> files) => ThemePack(
      const ThemeManifest(id: 't', name: 'T', description: '', format: 1, minLauncher: '2.9', licences: {}),
      {
        'config.json': Uint8List.fromList(utf8.encode(jsonEncode({'fonts': {}}))),
        for (final e in files.entries) e.key: Uint8List.fromList(e.value),
      },
    );
    final path = FontFile.inspect(outfit).path;

    test('an own font passes only as a real font under its own content\'s name', () {
      expect(pack({path: outfit}).check(), isEmpty);
      expect(pack({path: inter}).check(), contains(contains('isn\'t the font its name says')));
      expect(pack({path: utf8.encode('fake')}).check(), contains(contains('isn\'t a font')));
      expect(pack({'fonts/mine.ttf': outfit}).check(), contains(contains('not a file a theme may carry')));
      expect(pack({'fonts/own-0123.ttf': outfit}).check(), contains(contains('not a file a theme may carry')));
      expect(pack({'fonts/own-${'a' * 12}.woff2': outfit}).check(), contains(contains('not a file a theme may carry')));
    });
  });
}
