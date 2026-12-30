// Night light's colours were left on the TV, and the launcher that would put them back was removed, switched off or
// stopped working: shown once per connection, over setup or the editor, with an offer to put them back from here. Only
// the picture mode the TV is showing can be put back, so when it's another one that's warm, it says how to show it.
import 'package:flutter/widgets.dart';

import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/tokens.dart';
import 'setup_controller.dart';
import 'step_card.dart';

Future<void> showWarmDialog(BuildContext context, SetupController c) =>
    showGlassDialog<void>(context, builder: (_) => _WarmDialog(c: c));

class _WarmDialog extends StatefulWidget {
  const _WarmDialog({required this.c});
  final SetupController c;

  @override
  State<_WarmDialog> createState() => _WarmDialogState();
}

class _WarmDialogState extends State<_WarmDialog> {
  late ({bool here, bool gone}) _left = widget.c.warmLeft!;
  String? _error;
  bool _done = false, _oneDone = false;

  Future<void> _run(Future<String?> Function() what, {required bool putBack}) async {
    setState(() => _error = null);
    final error = await what();
    if (!mounted) return;
    final now = widget.c.warmLeft;
    setState(() {
      _error = error;
      if (error != null) return;
      _oneDone |= putBack;
      if (now == null) {
        _done = true;
      } else {
        _left = now;
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.c,
    builder: (context, _) {
      final c = widget.c, busy = c.fixingColours;
      void close() => Navigator.of(context).pop();
      if (_done) {
        return GlassDialog(
          title: 'The TV\'s colours are back',
          body: Text('Each picture mode is as it was before Night light.', style: Type.body),
          actions: [AppButton(label: 'Close', onPressed: close, autofocus: true)],
        );
      }
      final why = _left.gone
          ? 'Night light was on when the launcher was removed or switched off, so nothing put the TV\'s colours back.'
          : 'Night light\'s colours are still on the TV, and the launcher isn\'t putting them back.';
      return GlassDialog(
        title: _left.here ? 'The TV\'s picture is still warm' : 'Another picture mode is still warm',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _oneDone && !_left.here ? 'What the TV is showing now has its own colours back.' : why,
              style: Type.body,
            ),
            const SizedBox(height: Space.s),
            if (_left.here)
              MarkLine(
                mark: busy ? const Spinner() : const Mark.waiting(),
                title: 'Put back exactly what was noted before Night light',
                detail:
                    'It takes a few seconds, and the picture changes once or twice. Nothing else on the TV changes.',
              )
            else
              MarkLine(
                mark: busy ? const Spinner() : const Mark.info(),
                title: 'The TV isn\'t using that picture mode now',
                detail: 'It\'s often the one for video. Play a video on the TV, then choose Look again while it plays.',
              ),
            if (_error != null) MarkLine(mark: const Mark.problem(), title: _error!),
          ],
        ),
        actions: [
          AppButton.secondary(label: 'Not now', onPressed: busy ? null : close),
          _left.here
              ? AppButton(
                  label: busy ? 'Putting them back' : 'Put the colours back',
                  onPressed: busy ? null : () => _run(c.putColoursBack, putBack: true),
                )
              : AppButton(
                  label: busy ? 'Looking' : 'Look again',
                  onPressed: busy ? null : () => _run(c.lookAgainForColours, putBack: false),
                ),
        ],
      );
    },
  );
}
