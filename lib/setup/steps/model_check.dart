import 'package:flutter/widgets.dart';

import '../../core/device_profile.dart';
import '../../editor/saved_tv_ui.dart' show changesInWords;
import '../../ui/buttons.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';
import 'reconnect_notice.dart';

class ModelCheckStep extends StatelessWidget {
  const ModelCheckStep({super.key, required this.c});
  final SetupController c;

  @override
  Widget build(BuildContext context) {
    final p = c.profile;
    final block = c.playback?.block;
    return StepCard(
      title: p == null ? 'Checking your TV' : p.info.displayName,
      lead: p == null ? null : 'Android ${p.info.android}. Here is what this app can do on it.',
      actions: ButtonRow(
        leading: AppButton.secondary(label: 'Back', icon: AppIcons.arrowLeft, onPressed: c.backToFind),
        children: [
          AppButton(
            label: c.preparingReview ? 'Counting what is on the TV' : 'Continue',
            icon: c.preparingReview ? null : AppIcons.arrowRight,
            onPressed: c.canContinueFromModel && !c.preparingReview && !ReconnectNotice.holds(c) ? c.goReview : null,
          ),
        ],
      ),
      children: [
        ReconnectNotice(c: c),
        if (p == null && c.checkError == null)
          Row(
            children: [
              const Spinner(),
              const SizedBox(width: Space.m),
              Text('Reading the model and what is on screen', style: Type.body),
            ],
          ),
        if (c.checkError != null) MarkLine(mark: const Mark.problem(), title: c.checkError!),
        if (p != null) ...[
          if (c.checkingChanges.isNotEmpty)
            MarkLine(
              mark: const Mark.info(),
              title: 'Changed since last time',
              detail: changesInWords(c.checkingChanges, p.info, c.current?.info).join(' '),
            ),
          for (final cap in p.capabilities)
            MarkLine(
              mark: switch (cap.support) {
                Support.yes => const Mark.done(),
                Support.limited => const Mark.info(),
                Support.no => const Mark.problem(),
              },
              title: cap.title,
              detail: cap.detail,
            ),
          const SizedBox(height: Space.l),
          GlassCard(
            child: Row(
              children: [
                Icon(block == null ? AppIcons.shield : AppIcons.play, color: Palette.white, size: 22),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(block == null ? 'Nothing is playing' : 'Waiting for the TV to be free', style: Type.label),
                      const SizedBox(height: 2),
                      Text(
                        block ?? 'Checked again right before every change, so nothing you watch is interrupted.',
                        style: Type.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (block != null) ...[
                  const SizedBox(width: Space.m),
                  AppButton.secondary(label: 'Check again', onPressed: c.checking ? null : c.recheckPlayback),
                ],
              ],
            ),
          ),
          if (c.env.launcherApk == null) ...[
            const SizedBox(height: Space.m),
            const MarkLine(
              mark: Mark.info(),
              title: 'This build of TV Setup has no launcher in it, so it can\'t set up a TV.',
            ),
          ],
        ],
      ],
    );
  }
}
