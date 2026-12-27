// An app's own icon, read from its APK on the TV. The launcher's icon dock draws each app's icon (DockIcon.java), but
// its provider only hands out the wide picture of an ordinary tile, so the mini TV reads the icon the launcher uses:
// the TV activity's icon, else the app's, at the highest density it ships.
//
// Only reading: a few pieces of the APK (its file list, AndroidManifest.xml, resources.arsc and the icon's own files),
// never the whole app, and nothing is written on the TV or run there. What this can't read (an icon from the system's
// own resources, a drawable of a kind not listed here) gives null, and the mini TV falls back to the other picture.
//
// Plain Dart: this finds and describes the icon ([IconArt]); editor/icon_draw.dart draws it.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'app_art.dart';
import 'tv_shell.dart';

// ---- What an icon is made of ----

sealed class IconArt {
  const IconArt();
}

/// A PNG, WebP or JPEG.
class PictureArt extends IconArt {
  const PictureArt(this.bytes);
  final Uint8List bytes;
}

class ColourArt extends IconArt {
  const ColourArt(this.argb);
  final int argb;
}

class GradientArt extends IconArt {
  const GradientArt(this.gradient, {this.angle = 0});
  final IconGradient gradient;

  /// A shape's gradient runs across its box at this angle; its own points aren't used.
  final double angle;
}

/// The background and foreground of an adaptive icon: 108 units each, of which the middle 72 are meant to show.
class AdaptiveArt extends IconArt {
  const AdaptiveArt(this.layers);
  final List<IconArt> layers;
}

/// Pictures over each other, each inset by shares of the box.
class LayersArt extends IconArt {
  const LayersArt(this.items);
  final List<({IconArt art, double left, double top, double right, double bottom})> items;
}

class VectorArt extends IconArt {
  const VectorArt({required this.width, required this.height, required this.alpha, required this.root, this.tint});

  /// The viewport the paths are drawn in.
  final double width, height, alpha;
  final VectorGroup root;
  final int? tint;
}

sealed class VectorNode {
  const VectorNode();
}

class VectorGroup extends VectorNode {
  const VectorGroup(
    this.children, {
    this.rotation = 0,
    this.pivotX = 0,
    this.pivotY = 0,
    this.scaleX = 1,
    this.scaleY = 1,
    this.translateX = 0,
    this.translateY = 0,
  });
  final List<VectorNode> children;
  final double rotation, pivotX, pivotY, scaleX, scaleY, translateX, translateY;
}

/// Everything after it in its group shows only inside it.
class VectorClip extends VectorNode {
  const VectorClip(this.data);
  final String data;
}

class VectorPath extends VectorNode {
  const VectorPath(
    this.data, {
    this.fill,
    this.stroke,
    this.fillAlpha = 1,
    this.strokeAlpha = 1,
    this.strokeWidth = 0,
    this.cap = 0,
    this.join = 0,
    this.miter = 4,
    this.evenOdd = false,
  });
  final String data;
  final IconFill? fill, stroke;
  final double fillAlpha, strokeAlpha, strokeWidth, miter;
  final int cap, join;
  final bool evenOdd;
}

sealed class IconFill {
  const IconFill();
}

class PlainFill extends IconFill {
  const PlainFill(this.argb);
  final int argb;
}

class IconGradient extends IconFill {
  const IconGradient({
    required this.kind,
    required this.stops,
    this.x1 = 0,
    this.y1 = 0,
    this.x2 = 0,
    this.y2 = 0,
    this.radius = 0,
    this.tile = 0,
  });

  /// 0 linear from (x1, y1) to (x2, y2), 1 radial and 2 sweep round (x1, y1).
  final int kind;
  final List<(double offset, int argb)> stops;
  final double x1, y1, x2, y2, radius;

  /// 0 clamp, 1 repeat, 2 mirror.
  final int tile;
}

/// Something this reader doesn't know: the whole icon is left out rather than drawn wrong.
class _Unknown implements Exception {
  const _Unknown(this.what);
  final String what;
  @override
  String toString() => what;
}

// ---- Android's compiled formats ----

/// A value as Android stores it (Res_value).
class ResValue {
  const ResValue(this.type, this.data, [this.text]);
  final int type, data;
  final String? text;

  bool get isRef => type == 1 || type == 7;
  bool get isText => type == 3;
  bool get isColour => type >= 0x1c && type <= 0x1f;

