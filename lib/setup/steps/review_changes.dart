import 'package:flutter/widgets.dart';

import '../../core/theme_pack.dart';
import '../../ui/buttons.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';

class ReviewStep extends StatelessWidget {
  const ReviewStep({super.key, required this.c, required this.wallpaperOf});
  final SetupController c;

  /// The wallpaper picture for a theme's card.
  final ImageProvider Function(ThemePack) wallpaperOf;

  @override
  Widget build(BuildContext context) {
    return StepCard(
      title: 'Review changes',
      lead: 'This is everything that will change on the TV. Nothing is removed, and Undo everything puts it back.',
      actions: ButtonRow(
        leading: AppButton.secondary(
          label: 'Back',
          icon: AppIcons.arrowLeft,
          onPressed: () => c.goTo(SetupStep.modelCheck),
        ),
        children: [AppButton(label: 'Make these changes', onPressed: c.makeChanges)],
      ),
      children: [
        Text('Theme', style: Type.label),
        const SizedBox(height: Space.s),
        Row(
          children: [
            for (final (i, t) in c.env.themes.indexed) ...[
              if (i > 0) const SizedBox(width: Space.m),
              Expanded(
                child: ChoiceCard(
                  selected: t == c.selectedTheme,
                  onTap: () => c.chooseTheme(t),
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
        ),
        const SizedBox(height: Space.xl),
        Text('On the TV', style: Type.label),
        const SizedBox(height: Space.xs),
        for (final (i, change) in c.plan.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text('${i + 1}', style: Type.label),
                  ),
                ),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(change.title, style: Type.label),
                      const SizedBox(height: 2),
                      Text(change.detail, style: Type.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
