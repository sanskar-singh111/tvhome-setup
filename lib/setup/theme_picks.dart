// The theme choices as picture cards, used in Review changes and in the editor.
import 'package:flutter/widgets.dart';

import '../core/theme_pack.dart';
import '../ui/tokens.dart';
import 'step_card.dart';

class ThemePicks extends StatelessWidget {
  const ThemePicks({
    super.key,
    required this.themes,
    required this.selected,
    required this.onPick,
    required this.wallpaperOf,
  });

  final List<ThemePack> themes;
  final ThemePack selected;
  final ValueChanged<ThemePack> onPick;
  final ImageProvider Function(ThemePack) wallpaperOf;

  /// Four picks stand two by two where each would be too narrow for its name (a phone).
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (themes.length < 4 || box.maxWidth / themes.length >= 116) return _row(themes);
      final half = (themes.length / 2).ceil();
      return Column(
        children: [
          _row(themes.sublist(0, half)),
          const SizedBox(height: Space.m),
          _row(themes.sublist(half)),
        ],
      );
    },
  );

  Widget _row(List<ThemePack> themes) {
    return Row(
      children: [
        for (final (i, t) in themes.indexed) ...[
          if (i > 0) const SizedBox(width: Space.m),
          Expanded(
            child: ChoiceCard(
              selected: t == selected,
              onTap: () => onPick(t),
              semanticLabel: '${t.manifest.name} theme',
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.card - 6),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: t.config['icon_dock'] == true
                          ? Stack(
                              fit: StackFit.expand,
                              children: [
                                Image(image: wallpaperOf(t), fit: BoxFit.cover, excludeFromSemantics: true),
                                const _GlassDockMark(),
                              ],
                            )
                          : Image(image: wallpaperOf(t), fit: BoxFit.cover, excludeFromSemantics: true),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
                    child: Text(t.manifest.name, style: Type.label),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A theme with the glass dock: its rounded glass bar along the picture's bottom, as on the TV, so it reads apart from
/// a theme with the same wallpaper.
class _GlassDockMark extends StatelessWidget {
  const _GlassDockMark();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth * 0.63, h = box.maxHeight * 0.16;
        return Align(
          alignment: const Alignment(0, 0.82),
          child: Container(
            width: w,
            height: h,
            padding: EdgeInsets.symmetric(horizontal: h * 0.22),
            decoration: BoxDecoration(
              color: const Color(0x38DDE2EA),
              borderRadius: BorderRadius.circular(h * 0.42),
              border: Border.all(color: const Color(0x66FFFFFF), width: 0.75),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (var i = 0; i < 6; i++)
                  Container(
                    width: h * 0.6,
                    height: h * 0.6,
                    decoration: BoxDecoration(
                      color: Color(i < 4 ? 0xCCFFFFFF : 0x4DFFFFFF),
                      borderRadius: BorderRadius.circular(h * 0.15),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