  /// A float, a whole number, a dimension's number (its unit left out) or a fraction.
  double? get number => switch (type) {
    4 => (ByteData(4)..setUint32(0, data)).getFloat32(0),
    5 || 6 => _complex,
    0x10 || 0x11 => data.toSigned(32).toDouble(),
    _ => null,
  };

  double get _complex =>
      (data & 0xFFFFFF00).toSigned(32) * const [1 / 256, 1 / 32768, 1 / 8388608, 1 / 2147483648][(data >> 4) & 3];
}

/// A pool of strings (ResStringPool), each read when it's asked for.
class _Strings {
  _Strings(this.b, this.at)
    : count = b.getUint32(at + 8, Endian.little),
      _utf8 = b.getUint32(at + 16, Endian.little) & 0x100 != 0,
      _start = at + b.getUint32(at + 20, Endian.little),
      _index = at + b.getUint16(at + 2, Endian.little);
  final ByteData b;
  final int at, count, _start, _index;
  final bool _utf8;

  String? operator [](int i) {
    if (i < 0 || i >= count) return null;
    var p = _start + b.getUint32(_index + 4 * i, Endian.little);
    if (_utf8) {
      int length() {
        final n = b.getUint8(p++);
        return n & 0x80 == 0 ? n : (n & 0x7F) << 8 | b.getUint8(p++);
      }

      length(); // in UTF-16 units
      final n = length();
      return utf8.decode(Uint8List.sublistView(b, p, p + n), allowMalformed: true);
    }
    var n = b.getUint16(p, Endian.little);
    p += 2;
    if (n & 0x8000 != 0) {
      n = (n & 0x7FFF) << 16 | b.getUint16(p, Endian.little);
      p += 2;
    }
    return String.fromCharCodes([for (var i = 0; i < n; i++) b.getUint16(p + 2 * i, Endian.little)]);
  }
}

ResValue _value(ByteData b, int at, _Strings pool) {
  final type = b.getUint8(at + 3), data = b.getUint32(at + 4, Endian.little);
  return ResValue(type, data, type == 3 ? pool[data] : null);
}

/// resources.arsc: what a resource ID stands for in each configuration. Only the chunks' places are read up front.
class ResTable {
  ResTable(Uint8List bytes) : _b = ByteData.sublistView(bytes) {
    if (_b.getUint16(0, Endian.little) != 2) throw const FormatException('not a resource table');
    var at = _b.getUint16(2, Endian.little);
    while (at + 8 <= _b.lengthInBytes) {
      final type = _b.getUint16(at, Endian.little), size = _b.getUint32(at + 4, Endian.little);
      if (size < 8) break;
      if (type == 1) _pool ??= _Strings(_b, at);
      if (type == 0x200) _package(at, size);
      at += size;
    }
  }

  final ByteData _b;
  _Strings? _pool;

  /// Package and type (the ID's top half) to its chunks.
  final Map<int, List<int>> _types = {};

  void _package(int start, int size) {
    final id = _b.getUint32(start + 8, Endian.little);
    var at = start + _b.getUint16(start + 2, Endian.little);
    while (at + 8 <= start + size) {
      final type = _b.getUint16(at, Endian.little), n = _b.getUint32(at + 4, Endian.little);
      if (n < 8) break;
      if (type == 0x201) (_types[id << 8 | _b.getUint8(at + 8)] ??= []).add(at);
      at += n;
    }
  }

