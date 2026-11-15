// The editor's wallpaper, dimmed, blurred and saturated once into a small picture, for the glass over it to paint
// instead of blurring live. Used on Android, where a live blur behind the Adjust sheet would be redone on every frame
// it moves or the mini TV animates. Like the Night Wave's copy, it's redrawn only when the wallpaper, its dim or the
// screen size changes; until the new one is ready, glass keeps the old one (or its plain tint at the very start).
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../ui/backdrop_source.dart';
import '../ui/glass.dart' show saturationMatrix;
import '../ui/tokens.dart';

class WallpaperGlass extends StatefulWidget {
  const WallpaperGlass({super.key, required this.image, required this.dim, required this.child});
  final ImageProvider image;

  /// The black laid over the picture (WallpaperBackdrop's), so the copy matches what's on screen.
  final double dim;
  final Widget child;

  @override
  State<WallpaperGlass> createState() => _WallpaperGlassState();
}

class _WallpaperGlassState extends State<WallpaperGlass> {
  final _origin = GlobalKey();
  BackdropImage? _copy;
  (ImageProvider, double, Size)? _for;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Timer? _debounce;

  void _want(Size size) {
    final key = (widget.image, widget.dim, size);
    if (_for == key || size.isEmpty) return;
    _for = key;
    _debounce?.cancel();
    // Straight away the first time; after a resize, once it has settled.
    _debounce = Timer(_copy == null ? Duration.zero : const Duration(milliseconds: 150), () => _resolve(key));
  }

  void _resolve((ImageProvider, double, Size) key) {
    if (!mounted) return;
    _stopListening();
    final stream = key.$1.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener l;
    l = ImageStreamListener((info, _) async {
      _stopListening();
      final copy = await renderBlurredWallpaper(info.image, key.$3, key.$2);
      info.dispose();
      if (!mounted || _for != key) {
        copy.image.dispose();
        return;
      }
      final old = _copy;
      setState(() => _copy = copy);
      old?.image.dispose();
    }, onError: (_, _) => _stopListening());
    _stream = stream;
    _listener = l;
    stream.addListener(l);
  }

  void _stopListening() {
    final l = _listener;
    if (l != null) _stream?.removeListener(l);
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _stopListening();
    _copy?.image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        _want(box.biggest);
        return KeyedSubtree(
          key: _origin,
          child: BackdropSource(image: _copy, origin: _origin, wave: false, child: widget.child),
        );
      },
    );
  }
}

/// [image] as the window shows it (cover, centred) under [dim] black, blurred and saturated like glass, at [scale].
Future<BackdropImage> renderBlurredWallpaper(ui.Image image, Size size, double dim, {double scale = 0.5}) async {
  final w = (size.width * scale).round().clamp(1, 4096), h = (size.height * scale).round().clamp(1, 4096);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(scale);
  paintImage(canvas: c, rect: Offset.zero & size, image: image, fit: BoxFit.cover, filterQuality: FilterQuality.medium);
  c.drawRect(Offset.zero & size, Paint()..color = Palette.wallpaperDim.withValues(alpha: dim));
  final sharp = await rec.endRecording().toImage(w, h);
  final blurred = ui.PictureRecorder();
  Canvas(blurred).drawImage(
    sharp,
    Offset.zero,
    Paint()
      ..imageFilter = ui.ImageFilter.compose(
        outer: ui.ColorFilter.matrix(saturationMatrix(Sizes.saturation)),
        inner: ui.ImageFilter.blur(sigmaX: Sizes.blur * scale, sigmaY: Sizes.blur * scale, tileMode: TileMode.mirror),
      ),
  );
  final out = await blurred.endRecording().toImage(w, h);
  sharp.dispose();
  return BackdropImage(out, scale);
}
