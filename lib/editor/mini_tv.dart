// Where the live mini TV goes. For now: a 16:9 screen in a slim TV frame showing the theme's wallpaper, and a note that
// the live preview comes next. The real one must draw the Home screen with the launcher's own rules (layout, dock,
// glow, fonts), so what's shown here is what the TV shows.
import 'package:flutter/widgets.dart';

import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';

class MiniTvPlaceholder extends StatelessWidget {
  const MiniTvPlaceholder({super.key, required this.wallpaper});
  final ImageProvider wallpaper;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Preview of the TV. A live preview comes in a later version.',
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: DecoratedBox(
          // The frame: near black, like the TV's bezel, with the same 1 px edge as glass.
          decoration: BoxDecoration(
            color: const Color(0xFF05070D),
            borderRadius: BorderRadius.circular(Radii.card + 2),
            border: Border.all(color: Palette.glassBorder),
            boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 12))],
          ),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Radii.card - 4),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image(image: wallpaper, fit: BoxFit.cover, excludeFromSemantics: true, gaplessPlayback: true),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Space.l),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: GlassCard(
                          padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: 14),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(AppIcons.tv, color: Palette.white, size: 22),
                              const SizedBox(width: Space.m),
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('Live preview', style: Type.label),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Coming next: your Home screen, drawn here just as the TV draws it.',
                                      style: Type.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