  /// Every value of [id] a TV with Android [sdk] could use.
  List<({ResValue value, ResConfig config})> lookup(int id, int sdk) {
    final out = <({ResValue value, ResConfig config})>[];
    final entry = id & 0xFFFF;
    for (final at in _types[id >> 16] ?? const <int>[]) {
      final config = ResConfig(_b, at + 20);
      if (!config.suits(sdk)) continue;
      final flags = _b.getUint8(at + 9), count = _b.getUint32(at + 12, Endian.little);
      final index = at + _b.getUint16(at + 2, Endian.little);
      int? offset;
      if (flags & 1 != 0) {
        // Sparse: (entry, offset / 4) pairs, only for the entries there are.
        for (var i = 0; i < count && offset == null; i++) {
          if (_b.getUint16(index + 4 * i, Endian.little) == entry) {
            offset = _b.getUint16(index + 4 * i + 2, Endian.little) * 4;
          }
        }
      } else if (entry < count) {
        if (flags & 2 != 0) {
          final o = _b.getUint16(index + 2 * entry, Endian.little);
          if (o != 0xFFFF) offset = o * 4;
        } else {
          final o = _b.getUint32(index + 4 * entry, Endian.little);
          if (o != 0xFFFFFFFF) offset = o;
        }
      }
      if (offset == null) continue;
      final e = at + _b.getUint32(at + 16, Endian.little) + offset;
      final f = _b.getUint16(e + 2, Endian.little);
      if (f & 8 != 0) {
        final type = f >> 8, data = _b.getUint32(e + 4, Endian.little);
        out.add((value: ResValue(type, data, type == 3 ? _pool![data] : null), config: config));
      } else if (f & 1 == 0) {
        out.add((value: _value(_b, e + _b.getUint16(e, Endian.little), _pool!), config: config));
      }
    }
    return out;
  }
}

/// The parts of a configuration (ResTable_config) that choose between an icon's files on a TV.
class ResConfig {
  ResConfig(ByteData b, int at)
    : locale = b.getUint32(at + 8, Endian.little),
      orientation = b.getUint8(at + 12),
      density = b.getUint16(at + 14, Endian.little),
      sdk = b.getUint32(at, Endian.little) >= 28 ? b.getUint16(at + 24, Endian.little) : 0,
      layout = b.getUint32(at, Endian.little) >= 32 ? b.getUint8(at + 28) : 0,
      uiMode = b.getUint32(at, Endian.little) >= 32 ? b.getUint8(at + 29) : 0,
      smallest = b.getUint32(at, Endian.little) >= 32 ? b.getUint16(at + 30, Endian.little) : 0;
  final int locale, orientation, density, sdk, layout, uiMode, smallest;

  static const _any = 0xFFFE, _none = 0xFFFF;
  bool get _tv => uiMode & 0x0F == 4;

  /// Not for another language, a portrait, night or right-to-left screen, a watch or a car, or a newer Android. A TV is
  /// 540 dp high.
  bool suits(int tvSdk) =>
      locale == 0 &&
      orientation != 1 &&
      sdk <= tvSdk &&
      layout & 0xC0 != 0x80 &&
      uiMode & 0x30 != 0x20 &&
      (uiMode & 0x0F == 0 || _tv) &&
      smallest <= 540;

  /// Android's order for one asked for at xxxhdpi: a TV's own, any density (an adaptive icon), then the sharpest.
  bool betterThan(ResConfig o) {
    if (_tv != o._tv) return _tv;
    int rank(int d) => d == _any ? 1 << 20 : (d == 0 || d == _none ? 160 : d);
    if (rank(density) != rank(o.density)) return rank(density) > rank(o.density);
    return sdk > o.sdk;
  }
}

/// An element of a compiled XML file, with Android's own attributes by their ID.
class XmlElement {
  XmlElement(this.name);
  final String name;
  final Map<int, ResValue> attrs = {};
  final List<XmlElement> children = [];

  static XmlElement parse(Uint8List bytes) {
    final b = ByteData.sublistView(bytes);
    if (b.getUint16(0, Endian.little) != 3) throw const FormatException('not compiled XML');
    _Strings? pool;
    var ids = const <int>[];
    final open = <XmlElement>[];
    XmlElement? root;
    var at = b.getUint16(2, Endian.little);
    while (at + 8 <= bytes.length) {
      final type = b.getUint16(at, Endian.little), size = b.getUint32(at + 4, Endian.little);
      if (size < 8) break;
      switch (type) {
        case 1:
          pool ??= _Strings(b, at);
        case 0x180:
          ids = [for (var i = at + 8; i + 4 <= at + size; i += 4) b.getUint32(i, Endian.little)];
        case 0x102:
          final e = XmlElement(pool![b.getUint32(at + 20, Endian.little)] ?? '');
          final first = at + 16 + b.getUint16(at + 24, Endian.little), step = b.getUint16(at + 26, Endian.little);
          for (var i = 0; i < b.getUint16(at + 28, Endian.little); i++) {
            final a = first + i * step, name = b.getUint32(a + 4, Endian.little);
            if (name < ids.length) e.attrs[ids[name]] = _value(b, a + 12, pool);
          }
          open.isEmpty ? root ??= e : open.last.children.add(e);
          open.add(e);
        case 0x103:
          if (open.isNotEmpty) open.removeLast();
      }
      at += size;
    }
    return root ?? (throw const FormatException('empty XML'));
  }
}

