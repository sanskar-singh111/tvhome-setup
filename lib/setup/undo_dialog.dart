// Undo everything: a dialog over the blurred, dimmed page. It lists exactly what will be put back, then does it.
import 'package:flutter/widgets.dart';

import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/tokens.dart';
import 'setup_controller.dart';
import 'step_card.dart';

Future<void> showUndoDialog(BuildContext context, SetupController c) =>
    showGlassDialog<void>(context, builder: (_) => _UndoDialog(c: c));

class _UndoDialog extends StatefulWidget {
  const _UndoDialog({required this.c});
  final SetupController c;

  @override
  State<_UndoDialog> createState() => _UndoDialogState();
}

class _UndoDialogState extends State<_UndoDialog> {
  bool _removeLauncher = true;
  List<String>? _plan;
  bool _canRemove = false;
  String? _error;
  bool _done = false, _leaveColours = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await widget.c.undoPlan(removeLauncher: _removeLauncher);
      if (mounted) {
        setState(() {
          _plan = p.lines;
          _canRemove = p.canRemove;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _plan = const []);
    }
  }

  Future<void> _undo() async {
    setState(() => _error = null);
    final error = await widget.c.undoEverything(removeLauncher: _removeLauncher, leaveOtherColours: _leaveColours);
    if (!mounted) return;
    setState(() {
      _error = error;
      _done = error == null;
    });
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: widget.c, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final c = widget.c;
    if (_done) {
      return GlassDialog(
        title: 'Your TV is back as it was',
        body: Text(
          'Its own Home screen is back. Turn off ${c.debuggingToTurnOff} in Developer options on the TV.',
          style: Type.body,
        ),
        actions: [AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop(), autofocus: true)],
      );
    }
    final plan = _plan;
    return GlassDialog(
      title: 'Undo everything?',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (plan == null)
            const Spinner()
          else if (plan.isEmpty)
            Text('No backup was found for this TV, so there is nothing to put back.', style: Type.body)
          else ...[
            for (final line in plan) MarkLine(mark: const Mark.waiting(), title: line),
            if (_canRemove) ...[
              const SizedBox(height: Space.s),
              GlassCheck(
                value: _removeLauncher,
                label: 'Also remove the launcher',
                onChanged: (v) {
                  setState(() => _removeLauncher = v);
                  _load();
                },
              ),
            ],
          ],
          if (_error != null) ...[
            const SizedBox(height: Space.s),
            MarkLine(mark: const Mark.problem(), title: _error!),
            if (c.coloursElsewhere)
              GlassCheck(
                value: _leaveColours,
                label: 'Undo the rest anyway. That picture mode stays warm until you connect again and put it back.',
                onChanged: (v) => setState(() => _leaveColours = v),
              ),
          ],
        ],
      ),
      actions: [
        AppButton.secondary(
          label: 'Cancel',
          onPressed: c.undoing ? null : () => Navigator.of(context).pop(),
          autofocus: true,
        ),
        AppButton.danger(
          label: c.undoing ? 'Putting it back' : 'Undo everything',
          onPressed: c.undoing || plan == null || plan.isEmpty ? null : _undo,
        ),
      ],
    );
  }
}
