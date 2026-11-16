import 'package:flutter/widgets.dart';

import '../../core/theme_pack.dart';
import '../../ui/buttons.dart';
import '../../ui/form_factor.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';
import '../theme_picks.dart';
import '../theme_question.dart';
import '../../core/theme_choice.dart';
import '../../ui/glass.dart';
import 'reconnect_notice.dart';

class ReviewStep extends StatelessWidget {
  const ReviewStep({super.key, required this.c, required this.wallpaperOf});
  final SetupController c;

  /// The wallpaper picture for a theme's card.
  final ImageProvider Function(ThemePack) wallpaperOf;

  String get _keepText => c.existingPictures?.fromLauncher != null
      ? 'The new launcher starts with a copy of your current theme.'
      : 'Your TV keeps its own theme.';

  @override
  Widget build(BuildContext context) {
    final phone = FormFactor.of(context).isPhone;
    return StepCard(
      title: 'Review changes',
      lead: 'This is everything that will change on the TV. Nothing is removed, and Undo everything puts it back.',
      actions: ButtonRow(
        leading: AppButton.secondary(
          label: 'Back',
          icon: AppIcons.arrowLeft,
          onPressed: () => c.goTo(SetupStep.modelCheck),
        ),
        children: [
          AppButton(
            label: 'Make these changes',
            onPressed: ReconnectNotice.holds(c)
                ? null
                : () async {
                    if (c.needsThemeQuestion && !await askThemeQuestion(context, c)) return;
                    c.makeChanges();
                  },
          ),
        ],
      ),
      children: [
        ReconnectNotice(c: c),
        Text('Theme', style: Type.label),
        const SizedBox(height: Space.s),
        if (c.keepingTheme)
          GlassCard(
            child: phone
                // A phone has no room beside the sentence for the button, so it goes under it.
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_keepText, style: Type.label),
                      const SizedBox(height: Space.m),
                      AppButton.secondary(
                        label: 'Use a new theme instead',
                        onPressed: () => c.answerTheme(ThemeChoice.replace),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: Text(_keepText, style: Type.label)),
                      const SizedBox(width: Space.m),
                      AppButton.secondary(
                        label: 'Use a new theme instead',
                        onPressed: () => c.answerTheme(ThemeChoice.replace),
                      ),
                    ],
                  ),
          )
        else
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
