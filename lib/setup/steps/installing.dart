import 'package:flutter/widgets.dart';

import '../../ui/buttons.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';
import '../undo_dialog.dart';

class InstallingStep extends StatelessWidget {
  const InstallingStep({super.key, required this.c, required this.onExportLog});
  final SetupController c;
  final VoidCallback onExportLog;

  @override
  Widget build(BuildContext context) {
    final failed = c.failure != null;
    return StepCard(
      title: failed ? 'Setup stopped' : 'Setting up your TV',
      lead: failed
          ? 'Nothing after this step was changed. You can try again, or put everything back.'
          : 'Keep the TV on. Each step checks that nothing is playing first.',
      actions: failed
          ? ButtonRow(
              leading: AppButton.secondary(label: 'Export log', icon: AppIcons.download, onPressed: onExportLog),
              children: [
                AppButton.secondary(
                  label: 'Undo everything',
                  icon: AppIcons.undo,
                  onPressed: () => showUndoDialog(context, c),
                ),
                AppButton(label: 'Try again', icon: AppIcons.refresh, onPressed: c.makeChanges),
              ],
            )
          : const SizedBox(height: Sizes.minTap),
      children: [
        for (final change in c.plan)
          MarkLine(
            mark: switch (c.progress[change.id]) {
              TaskStatus.done => const Mark.done(),
              TaskStatus.running => const Spinner(),
              TaskStatus.failed => const Mark.problem(),
              _ => const Mark.waiting(),
            },
            title: change.title,
            detail: c.progress[change.id] == TaskStatus.failed ? c.failure : null,
          ),
      ],
    );
  }
}
