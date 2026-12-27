// Android's Back (the button, or the edge swipe) in the editor. It never closes the app from here: it goes back one
// step at a time. First it closes the phone's sheet when it's open, then it goes back to the previous page (the Dock
// and Wallpaper pages go back to Theme), and on the editor's top level it asks "Leave the editor?". Leaving goes to
// the screen the editor was opened from: Your TV is ready, Your TVs for a saved TV, or Find TV when looking around
// without a TV.
import 'package:flutter/widgets.dart';

import '../ui/buttons.dart';
import '../ui/dialog.dart';
import 'editor_controller.dart';

class EditorBack extends StatefulWidget {
  const EditorBack({super.key, required this.e, required this.child, this.closeSheet});
  final EditorController e;
  final Widget child;

  /// Closes the phone's sheet if it's open; true when it did.
  final bool Function()? closeSheet;

  @override
  State<EditorBack> createState() => _EditorBackState();
}

class _EditorBackState extends State<EditorBack> {
  bool _asking = false;

  Future<void> _back() async {
    final e = widget.e;
    if (e.monitorOpen) {
      e.closeMonitor();
      e.setup.log.mark('back: closed TV Monitor');
      return;
    }
    if (widget.closeSheet?.call() ?? false) {
      e.setup.log.mark('back: closed the sheet');
      return;
    }
    if (e.backAPage()) {
      e.setup.log.mark('back: to the ${e.page.name} page');
      return;
    }
    if (_asking) return;
    _asking = true;
    final leave = await confirmLeaveEditor(context, e);
    _asking = false;
    if (!leave) return;
    e.setup.log.add('editor: left by Back');
    e.setup.closeEditor();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: widget.child,
  );
}

/// "Leave the editor?": true for Leave. Closing the dialog (Back again, or a tap outside) means stay.
Future<bool> confirmLeaveEditor(BuildContext context, EditorController e) async {
  final c = e.setup;
  final String body;
  if (c.demo) {
    body = 'You go back to ${c.leavesToPicker ? 'Your TVs' : 'Find TV'}. Nothing changes on any TV.';
  } else if (e.unsent && !c.keepingUnread && const {TvLoad.none, TvLoad.saved, TvLoad.ready}.contains(e.tvLoad)) {
    body = 'Your TV keeps what it shows now. The changes here that aren\'t on the TV yet are lost.';
  } else {
    body =
        'Your TV keeps what it shows now. You can open the editor again from ${c.leavesToPicker ? 'Your TVs' : 'Your TV is ready'}.';
  }
  final leave = await showGlassDialog<bool>(
    context,
    builder: (context) => GlassDialog(
      title: 'Leave the editor?',
      body: Text(body),
      actions: [
        AppButton.secondary(label: 'Stay', autofocus: true, onPressed: () => Navigator.of(context).pop(false)),
        AppButton(label: 'Leave', onPressed: () => Navigator.of(context).pop(true)),
      ],
    ),
  );
  return leave ?? false;
}
