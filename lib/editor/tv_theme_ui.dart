// What the editor shows while it reads the TV's own theme (Start from this TV), and what it asks before Put on TV:
// when the pick would replace a theme of the TV's own, and when the TV's theme changed since it was read. Nothing on
// the TV is ever written over without one of these being answered.
import 'package:flutter/widgets.dart';

import '../setup/setup_controller.dart';
import '../setup/step_card.dart';
import '../setup/theme_question.dart';
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/form_factor.dart';
import '../ui/tokens.dart';
import 'editor_controller.dart';
import 'saved_tv_ui.dart';

/// In place of the editor while the TV's theme is read, or when it couldn't be.
class TvThemeLoading extends StatelessWidget {
  const TvThemeLoading({super.key, required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(FormFactor.of(context).isPhone ? Space.m : Space.xl),
    child: Center(
      child: ListenableBuilder(
        listenable: Listenable.merge([e, e.setup]),
        builder: (context, _) => switch (e.tvLoad) {
          TvLoad.failed => _failed(context),
          TvLoad.opening => e.openingKept ? const Spinner(size: 22) : _connecting(context),
          _ => _reading(context),
        },
      ),
    ),
  );

  Widget _reading(BuildContext context) {
    final of = e.filesOf, here = e.filesHere;
    final status = e.setup.reconnectNeedsAllow
        ? 'Press Allow on your TV'
        : of == 0
        ? 'Looking at what your TV has'
        : here < of
        ? 'Pictures and fonts: $here of $of'
        : 'Getting it ready';
    return StepCard(
      title: 'Reading your TV\'s theme',
      lead: 'The editor opens on what your TV has now. Nothing on the TV changes.',
      actions: const SizedBox.shrink(),
      children: [
        Row(
          children: [
            const Spinner(size: 22),
            const SizedBox(width: Space.m),
            Expanded(
              child: Semantics(
                liveRegion: of == 0 || here == of,
                child: Text(status, style: Type.label),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.m),
        Text('The first time takes longest.', style: Type.bodySmall),
      ],
    );
  }

  /// A saved TV whose theme isn't kept here yet: the editor needs the TV first.
  Widget _connecting(BuildContext context) {
    final c = e.setup, changed = c.connected && c.tvChanges.isNotEmpty;
    return StepCard(
      title: changed ? 'Your TV has changed' : 'Connecting to ${c.tvName}',
      lead: 'The editor opens on what your TV has now. Nothing on the TV changes.',
      actions: ButtonRow(
        leading: AppButton.secondary(label: 'Your TVs', onPressed: c.closeEditor),
        children: [if (changed) AppButton(label: 'Check the TV', autofocus: true, onPressed: c.checkChangedTv)],
      ),
      children: [
        if (changed)
          Text(changesInWords(c.tvChanges, c.profile!.info, c.current?.info).join(' '), style: Type.label)
        else
          Row(
            children: [
              const Spinner(size: 22),
              const SizedBox(width: Space.m),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(switch (c.savedLink) {
                    SavedLink.askingAllow => 'Press Allow on your TV',
                    SavedLink.looking => 'Looking for it on your network',
                    _ => 'Connecting',
                  }, style: Type.label),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _failed(BuildContext context) => StepCard(
    title: 'Your TV\'s theme wasn\'t read',
    lead: e.loadProblem,
    actions: ButtonRow(
      leading: AppButton.secondary(
        label: e.canKeepEditing ? 'Back to the editor' : 'Leave the editor',
        onPressed: e.canKeepEditing ? e.keepEditing : e.setup.closeEditor,
      ),
      children: [AppButton(label: 'Try again', autofocus: true, onPressed: e.loadFromTv)],
    ),
    children: [
      Text(
        'The editor starts from what the TV has, so that Put on TV never replaces something you haven\'t seen here.',
        style: Type.bodySmall,
      ),
    ],
  );
}

/// Put on TV, with its questions.
Future<void> putOnTvAsking(BuildContext context, EditorController e) async {
  final c = e.setup;
  if (c.tvChanges.isNotEmpty) return showSavedTvDialog(context, e);
  if (c.keepingUnread) {
    if (!await askThemeQuestion(context, c)) return;
  } else if (e.replacesTvTheme && !await _confirmReplace(context, e)) {
    return;
  }
  await e.putOnTv();
  if (e.changedOnTv != null && context.mounted) await askAboutChange(context, e);
}

/// The pick is one of this app's themes, and the TV shows a theme of its own: true for replacing it.
Future<bool> _confirmReplace(BuildContext context, EditorController e) async =>
    await showGlassDialog<bool>(
      context,
      builder: (context) => GlassDialog(
        title: 'Replace your TV\'s theme?',
        width: 520,
        body: Text(
          'Your TV has a theme of its own. ${e.theme.manifest.name} replaces its dock, wallpaper, fonts and settings; '
          'the watchlist and mood cards stay. To go back, pick Your TV and put that on again before you leave '
          'the editor. Undo everything brings back how the TV was before TV Setup first changed it.',
          style: Type.body,
        ),
        actions: [
          AppButton.secondary(label: 'Replace it', onPressed: () => Navigator.of(context).pop(true)),
          AppButton(label: 'Keep my TV\'s theme', autofocus: true, onPressed: () => Navigator.of(context).pop(false)),
        ],
      ),
    ) ??
    false;

enum _Change { reload, anyway }

/// "Your TV's theme has changed": what changed, and Reload from the TV (the default) or Put mine on anyway. Closing
/// it does neither: the TV keeps what it has, and the next Put on TV looks again.
Future<void> askAboutChange(BuildContext context, EditorController e) async {
  final words = e.changedOnTv ?? const [];
  final what = switch (words.length) {
    0 => '',
    1 => ': ${words.single}',
    _ => ': ${words.take(words.length - 1).join(', ')} and ${words.last}',
  };
  final answer = await showGlassDialog<_Change>(
    context,
    builder: (context) => GlassDialog(
      title: 'Your TV\'s theme has changed',
      width: 520,
      body: Text(
        'Something changed on the TV since it was read here$what. It may have been another phone, TV Studio, or '
        'someone at the TV. Nothing was sent.\n\n'
        'Reload takes in what the TV has now and keeps the changes you made here. Putting yours on anyway replaces '
        'what changed.',
        style: Type.body,
      ),
      actions: [
        AppButton.secondary(label: 'Put mine on anyway', onPressed: () => Navigator.of(context).pop(_Change.anyway)),
        AppButton(
          label: 'Reload from the TV',
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(_Change.reload),
        ),
      ],
    ),
  );
  e.setup.log.add('editor: changed on the TV, answered ${answer?.name ?? 'nothing'}');
  switch (answer) {
    case _Change.reload:
      await e.loadFromTv();
    case _Change.anyway:
      await e.putOnTv(anyway: true);
    case null:
      e.forgetChange();
  }
}
