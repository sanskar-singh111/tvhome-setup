import 'package:flutter/widgets.dart';

import '../../ui/buttons.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';
import '../undo_dialog.dart';

class DoneStep extends StatelessWidget {
  const DoneStep({super.key, required this.c, required this.onExportLog, required this.onFinish});
  final SetupController c;
  final VoidCallback onExportLog;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final launcherOnly = c.profile?.launcherOnly ?? false;
    return StepCard(
      title: 'Your TV is ready',
      lead: launcherOnly
          ? 'The launcher is in your apps. Open it from there.'
          : 'Press Home on the remote to see your new Home screen.',
      actions: ButtonRow(
        leading: AppButton.secondary(
          label: 'Undo everything',
          icon: AppIcons.undo,
          onPressed: () => showUndoDialog(context, c),
        ),
        children: [
          AppButton.secondary(label: 'Export log', icon: AppIcons.download, onPressed: onExportLog),
          AppButton(label: 'Finish', onPressed: onFinish),
        ],
      ),
      children: [
        for (final change in c.plan) MarkLine(mark: const Mark.done(), title: change.title),
        const SizedBox(height: Space.l),
        GlassCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(AppIcons.shield, color: Palette.white, size: 22),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Turn debugging off when you are done', style: Type.label),
                    const SizedBox(height: 2),
                    Text(
                      'In Developer options on the TV, turn off USB debugging and Network debugging. '
                      'Turn them on again whenever you want to change the theme.',
                      style: Type.bodySmall,
                    ),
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
