// "Use my own font": a .ttf or .otf file of the person's own, checked by what is in it, never by its name, before it can
// go into the theme's fonts/ folder on the TV.
//
// The launcher (ThemeFonts.java, launcher 2.9) reads a theme font when Home starts. It refuses a file over 32 MB and
// one whose start isn't a TrueType or OpenType table directory with every table inside the file (wellFormed); then
// Android's own font code reads it, and a place whose font doesn't load keeps the launcher's own. This app is stricter,
// so what reaches the TV draws:
//
// - 32 MB at most, the launcher's own limit (ThemeFonts.MAX_BYTES), so nothing it would take is refused here;
// - a single TrueType ('1.0' or 'true') or OpenType ('OTTO') font: not a web font (WOFF, WOFF2), not a collection
//   (.ttc), not anything else renamed;
// - the launcher's own check of the table directory, then the tables this app reads (head, maxp, cmap) whole and
//   making sense: a units-per-em in the font format's range, more than one glyph, a Unicode character map;
// - every letter and digit the launcher draws with a theme font: A to Z, a to z, 0 to 9 and the colon of the time,
//   each mapped to a real glyph. A font missing any of them is refused with the characters named.
//
// Plain Dart, no Flutter: it runs in tests and could run anywhere the theme is checked.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Why a file can't be used as a font, in words for the person who chose it.
class FontProblem implements Exception {
  const FontProblem(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A variable font's axis (fvar): its tag, range and default.
class FontAxis {
  const FontAxis(this.tag, this.min, this.standard, this.max);
  final String tag;
  final double min, standard, max;
}

/// What a checked font file is.
class FontFileInfo {
  const FontFileInfo({
    required this.bytes,
    required this.family,
    required this.openType,
    required this.glyphs,
    required this.axes,
    required this.digitShare,
    required this.md5,
  });

  final int bytes;

  /// The font's own family name (name table), or '' when it has none that can be read.
  final String family;

  /// CFF outlines ('OTTO'): sent as .otf. TrueType outlines are sent as .ttf.
  final bool openType;
  final int glyphs;
  final List<FontAxis> axes;

  /// How tall '0' is as a share of the text size, as the launcher's BigClock.digitShare measures it (the glyph's
  /// bounds), or null where this file can't tell (CFF outlines without a cap height): the launcher's own share then.
  final double? digitShare;
  final String md5;

  /// The weight axis, when the font is variable in weight.
  FontAxis? get weight => axes.where((a) => a.tag == 'wght').firstOrNull;

  /// The name it has in the theme's fonts/ folder: from its content, so the same file is always the same name and
  /// two different files never share one; only letters the launcher's ThemeFiles.FONT pattern allows.
  String get path => 'fonts/own-${md5.substring(0, 12)}.${openType ? 'otf' : 'ttf'}';
}

abstract final class FontFile {
  /// The largest font this app sends to the TV.
  static const maxBytes = 32 * 1024 * 1024;

  /// What the launcher draws with a theme's font, in every place: the time, dates, app names, lines above the dock.
  static const needed = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789:';

  /// The path a theme may carry an own font under (FontFileInfo.path).
  static final ownPath = RegExp(r'^fonts/own-[0-9a-f]{12}\.(ttf|otf)$');

  static const _trueType = 0x00010000, _otto = 0x4F54544F, _true = 0x74727565;

  /// The launcher's own check of a file's start (ThemeFonts.wellFormed): its kind, then a table directory whose every
  /// table lies inside the file.
  static bool wellFormed(Uint8List b) {
    if (b.length < 12) return false;
    final kind = _u32(b, 0);
    if (kind != _trueType && kind != _otto && kind != _true) return false;
    final tables = _u16(b, 4);
    if (tables == 0 || 12 + 16 * tables > b.length) return false;
    for (var i = 0; i < tables; i++) {
      final at = 12 + 16 * i;
      if (_u32(b, at + 8) + _u32(b, at + 12) > b.length) return false;
    }
    return true;
  }

  /// Checks [b] as a font for the TV and says what it is; throws [FontProblem] with the reason otherwise.
  static FontFileInfo inspect(Uint8List b) {
    if (b.length > maxBytes) {
      throw FontProblem(
        'This font is ${(b.length / (1024 * 1024)).toStringAsFixed(1)} MB. The TV takes fonts up to 32 MB.',
      );
    }
    if (b.length >= 4) {
      final kind = _u32(b, 0);
      if (kind == 0x774F4646 || kind == 0x774F4632) {
        throw const FontProblem('This is a web font (WOFF). Choose the .ttf or .otf version of it.');
      }
      if (kind == 0x74746366) {
        throw const FontProblem('This is a font collection (.ttc). Choose a single .ttf or .otf font.');
      }
    }
    const notAFont = FontProblem('This file isn\'t a font, or it\'s damaged. Choose a .ttf or .otf font file.');
    if (!wellFormed(b)) throw notAFont;
    final tables = <String, (int, int)>{};
    for (var i = 0; i < _u16(b, 4); i++) {
      final at = 12 + 16 * i;
      tables[String.fromCharCodes(b.sublist(at, at + 4))] = (_u32(b, at + 8), _u32(b, at + 12));
    }
    ByteData? table(String tag, {int min = 0}) {
      final t = tables[tag];
      if (t == null || t.$2 < min) return null;
      return ByteData.sublistView(b, t.$1, t.$1 + t.$2);
    }

    final openType = _u32(b, 0) == _otto;
    final head = table('head', min: 54), maxp = table('maxp', min: 6), cmap = table('cmap', min: 4);
    if (head == null ||
        maxp == null ||
        cmap == null ||
        (openType ? tables['CFF '] ?? tables['CFF2'] : tables['glyf']) == null) {
      throw notAFont;
    }
    final unitsPerEm = head.getUint16(18);
    final glyphs = maxp.getUint16(4);
    if (unitsPerEm < 16 || unitsPerEm > 16384 || glyphs < 2) throw notAFont;
    final glyphOf = _charMap(cmap);
    if (glyphOf == null) {
      throw const FontProblem('This font has no character map the TV can use, so it can\'t draw any letters.');
    }
    bool draws(int c) {
      final g = glyphOf(c) ?? 0;
      return g > 0 && g < glyphs;
    }

    final missing = [
      for (final c in needed.runes)
        if (!draws(c)) String.fromCharCode(c),
    ];
    if (missing.isNotEmpty) throw FontProblem(_missingText(missing));
    return FontFileInfo(
      bytes: b.length,
      family: _family(table('name', min: 6)),
      openType: openType,
      glyphs: glyphs,
      axes: _axes(table('fvar', min: 16)),
      digitShare: _digitShare(glyphOf(0x30)!, unitsPerEm, head, table('loca'), table('glyf'), table('OS/2', min: 90)),
      md5: md5.convert(b).toString(),
    );
  }

  /// "This font has no q, x or 7": a whole case, or all the digits, named as such when every one is missing.
  static String _missingText(List<String> missing) {
    final upper = missing.where((c) => RegExp('[A-Z]').hasMatch(c)).length == 26;
    final lower = missing.where((c) => RegExp('[a-z]').hasMatch(c)).length == 26;
    final digits = missing.where((c) => RegExp('[0-9]').hasMatch(c)).length == 10;
    final named = [
      if (upper) 'capital letters',
      if (lower) 'small letters',
      if (digits) 'digits',
      for (final c in missing)
        if (!(upper && RegExp('[A-Z]').hasMatch(c)) &&
            !(lower && RegExp('[a-z]').hasMatch(c)) &&
            !(digits && RegExp('[0-9]').hasMatch(c)))
          c == ':' ? 'the colon' : c,
    ];
    final shown = named.length > 8 ? [...named.take(8), 'more'] : named;
    final list = shown.length == 1 ? shown.first : '${shown.sublist(0, shown.length - 1).join(', ')} or ${shown.last}';
    return 'This font has no $list. The TV needs every letter, the digits and the colon, so it can\'t use it.';
  }

  /// The best Unicode subtable of cmap (format 12, else 4), as a lookup; null when there is none.
  static int? Function(int)? _charMap(ByteData cmap) {
    final n = cmap.getUint16(2);
    if (4 + 8 * n > cmap.lengthInBytes) return null;
    int? best, bestRank;
    for (var i = 0; i < n; i++) {
      final platform = cmap.getUint16(4 + 8 * i), encoding = cmap.getUint16(6 + 8 * i);
      final offset = cmap.getUint32(8 + 8 * i);
      if (offset + 4 > cmap.lengthInBytes) continue;
      final format = cmap.getUint16(offset);
      final unicode = platform == 0 || (platform == 3 && (encoding == 1 || encoding == 10));
      if (!unicode || (format != 4 && format != 12)) continue;
      final rank = format == 12 ? 2 : 1;
      if (bestRank == null || rank > bestRank) {
        best = offset;
        bestRank = rank;
      }
    }
    if (best == null) return null;
    final at = best;
    if (cmap.getUint16(at) == 12) {
      if (at + 16 > cmap.lengthInBytes) return null;
      final groups = cmap.getUint32(at + 12);
      if (at + 16 + 12 * groups > cmap.lengthInBytes) return null;
      return (c) {
        for (var g = 0; g < groups; g++) {
          final p = at + 16 + 12 * g;
          final start = cmap.getUint32(p), end = cmap.getUint32(p + 4);
          if (c >= start && c <= end) return cmap.getUint32(p + 8) + c - start;
        }
        return null;
      };
    }
    if (at + 14 > cmap.lengthInBytes) return null;
    final segs = cmap.getUint16(at + 6) ~/ 2;
    final ends = at + 14, starts = ends + 2 * segs + 2, deltas = starts + 2 * segs, ranges = deltas + 2 * segs;
    if (ranges + 2 * segs > cmap.lengthInBytes) return null;
    return (c) {
      if (c > 0xFFFF) return null;
      for (var s = 0; s < segs; s++) {
        if (c > cmap.getUint16(ends + 2 * s)) continue;
        final start = cmap.getUint16(starts + 2 * s);
        if (c < start) return null;
        final delta = cmap.getUint16(deltas + 2 * s), range = cmap.getUint16(ranges + 2 * s);
        if (range == 0) return (c + delta) & 0xFFFF;
        final p = ranges + 2 * s + range + 2 * (c - start);
        if (p + 2 > cmap.lengthInBytes) return null;
        final g = cmap.getUint16(p);
        return g == 0 ? 0 : (g + delta) & 0xFFFF;
      }
      return null;
    };
  }

  /// The family name: the typographic family (16), else the family (1), from a Windows or Mac English record.
  static String _family(ByteData? name) {
    if (name == null) return '';
    final count = name.getUint16(2), strings = name.getUint16(4);
    String? found(int id) {
      for (var i = 0; i < count; i++) {
        final r = 6 + 12 * i;
        if (r + 12 > name.lengthInBytes) return null;
        final platform = name.getUint16(r), nameId = name.getUint16(r + 6);
        final length = name.getUint16(r + 8), offset = name.getUint16(r + 10);
        if (nameId != id || strings + offset + length > name.lengthInBytes) continue;
        final raw = Uint8List.sublistView(name, strings + offset, strings + offset + length);
        if (platform == 3 || platform == 0) {
          return String.fromCharCodes([for (var k = 0; k + 1 < raw.length; k += 2) raw[k] << 8 | raw[k + 1]]);
        }
        if (platform == 1) return latin1.decode(raw, allowInvalid: true);
      }
      return null;
    }

    final s = (found(16) ?? found(1) ?? '').replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
    return s.length > 60 ? s.substring(0, 60) : s;
  }

  static List<FontAxis> _axes(ByteData? fvar) {
    if (fvar == null) return const [];
    final first = fvar.getUint16(4), count = fvar.getUint16(8), size = fvar.getUint16(10);
    if (size < 20) return const [];
    double fixed(int at) => fvar.getInt32(at) / 65536;
    return [
      for (var i = 0; i < count; i++)
        if (first + size * i + 20 <= fvar.lengthInBytes)
          FontAxis(
            String.fromCharCodes(Uint8List.sublistView(fvar, first + size * i, first + size * i + 4)),
            fixed(first + size * i + 4),
            fixed(first + size * i + 8),
            fixed(first + size * i + 12),
          ),
    ];
  }

  /// '0''s height over units-per-em: its glyph's bounds in glyf, else the cap height in OS/2 (digits stand about as
  /// tall as capitals), else unknown. Under 0.2 is no answer, as in BigClock.
  static double? _digitShare(int glyph, int unitsPerEm, ByteData head, ByteData? loca, ByteData? glyf, ByteData? os2) {
    double? share;
    if (loca != null && glyf != null) {
      final long = head.getInt16(50) == 1;
      final at = long ? 4 * glyph : 2 * glyph;
      if (at + (long ? 8 : 4) <= loca.lengthInBytes) {
        final start = long ? loca.getUint32(at) : 2 * loca.getUint16(at);
        if (start + 10 <= glyf.lengthInBytes) {
          share = (glyf.getInt16(start + 8) - glyf.getInt16(start + 4)) / unitsPerEm;
        }
      }
    } else if (os2 != null && os2.getUint16(0) >= 2) {
      share = os2.getInt16(88) / unitsPerEm;
    }
    return share != null && share >= 0.2 && share <= 1.5 ? share : null;
  }

  static int _u16(Uint8List b, int at) => b[at] << 8 | b[at + 1];
  static int _u32(Uint8List b, int at) => (b[at] << 24 | b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3]) & 0xFFFFFFFF;
}
