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

  @override
  Widget build(BuildContext context) {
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
                      child: Image(image: wallpaperOf(t), fit: BoxFit.cover, excludeFromSemantics: true),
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