/// Android's attribute IDs (android.R.attr).
abstract final class _A {
  static const icon = 0x01010002, name = 0x01010003, drawable = 0x01010199, src = 0x01010119, tint = 0x01010121;
  static const color = 0x010101a5, alpha = 0x0101031f, type = 0x010101a1, angle = 0x010101a0, offset = 0x01010514;
  static const startColor = 0x0101019d, centerColor = 0x0101020b, endColor = 0x0101019e, tileMode = 0x01010201;
  static const startX = 0x01010510, startY = 0x01010511, endX = 0x01010512, endY = 0x01010513;
  static const centerX = 0x010101a2, centerY = 0x010101a3, gradientRadius = 0x010101a4;
  static const viewportWidth = 0x01010402, viewportHeight = 0x01010403, pathData = 0x01010405;
  static const fillColor = 0x01010404, strokeColor = 0x01010406, strokeWidth = 0x01010407;
  static const cap = 0x0101040b, join = 0x0101040c, miter = 0x0101040d, fillType = 0x0101051e;
  static const trimStart = 0x01010408, trimEnd = 0x01010409, strokeAlpha = 0x010104cb, fillAlpha = 0x010104cc;
  static const rotation = 0x01010326, pivotX = 0x010101b5, pivotY = 0x010101b6, scaleX = 0x01010324;
  static const scaleY = 0x01010325, translateX = 0x0101045a, translateY = 0x0101045b;
  static const inset = 0x010104b5, insetLeft = 0x010101b7, insetRight = 0x010101b8, insetTop = 0x010101b9;
  static const insetBottom = 0x010101ba, left = 0x010101ad, top = 0x010101ae, right = 0x010101af, bottom = 0x010101b0;
}

// ---- The APK on the TV ----

typedef _Entry = ({int method, int packed, int size, int at, int nameLength});

/// One APK on the TV, read in pieces.
class _Apk {
  _Apk(this.tv, this.path, this.length);
  final TvShell tv;
  final String path;
  final int length;
  final Map<String, _Entry> files = {};

  /// Bytes [from] up to [to], read in whole blocks (dd skips to them, whatever the APK's size).
  Future<Uint8List> _range(int from, int to) async {
    const block = 4096;
    final first = from ~/ block, last = (math.min(to, length) + block - 1) ~/ block;
    final got = await tv.runBytes(
      "dd if='$path' bs=$block skip=$first count=${last - first} 2>/dev/null",
      timeout: const Duration(seconds: 60),
    );
    if (got.length < math.min(to, length) - first * block) throw const _Unknown('the APK was cut short');
    return Uint8List.sublistView(got, from - first * block, math.min(to, length) - first * block);
  }

  /// Its file list (the zip's central directory, at its end).
  Future<void> open() async {
    var from = math.max(0, length - (128 << 10));
    var tail = await _range(from, length);
    var b = ByteData.sublistView(tail);
    var end = tail.length - 22;
    while (end >= 0 && b.getUint32(end, Endian.little) != 0x06054b50) {
      end--;
    }
    if (end < 0) throw const _Unknown('not a zip');
    final size = b.getUint32(end + 12, Endian.little), start = b.getUint32(end + 16, Endian.little);
    if (size > 16 << 20 || start + size > length) throw const _Unknown('its file list is too long');
    if (start < from) {
      from = start;
      tail = await _range(start, start + size);
      b = ByteData.sublistView(tail);
    }
    var at = start - from;
    while (at + 46 <= tail.length && b.getUint32(at, Endian.little) == 0x02014b50) {
      final name = b.getUint16(at + 28, Endian.little);
      files[utf8.decode(Uint8List.sublistView(tail, at + 46, at + 46 + name), allowMalformed: true)] = (
        method: b.getUint16(at + 10, Endian.little),
        packed: b.getUint32(at + 20, Endian.little),
        size: b.getUint32(at + 24, Endian.little),
        at: b.getUint32(at + 42, Endian.little),
        nameLength: name,
      );
      at += 46 + name + b.getUint16(at + 30, Endian.little) + b.getUint16(at + 32, Endian.little);
    }
  }

