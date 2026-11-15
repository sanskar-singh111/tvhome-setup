// Asked once per TV, before the first theme apply, when the launcher already has a theme with pictures of its own.
// Keeping it is the default; replacing it saves a copy first.
import '../core/host_services.dart';

import 'package:flutter/material.dart' show SelectableText;

import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/theme_choice.dart';
import '../platform/reveal.dart';
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'setup_controller.dart';

/// The editor's Put on TV: asks if this TV needs it, remembers the answer, and says whether to apply the theme.
Future<bool> confirmThemeReplace(BuildContext context, SetupController c) async {
  if (c.themeChoice == ThemeChoice.replace) return true;
  if (c.themeChoice == ThemeChoice.keep) {
    // Already answered "keep": the button that brought us here said "Replace my theme with this".
    c.answerTheme(ThemeChoice.replace);
    return true;
  }
  if (c.existingPictures == null) await c.lookForPictures();
  if (!c.needsThemeQuestion || !context.mounted) return true;
  return askThemeQuestion(context, c);
}

/// The question itself. True for "Replace it". "Keep my current theme" and closing the dialog both mean no; only an
/// answer is remembered, so closing it asks again next time.
Future<bool> askThemeQuestion(BuildContext context, SetupController c) async {
  final choice = await showGlassDialog<ThemeChoice>(
    context,
    builder: (_) => ThemeQuestion(pictures: c.existingPictures!, backupFolder: c.backupFolder),
  );
  if (choice == null) return false; // closed without an answer: nothing happens, and it asks again next time
  c.answerTheme(choice);
  return choice == ThemeChoice.replace;
}

class ThemeQuestion extends StatelessWidget {
  const ThemeQuestion({super.key, required this.pictures, required this.backupFolder});
  final ExistingPictures pictures;
  final Directory backupFolder;

  @override
  Widget build(BuildContext context) {
    final n = pictures.count;
    return GlassDialog(
      title: 'Replace your TV\'s theme?',
      width: 520,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            pictures.fromLauncher != null
                ? 'Your current launcher has a theme with $n ${n == 1 ? 'picture' : 'pictures'} '
                      '(${pictures.kindsText}). The new launcher can start with a copy of it, or with this theme. '
                      'Your current launcher keeps its own theme either way, and Undo everything makes it Home again.'
                : pictures.readable
                ? 'Your TV already has a theme with $n ${n == 1 ? 'picture' : 'pictures'} (${pictures.kindsText}). '
                      'Applying this theme replaces them. A copy is saved on $thisDevice first, and Undo everything '
                      'brings them back.'
                : 'Your TV already has a theme, but it doesn\'t let this app read it, so no copy can be saved. '
                      'Applying this theme replaces it, and Undo everything can\'t bring it back.',
            style: Type.body,
          ),
          if (pictures.readable && pictures.fromLauncher == null) ...[
            const SizedBox(height: Space.l),
            GlassCard(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.s, Space.m),
              child: Row(
                children: [
                  const Icon(AppIcons.folder, color: Palette.white, size: 20),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('The copy goes in', style: Type.label),
                        const SizedBox(height: 2),
                        SelectableText(friendlyPath(backupFolder), style: Type.bodySmall),
                      ],
                    ),
                  ),
                  if (canRevealFolders) ...[
                    const SizedBox(width: Space.s),
                    AppButton.secondary(label: 'Open', onPressed: () => revealFolder(backupFolder)),
                  ],
                ],
              ),
            ),
          ],
        ],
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
}
