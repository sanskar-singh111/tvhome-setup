// "Check for updates": asks GitHub once, when it's opened, and says what it found (core/update_check.dart). A newer
// version's page opens in the browser; nothing is downloaded or installed from here.
import 'package:flutter/widgets.dart';

import '../core/update_check.dart';
import '../platform/open_link.dart';
import '../setup/setup_controller.dart';
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/tokens.dart';

Future<void> showUpdateCheck(BuildContext context, SetupEnvironment env) =>
    showGlassDialog<void>(context, builder: (_) => UpdateDialog(env: env));

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.env, this.open = openLink});
  final SetupEnvironment env;
  final Future<bool> Function(Uri) open;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  UpdateFound? _found;
  String? _problem;
  bool _notOpened = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    setState(() => _problem = null);
    try {
      final f = await UpdateCheck.run(widget.env.appVersion, get: widget.env.updates);
      if (mounted) setState(() => _found = f);
    } on UpdateProblem catch (e) {
      if (mounted) setState(() => _problem = e.message);
    }
  }

  Future<void> _open(Uri page) async {
    final ok = await widget.open(page);
    if (!mounted) return;
    ok ? Navigator.of(context).pop() : setState(() => _notOpened = true);
  }

  @override
  Widget build(BuildContext context) {
    final mine = widget.env.appVersion, version = _found?.version, page = _found?.page;
    void close() => Navigator.of(context).pop();
    return GlassDialog(
      title: version != null
          ? 'Version $version is out'
          : _found != null
          ? 'You have the latest version'
          : 'Check for updates',
      body: Semantics(
        liveRegion: true,
        child: _problem != null
            ? MarkLine(mark: const Mark.problem(), title: _problem!)
            : _found == null
            ? Row(
                children: [
                  const Spinner(),
                  const SizedBox(width: Space.m),
                  Expanded(child: Text('Asking GitHub for the latest version', style: Type.body)),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    version == null
                        ? 'This is TV Setup $mine, the newest there is.'
                        : 'You have $mine. The new version\'s page says what\'s new and has the downloads. It opens in '
                              'your browser.',
                  ),
                  if (_notOpened) ...[
                    const SizedBox(height: Space.m),
                    MarkLine(
                      mark: const Mark.problem(),
                      title: 'Your browser didn\'t open',
                      detail: 'The page is ${page!.host}${page.path}',
                    ),
                  ],
                ],
              ),
      ),
      actions: [
        if (version != null || _problem != null)
          AppButton.secondary(label: 'Close', onPressed: close)
        else
          AppButton(label: 'Close', autofocus: true, onPressed: close),
        if (page != null) AppButton(label: 'Open its page', autofocus: true, onPressed: () => _open(page)),
        if (_problem != null) AppButton(label: 'Try again', autofocus: true, onPressed: _ask),
      ],
    );
  }
}
