import '../../core/host_services.dart';

import 'package:flutter/material.dart' show SelectableText;
import 'package:flutter/widgets.dart';

import '../../core/adb/tv_link.dart';
import '../../ui/buttons.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';

class AllowStep extends StatelessWidget {
  const AllowStep({super.key, required this.c});
  final SetupController c;

  @override
  Widget build(BuildContext context) {
    final s = c.linkState;
    final failed = s == LinkState.refused || s == LinkState.timedOut || s == LinkState.unreachable;
    // Back while the TV is asking only asks first (SetupController.confirmingStop); the wait carries on meanwhile.
    final asking = c.confirmingStop && (s == LinkState.connecting || s == LinkState.awaitingAllow);
    return StepCard(
      title: switch (s) {
        LinkState.refused => 'The TV said no',
        LinkState.timedOut => 'No answer from the TV',
        LinkState.unreachable => 'Can\'t reach the TV',
        _ => 'Press Allow on your TV',
      },
      lead: switch (s) {
        LinkState.refused => 'Allow was not chosen on the TV, or the question was closed.',
        LinkState.timedOut => 'Nobody pressed Allow within three minutes.',
        LinkState.unreachable =>
          'Nothing answered at ${c.target?.address}. Check the TV is on, on the same Wi-Fi, and that debugging is on.',
        _ => 'Your TV is asking "Allow USB debugging?". Tick Always allow from this computer, then choose Allow.',
      },
      actions: asking
          ? ButtonRow(
              leading: AppButton.secondary(label: 'Stop waiting', icon: AppIcons.arrowLeft, onPressed: c.stopWaiting),
              children: [AppButton(label: 'Keep waiting', onPressed: c.keepWaiting)],
            )
          : ButtonRow(
              leading: AppButton.secondary(label: 'Back', icon: AppIcons.arrowLeft, onPressed: c.backFromAllow),
              children: [
                if (failed) AppButton(label: 'Ask again', icon: AppIcons.refresh, onPressed: c.askAgain),
                if (s == LinkState.awaitingAllow)
                  // One question at a time: a second connection now would only queue behind this one.
                  const AppButton.secondary(label: 'Ask again', icon: AppIcons.refresh, onPressed: null),
              ],
            ),
      children: [
        GlassCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(AppIcons.key, color: Palette.white, size: 22),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('The TV shows $thisDevice\'s key', style: Type.label),
                    const SizedBox(height: Space.xs),
                    SelectableText(c.fingerprint ?? '', style: Type.mono),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.l),
        if (asking) ...[
          const MarkLine(
            mark: Mark.problem(),
            title: 'Stop waiting for Allow?',
            detail:
                'Going back ends this connection, so Allow on the TV would no longer work and the TV would have to '
                'ask again. The wait carries on until you choose.',
          ),
          const SizedBox(height: Space.l),
        ],
        switch (s) {
          LinkState.connecting => const _Status(spinner: true, text: 'Connecting to the TV'),
          LinkState.awaitingAllow => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Status(
                spinner: true,
                text: 'Waiting for Allow. This stays open for three minutes, so take your time.',
              ),
              // Only after Ask again: an older question can still be up on the TV and hide this one.
              if (c.allowAsks > 1) ...const [
                SizedBox(height: Space.m),
                MarkLine(
                  mark: Mark.info(),
                  title: 'The TV is already asking',
                  detail:
                      'If you don\'t see a popup, press Back on the TV remote to clear any old one, '
                      'then tap Ask again.',
                ),
              ],
            ],
          ),
          LinkState.connected => const _Status(spinner: false, text: 'Allowed. Reading the TV\'s details.'),
          _ => MarkLine(
            mark: const Mark.info(),
            title: 'Ask again opens one new question on the TV',
            detail: 'Close any old question on the TV first, so Allow answers the new one.',
          ),
        },
      ],
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.spinner, required this.text});
  final bool spinner;
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      children: [
        SizedBox(width: 22, child: Center(child: spinner ? const Spinner() : const Mark.done())),
        const SizedBox(width: Space.m),
        Expanded(child: Text(text, style: Type.body)),
      ],
    ),
  );
}
