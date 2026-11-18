// On Model check and Review changes: the connection to the TV went and is being opened again, or that failed and the
// step stays with Try again. Nothing on the TV has changed at either step, so nothing needs undoing.
import 'package:flutter/widgets.dart';

import '../../ui/buttons.dart';
import '../../ui/icons.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';

class ReconnectNotice extends StatelessWidget {
  const ReconnectNotice({super.key, required this.c});
  final SetupController c;

  /// Whether the step's main button should wait.
  static bool holds(SetupController c) => c.reconnecting || c.reconnectError != null;

  @override
  Widget build(BuildContext context) {
    if (c.reconnectNeedsAllow) {
      return const Padding(
        padding: EdgeInsets.only(bottom: Space.m),
        child: MarkLine(
          mark: Spinner(),
          title: 'Press Allow on the TV to connect again',
          detail: 'Tick Always allow from this computer, so the TV doesn\'t ask again.',
        ),
      );
    }
    if (c.reconnecting) {
      return const Padding(
        padding: EdgeInsets.only(bottom: Space.m),
        child: MarkLine(mark: Spinner(), title: 'Connecting to the TV again'),
      );
    }
    final error = c.reconnectError;
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MarkLine(mark: const Mark.problem(), title: error, detail: 'Nothing on the TV has changed.'),
          const SizedBox(height: Space.s),
          AppButton.secondary(label: 'Try again', icon: AppIcons.refresh, onPressed: c.reconnectIfLost),
        ],
      ),
    );
  }
}