  Future<Uint8List?> read(String name, {int most = 4 << 20}) async {
    final e = files[name];
    if (e == null) return null;
    if (e.size > most || e.packed > most) throw _Unknown('$name is ${e.size >> 20} MB');
    // The file's own header repeats its name and may pad it, so that a stored file starts on a 4 or 16 KB page.
    var b = await _range(e.at, e.at + 30 + e.nameLength + e.packed + 256);
    final d = ByteData.sublistView(b);
    if (d.getUint32(0, Endian.little) != 0x04034b50) throw const _Unknown('not a zip');
    final start = 30 + d.getUint16(26, Endian.little) + d.getUint16(28, Endian.little);
    if (b.length < start + e.packed) b = await _range(e.at, e.at + start + e.packed);
    final data = Uint8List.sublistView(b, start, start + e.packed);
    return switch (e.method) {
      0 => data,
      8 => Uint8List.fromList(ZLibDecoder(raw: true).convert(data)),
      _ => throw _Unknown('packed with method ${e.method}'),
    };
  }
}

/// Reads one app's icon. Throws when the connection drops; null when the icon is of a kind this can't draw.
class ApkIcon {
  ApkIcon._(this._sdk);
  final int _sdk;
  final List<({_Apk apk, ResTable table})> _parts = [];
  final Map<String, Uint8List> _read = {};

  static final _path = RegExp(r'^/[A-Za-z0-9_./=~+-]+\.apk$');

  /// The pieces of a split app that can hold an icon: the base, and the one for the TV's density.
  static final _split = RegExp(r'/split_config\.(l|m|h|x|xx|xxx|tv)dpi\.apk$');

  /// A resource table larger than this isn't worth the wait.
  static const maxTable = 16 << 20;

  static Future<IconArt?> read(TvShell tv, String package, {required int sdk, void Function(String)? log}) async {
    if (!AppArt.validPackage(package)) return null;
    try {
      final paths = [
        for (final l in (await tv.run('pm path $package')).split('\n'))
          if (l.trim() case final p when p.startsWith('package:') && _path.hasMatch(p.substring(8))) p.substring(8),
      ]..removeWhere((p) => p.contains('/split_') && !_split.hasMatch(p));
      if (paths.isEmpty) return null;
      final sizes = (await tv.run("stat -c %s ${paths.map((p) => "'$p'").join(' ')}")).trim().split(RegExp(r'\s+'));
      if (sizes.length != paths.length) return null;
      final icon = ApkIcon._(sdk);
      Uint8List? manifest;
      for (var i = 0; i < paths.length; i++) {
        final apk = _Apk(tv, paths[i], int.parse(sizes[i]));
        await apk.open();
        if (!paths[i].contains('/split_')) manifest = await apk.read('AndroidManifest.xml');
        final table = await apk.read('resources.arsc', most: maxTable);
        if (table != null) icon._parts.add((apk: apk, table: ResTable(table)));
      }
      final id = manifest == null ? null : iconOf(XmlElement.parse(manifest));
      if (id == null) return null;
      return await icon._drawable(id, 0);
    } on _Unknown catch (e) {
      log?.call('$package: $e');
    } on FormatException catch (e) {
      log?.call('$package: ${e.message}');
    } on RangeError {
      log?.call('$package: its files don\'t add up');
    }
    return null;
  }

  /// The icon Home shows for an app: its TV activity's own (its phone one's when it has none for a TV), else the app's.
  static ResValue? iconOf(XmlElement manifest) {
    final app = manifest.children.where((e) => e.name == 'application').firstOrNull;
    if (app == null) return null;
    bool opens(XmlElement activity, String category) => activity.children.any(
      (f) =>
          f.name == 'intent-filter' &&
          f.children.any((c) => c.name == 'category' && c.attrs[_A.name]?.text == 'android.intent.category.$category'),
    );
    final activities = app.children.where((e) => e.name == 'activity' || e.name == 'activity-alias');
    for (final c in const ['LEANBACK_LAUNCHER', 'LAUNCHER']) {
      for (final a in activities) {
        if (opens(a, c)) return a.attrs[_A.icon] ?? app.attrs[_A.icon];
      }
    }
    return app.attrs[_A.icon];
  }

