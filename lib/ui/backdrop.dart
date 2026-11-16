// The window's background: the current theme's wallpaper, filling the window, under black at 0 to 22% depending on how
// bright it is (WallpaperTone). A new wallpaper
// fades in over the old one (opacity only, 420 ms); the old one stays fully opaque underneath until the new one is
// in, so the picture never dips darker halfway.
import 'package:flutter/widgets.dart';

import 'motion.dart';
import 'profile_knobs.dart';

class WallpaperBackdrop extends StatefulWidget {
  const WallpaperBackdrop({super.key, required this.image, required this.dim, required this.child});
  final ImageProvider image;

  /// How much black over the picture, 0 to 0.22. Changes with the same 420 ms fade as the picture.
  final double dim;
  final Widget child;

  @override
  State<WallpaperBackdrop> createState() => _WallpaperBackdropState();
}

class _WallpaperBackdropState extends State<WallpaperBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this, value: 1);
  late ImageProvider _current = widget.image;
  ImageProvider? _previous;

  @override
  void didUpdateWidget(WallpaperBackdrop old) {
    super.didUpdateWidget(old);
    if (widget.image != old.image) _crossfadeTo(widget.image);
  }

  Future<void> _crossfadeTo(ImageProvider next) async {
    // Decode first, so the fade starts with the picture ready instead of fading in an empty frame.
    await precacheImage(next, context);
    if (!mounted || next != widget.image) return;
    setState(() {
      _previous = _current;
      _current = next;
    });
    _fade.duration = Motion.fade(context, Motion.themeCrossfade);
    await _fade.forward(from: 0).orCancel.catchError((_) {});
    if (mounted) setState(() => _previous = null);
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  /// The dim is laid into each picture as it's drawn (its colour scaled by 1 - dim), which is exactly black at dim over
  /// it, without a window-sized layer of black drawn over everything each frame.
  Widget _picture(ImageProvider p, double dim) => Image(
    image: p,
    fit: BoxFit.cover,
    width: double.infinity,
    height: double.infinity,
    filterQuality: FilterQuality.medium,
    gaplessPlayback: true,
    excludeFromSemantics: true,
    color: Color.from(alpha: 1, red: 1 - dim, green: 1 - dim, blue: 1 - dim),
    colorBlendMode: BlendMode.modulate,
  );

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF07080D)),
        if (!(profiling && Knobs.noWallpaper))
          TweenAnimationBuilder<double>(
            tween: Tween(end: widget.dim),
            duration: Motion.fade(context, Motion.themeCrossfade),
            curve: Motion.curve,
            builder: (context, dim, _) => Stack(
              fit: StackFit.expand,
              children: [
                if (_previous != null) _picture(_previous!, dim),
                FadeTransition(
                  opacity: CurvedAnimation(parent: _fade, curve: Motion.curve),
                  child: _picture(_current, dim),
                ),
              ],
            ),
          ),
        widget.child,
      ],
    );
  }
}
