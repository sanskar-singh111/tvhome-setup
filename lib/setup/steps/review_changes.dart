import 'package:flutter/widgets.dart';

import '../../core/theme_pack.dart';
import '../../ui/buttons.dart';
import '../../ui/form_factor.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';
import '../theme_picks.dart';
import '../../core/theme_choice.dart';
import 'reconnect_notice.dart';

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
        children: [AppButton(label: 'Make these changes', onPressed: ReconnectNotice.holds(c) ? null : c.makeChanges)],
      ),
      children: [
        ReconnectNotice(c: c),
        Text('Theme', style: Type.label),
        const SizedBox(height: Space.s),
        if (c.themeChoice != null) ...[_StartFrom(c: c), if (!c.keepingTheme) const SizedBox(height: Space.m)],
        if (!c.keepingTheme)
          ThemePicks(themes: c.env.themes, selected: c.selectedTheme, onPick: c.chooseTheme, wallpaperOf: wallpaperOf),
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

/// The TV has a theme already: what was found, then Keep and edit (the default) or Start fresh from a theme.
class _StartFrom extends StatelessWidget {
  const _StartFrom({required this.c});
  final SetupController c;

  @override
  Widget build(BuildContext context) {
    final readable = c.existingPictures?.readable ?? true;
    final moves = c.existingPictures?.fromLauncher != null;
    final keep = _choice(
      ThemeChoice.keep,
      readable ? 'Keep and edit' : 'Keep it',
      !readable
          ? 'It stays on the TV as it is. The editor can\'t open it.'
          : moves
          ? 'The new launcher gets a copy of all of it, and the editor opens on it.'
          : 'All of it stays on the TV, and the editor opens on it.',
    );
    final fresh = _choice(
      ThemeChoice.replace,
      'Start fresh from a theme',
      !readable
          ? 'Replaces it with the theme you pick. Undo everything can\'t bring it back.'
          : moves
          ? 'The new launcher starts with the theme you pick. Your current launcher keeps its own.'
          : 'Replaces it with the theme you pick. Undo everything brings back how the TV was before TV Setup first '
                'changed it.',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          readable
              ? c.foundTheme?.summary(c.env.themes) ?? 'Found on this TV: a theme of its own'
              : 'Your TV has a theme that it doesn\'t let this app read.',
          style: Type.body,
        ),
        const SizedBox(height: Space.m),
        if (FormFactor.of(context).isPhone) ...[
          keep,
          const SizedBox(height: Space.s),
          fresh,
        ] else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: keep),
                const SizedBox(width: Space.m),
                Expanded(child: fresh),
              ],
            ),
          ),
      ],
    );
  }

  Widget _choice(ThemeChoice choice, String title, String detail) => ChoiceCard(
    selected: c.themeChoice == choice,
    onTap: () => c.answerTheme(choice),
    semanticLabel: '$title. $detail',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Type.label),
        const SizedBox(height: 2),
        Text(detail, style: Type.bodySmall),
      ],
    ),
  );
}