  /// What [ref] stands for: a colour, or a file's name in one of the APKs.
  ({ResValue value, _Apk? apk})? _resolve(ResValue ref) {
    var v = ref;
    _Apk? from;
    for (var i = 0; v.isRef && i < 10; i++) {
      // The system's own: only the plain colours are the same on every TV.
      final system = const {0x0106000b: 0xFFFFFFFF, 0x0106000c: 0xFF000000, 0x0106000d: 0}[v.data];
      if (system != null) return (value: ResValue(0x1c, system), apk: null);
      ({ResValue value, ResConfig config})? best;
      for (final p in _parts) {
        for (final c in p.table.lookup(v.data, _sdk)) {
          if (best != null && !c.config.betterThan(best.config)) continue;
          best = c;
          from = p.apk;
        }
      }
      if (best == null) return null;
      v = best.value;
    }
    return v.isRef ? null : (value: v, apk: from);
  }

  Future<IconArt> _drawable(ResValue ref, int depth) async {
    if (depth > 6) throw const _Unknown('its icon is nested too deep');
    if (ref.isColour) return ColourArt(ref.data);
    final r = _resolve(ref);
    if (r == null) throw const _Unknown('its icon is the system\'s own');
    if (r.value.isColour) return ColourArt(r.value.data);
    final file = r.value.text;
    if (file == null || r.apk == null) throw const _Unknown('its icon isn\'t a picture');
    final bytes = _read[file] ??= await r.apk!.read(file) ?? (throw _Unknown('$file isn\'t there'));
    if (bytes.length > 4 && bytes[0] == 3 && bytes[1] == 0) return _xml(XmlElement.parse(bytes), depth);
    return PictureArt(bytes);
  }

  /// The picture an element names, or has inside it.
  Future<IconArt> _inner(XmlElement e, int attr, int depth) async {
    if (e.attrs[attr] case final a?) return _drawable(a, depth + 1);
    if (e.children.firstOrNull case final c?) return _xml(c, depth + 1);
    throw _Unknown('an empty <${e.name}>');
  }

  Future<IconArt> _xml(XmlElement e, int depth) async {
    if (depth > 6) throw const _Unknown('its icon is nested too deep');
    double share(ResValue? v) => v == null
        ? 0
        : v.type == 6
        ? v.number!
        : (v.number ?? 0) / 108; // dp of an adaptive layer
    switch (e.name) {
      case 'adaptive-icon':
        return AdaptiveArt([
          for (final layer in const ['background', 'foreground'])
            for (final c in e.children)
              if (c.name == layer) await _inner(c, _A.drawable, depth),
        ]);
      case 'color':
        return switch (await _fill(e.attrs[_A.color])) {
          PlainFill(:final argb) => ColourArt(argb),
          _ => throw const _Unknown('a <color> without one'),
        };
      case 'bitmap':
        return _inner(e, _A.src, depth);
      case 'inset':
        final all = share(e.attrs[_A.inset]);
        double side(int a) => e.attrs[a] == null ? all : share(e.attrs[a]);
        return LayersArt([
          (
            art: await _inner(e, _A.drawable, depth),
            left: side(_A.insetLeft),
            top: side(_A.insetTop),
            right: side(_A.insetRight),
            bottom: side(_A.insetBottom),
          ),
        ]);
      case 'layer-list':
        return LayersArt([
          for (final c in e.children)
            (
              art: await _inner(c, _A.drawable, depth),
              left: share(c.attrs[_A.left]),
              top: share(c.attrs[_A.top]),
              right: share(c.attrs[_A.right]),
              bottom: share(c.attrs[_A.bottom]),
            ),
        ]);
      case 'shape':
        for (final c in e.children) {
          if (c.name == 'solid') return _xml(XmlElement('color')..attrs.addAll(c.attrs), depth);
          if (c.name == 'gradient') return GradientArt(await _gradient(c), angle: c.attrs[_A.angle]?.number ?? 0);
        }
        throw const _Unknown('an empty <shape>');
      case 'vector':
        return VectorArt(
          width: e.attrs[_A.viewportWidth]?.number ?? (throw const _Unknown('a <vector> without a size')),
          height: e.attrs[_A.viewportHeight]?.number ?? (throw const _Unknown('a <vector> without a size')),
          alpha: e.attrs[_A.alpha]?.number ?? 1,
          tint: switch (await _fill(e.attrs[_A.tint])) {
            PlainFill(:final argb) => argb,
            _ => null,
          },
          root: VectorGroup(await _nodes(e)),
        );
      default:
        throw _Unknown('<${e.name}> isn\'t drawn here');
    }
  }

