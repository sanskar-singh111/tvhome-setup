// Asked before replacing a theme on the TV that this app can't read: nothing can be saved of it, so it can't be put
// back. Keeping it is the default. (A theme it can read opens in the editor instead: editor/tv_theme_ui.dart.)
import 'package:flutter/widgets.dart';

import '../core/theme_choice.dart';
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/tokens.dart';
import 'setup_controller.dart';

/// True for "Replace it". "Keep my current theme" and closing the dialog both mean no.
Future<bool> askThemeQuestion(BuildContext context, SetupController c) async {
  final choice = await showGlassDialog<ThemeChoice>(context, builder: (_) => const ThemeQuestion());
  if (choice == null) return false;
  c.answerTheme(choice);
  return choice == ThemeChoice.replace;
}

class ThemeQuestion extends StatelessWidget {
  const ThemeQuestion({super.key});

  @override
  Widget build(BuildContext context) => GlassDialog(
    title: 'Replace your TV\'s theme?',
    width: 520,
    body: Text(
      'Your TV already has a theme, but it doesn\'t let this app read it, so no copy can be saved. '
      'Applying this theme replaces it, and Undo everything can\'t bring it back.',
      style: Type.body,
    ),
    actions: [
      AppButton.secondary(label: 'Replace it', onPressed: () => Navigator.of(context).pop(ThemeChoice.replace)),
      AppButton(
        label: 'Keep my current theme',
        autofocus: true,
        onPressed: () => Navigator.of(context).pop(ThemeChoice.keep),
      ),
    ],
  );
}