  Future<List<VectorNode>> _nodes(XmlElement parent) async => [
    for (final e in parent.children)
      switch (e.name) {
        'group' => VectorGroup(
          await _nodes(e),
          rotation: e.attrs[_A.rotation]?.number ?? 0,
          pivotX: e.attrs[_A.pivotX]?.number ?? 0,
          pivotY: e.attrs[_A.pivotY]?.number ?? 0,
          scaleX: e.attrs[_A.scaleX]?.number ?? 1,
          scaleY: e.attrs[_A.scaleY]?.number ?? 1,
          translateX: e.attrs[_A.translateX]?.number ?? 0,
          translateY: e.attrs[_A.translateY]?.number ?? 0,
        ),
        'clip-path' => VectorClip(_text(e.attrs[_A.pathData])),
        'path' => await _pathOf(e),
        _ => throw _Unknown('<${e.name}> in a <vector>'),
      },
  ];

  Future<VectorPath> _pathOf(XmlElement e) async {
    final a = e.attrs;
    if ((a[_A.trimStart]?.number ?? 0) != 0 || (a[_A.trimEnd]?.number ?? 1) != 1) {
      throw const _Unknown('a trimmed path');
    }
    return VectorPath(
      _text(a[_A.pathData]),
      fill: await _fill(a[_A.fillColor]),
      stroke: await _fill(a[_A.strokeColor]),
      fillAlpha: a[_A.fillAlpha]?.number ?? 1,
      strokeAlpha: a[_A.strokeAlpha]?.number ?? 1,
      strokeWidth: a[_A.strokeWidth]?.number ?? 0,
      cap: a[_A.cap]?.data ?? 0,
      join: a[_A.join]?.data ?? 0,
      miter: a[_A.miter]?.number ?? 4,
      evenOdd: a[_A.fillType]?.data == 1,
    );
  }

  String _text(ResValue? v) {
    if (v == null) throw const _Unknown('a path without its line');
    return v.text ?? _resolve(v)?.value.text ?? (throw const _Unknown('a path without its line'));
  }

  Future<IconFill?> _fill(ResValue? v) async {
    if (v == null || v.type == 0) return null;
    if (v.isColour) return PlainFill(v.data);
    final r = _resolve(v);
    if (r == null) throw const _Unknown('a colour of the system\'s');
    if (r.value.isColour) return PlainFill(r.value.data);
    final bytes = r.value.text == null ? null : await r.apk?.read(r.value.text!);
    if (bytes == null) throw const _Unknown('a colour that isn\'t one');
    final e = XmlElement.parse(bytes);
    if (e.name == 'gradient') return _gradient(e);
    // A colour for each state: the last is for none of them.
    if (e.name == 'selector' && e.children.isNotEmpty) return _fill(e.children.last.attrs[_A.color]);
    throw _Unknown('<${e.name}> as a colour');
  }

  Future<IconGradient> _gradient(XmlElement e) async {
    final a = e.attrs;
    Future<int?> colour(ResValue? v) async => switch (await _fill(v)) {
      PlainFill(:final argb) => argb,
      _ => null,
    };
    var stops = <(double, int)>[
      for (final c in e.children)
        if (c.name == 'item') (c.attrs[_A.offset]?.number ?? 0, await colour(c.attrs[_A.color]) ?? 0),
    ];
    if (stops.isEmpty) {
      final middle = await colour(a[_A.centerColor]);
      stops = [
        (0, await colour(a[_A.startColor]) ?? 0),
        if (middle != null) (0.5, middle),
        (1, await colour(a[_A.endColor]) ?? 0),
      ];
    }
    final kind = a[_A.type]?.data ?? 0;
    double n(int id) => a[id]?.number ?? 0;
    return IconGradient(
      kind: kind,
      stops: stops,
      x1: n(kind == 0 ? _A.startX : _A.centerX),
      y1: n(kind == 0 ? _A.startY : _A.centerY),
      x2: n(_A.endX),
      y2: n(_A.endY),
      radius: n(_A.gradientRadius),
      tile: a[_A.tileMode]?.data ?? 0,
    );
  }
}
