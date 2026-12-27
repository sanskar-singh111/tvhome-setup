// The editor on a saved TV while it connects in the background: the status badge, the few times it interrupts
// (Allow is needed, the TV can't be found, the TV has changed), and "Update the TV's launcher".
import 'package:flutter/widgets.dart';

import '../core/device_profile.dart';
import '../setup/setup_controller.dart';
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/glass.dart';
import '../ui/tokens.dart';
import 'editor_back.dart';
import 'editor_controller.dart';

/// The badge's dot: green when the TV is connected, amber while it's on its way or needs something first, grey when it
/// isn't connected.
enum TvDot {
  on(Palette.dotOn),
  waiting(Palette.dotWaiting),
  off(Palette.dotOff);

  const TvDot(this.color);
  final Color color;
}

/// Where the TV stands, for the status badge. [act] is set when the person can do something about it: tapping the badge
/// then says what.
({TvDot dot, String text, String? act}) tvStatus(SetupController c) {
  if (c.demo) return (dot: TvDot.off, text: 'No TV connected', act: null);
  if (c.connected) {
    return c.tvChanges.isEmpty
        ? (dot: TvDot.on, text: 'Connected', act: null)
        : (dot: TvDot.waiting, text: 'TV has changed', act: 'TV has changed');
  }
  if (c.reconnectNeedsAllow) return (dot: TvDot.waiting, text: 'Press Allow on your TV', act: null);
  return switch (c.savedLink) {
    SavedLink.looking => (dot: TvDot.waiting, text: 'Looking for it', act: null),
    SavedLink.connecting when c.reconnecting => (
      dot: TvDot.waiting,
      text: c.savedReady > 0 ? 'Connecting again' : 'Connecting',
      act: null,
    ),
    SavedLink.needsAllow => (dot: TvDot.waiting, text: 'Allow is needed', act: 'Allow is needed'),
    SavedLink.notFound || SavedLink.otherTv => (dot: TvDot.off, text: 'TV not found', act: 'TV not found'),
    SavedLink.noPermission => (dot: TvDot.off, text: 'Not allowed to look', act: 'Not allowed to look'),
    _ when c.reconnecting => (dot: TvDot.waiting, text: 'Connecting again', act: null),
    _ => (dot: TvDot.off, text: 'Not connected', act: null),
  };
}

/// The TV's name on a small dark piece of glass, with a dot for how it stands. It shows a status; it isn't a button and
/// has no pressed look. A tap still helps: it says what the TV needs, or goes to Your TVs. Screen readers get the
/// status in words.
class TvStatusBadge extends StatefulWidget {
  const TvStatusBadge({super.key, required this.e, this.lines = 1});
  final EditorController e;

  /// How many lines a long name may take: two in the desktop's narrow sidebar.
  final int lines;

  @override
  State<TvStatusBadge> createState() => _TvStatusBadgeState();
}

class _TvStatusBadgeState extends State<TvStatusBadge> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.e, c = e.setup, status = tvStatus(c);
    final VoidCallback? open = status.act != null
        ? () => showSavedTvDialog(context, e)
        : c.demo || c.saved.isEmpty
        ? null
        : () => goToYourTvs(context, e);
    final name = c.demo ? status.text : c.tvName;
    return Semantics(
      container: true,
      liveRegion: true,
      label: c.demo ? status.text : '$name, ${status.text}',
      hint: open == null
          ? null
          : status.act != null
          ? 'Says what to do'
          : 'Opens Your TVs',
      onTap: open,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: open != null,
        mouseCursor: open != null ? SystemMouseCursors.click : MouseCursor.defer,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => open?.call())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: open,
          // 44 px to hit, whatever the badge's own height.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Sizes.minTap),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              heightFactor: 1,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Sizes.badge / 2),
                  border: Border.all(color: _focused ? Palette.focusRing : const Color(0x00000000), width: 2),
                ),
                child: GlassChip(
                  radius: Sizes.badge / 2,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: Sizes.badge),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(color: status.dot.color, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: Space.s),
                          Flexible(
                            child: Text(
                              name,
                              style: Type.label,
                              maxLines: widget.lines,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows the dialogs a saved TV needs, over the editor, once each time they're needed.
class SavedTvWatcher extends StatefulWidget {
  const SavedTvWatcher({super.key, required this.e, required this.child});
  final EditorController e;
  final Widget child;

  @override
  State<SavedTvWatcher> createState() => _SavedTvWatcherState();
}

class _SavedTvWatcherState extends State<SavedTvWatcher> {
  SetupController get c => widget.e.setup;
  bool _open = false, _askSeen = false;
  int _changesSeen = 0;

  @override
  void initState() {
    super.initState();
    c.addListener(_look);
    _look();
  }

  @override
  void didUpdateWidget(SavedTvWatcher old) {
    super.didUpdateWidget(old);
    if (old.e.setup == c) return;
    old.e.setup.removeListener(_look);
    c.addListener(_look);
    _askSeen = false;
    _changesSeen = 0;
    _look();
  }

  @override
  void dispose() {
    c.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (c.savedLink != SavedLink.askingAllow) _askSeen = false;
    if (_open || !c.editing || !c.fromSaved) return;
    final asking = c.savedLink == SavedLink.askingAllow && !_askSeen;
    final stopped = c.savedLink.stopped && c.tellWhenStopped;
    final changed = c.tvChanges.isNotEmpty && _changesSeen != c.savedReady;
    if (!asking && !stopped && !changed) return;
    _askSeen = asking;
    c.tellWhenStopped = c.tellWhenStopped && !stopped;
    if (changed) _changesSeen = c.savedReady;
    _open = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) await showSavedTvDialog(context, widget.e);
      _open = false;
      if (mounted) _look();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> showSavedTvDialog(BuildContext context, EditorController e) =>
    showGlassDialog<void>(context, builder: (_) => SavedTvDialog(e: e));

/// What's needed for the saved TV now, and what to do about it. Goes away by itself once it's settled.
class SavedTvDialog extends StatefulWidget {
  const SavedTvDialog({super.key, required this.e});
  final EditorController e;

  @override
  State<SavedTvDialog> createState() => _SavedTvDialogState();
}

class _SavedTvDialogState extends State<SavedTvDialog> {
  SetupController get c => widget.e.setup;

  /// What it last had something to say about, kept while it fades out.
  late ({String title, String body, List<Widget> Function(VoidCallback close) actions}) _says = _now()!;

  @override
  void initState() {
    super.initState();
    _from.addListener(_changed);
  }

  @override
  void dispose() {
    _from.removeListener(_changed);
    super.dispose();
  }

  /// The TV's state, and whether the editor behind has something to go on with.
  late final _from = Listenable.merge([c, widget.e.loadState]);

  void _changed() {
    if (!mounted) return;
    final now = _now();
    if (now != null) return setState(() => _says = now);
    _close();
  }

  void _close() {
    _from.removeListener(_changed);
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    route.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(route);
  }

  ({String title, String body, List<Widget> Function(VoidCallback close) actions})? _now() {
    final name = c.tvName;
    // Behind the dialog there may be nothing to go on with yet.
    final stay = widget.e.tvLoad == TvLoad.saved || widget.e.tvLoad == TvLoad.ready ? 'Keep editing' : 'Close';
    List<Widget> retry(VoidCallback close, String label) => [
      AppButton.secondary(label: stay, onPressed: close),
      AppButton(
        label: label,
        autofocus: true,
        onPressed: () {
          close();
          c.connectSaved(tell: true);
        },
      ),
    ];
    if (c.connected && c.tvChanges.isNotEmpty) {
      final info = c.profile!.info, was = c.current?.info;
      return (
        title: 'Your TV has changed',
        body: [
          ...changesInWords(c.tvChanges, info, was),
          'TV Setup checks the TV again before it puts anything on it: Model check, then Review changes.',
          if (widget.e.unsent) 'The changes you made here that aren\'t on the TV yet are lost.',
        ].join(' '),
        actions: (close) => [
          AppButton.secondary(label: 'Later', onPressed: close),
          AppButton(
            label: 'Check the TV',
            autofocus: true,
            onPressed: () {
              close();
              c.checkChangedTv();
            },
          ),
        ],
      );
    }
    return switch (c.savedLink) {
      SavedLink.askingAllow => (
        title: 'Press Allow on your TV',
        body:
            '$name asks whether to allow this device. Tick Always allow from this computer, then choose Allow. If '
            'another TV shows the question, choose Cancel there.',
        actions: (close) => [AppButton(label: stay, autofocus: true, onPressed: close)],
      ),
      SavedLink.needsAllow => (
        title: 'Allow wasn\'t pressed',
        body: '$name doesn\'t let this device in until someone presses Allow on it. Ask again when you\'re at the TV.',
        actions: (close) => retry(close, 'Ask again'),
      ),
      SavedLink.otherTv => (
        title: 'That was another TV',
        body:
            'The TV where Allow was pressed isn\'t $name, so TV Setup let go of it. Nothing on it changed. Check that '
            '$name is on and on the same Wi-Fi.',
        actions: (close) => retry(close, 'Try again'),
      ),
      SavedLink.notFound => (
        title: '$name wasn\'t found',
        body:
            'Check that it\'s on, on the same Wi-Fi as this device, and that debugging is still on in its settings. '
            'What you change here goes on the TV once it\'s connected. If the TV was reset, set it up again.',
        actions: (close) => retry(close, 'Try again'),
      ),
      SavedLink.noPermission => (
        title: 'TV Setup can\'t look on your network',
        body: 'It needs the Nearby devices permission to reach your TV. Allow it in Settings, then try again.',
        actions: (close) => retry(close, 'Try again'),
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => GlassDialog(
    title: _says.title,
    width: 520,
    body: Text(_says.body, style: Type.body),
    actions: _says.actions(_close),
  );
}

/// "Its firmware was updated.", for each change.
List<String> changesInWords(List<TvChange> changes, DeviceInfo now, DeviceInfo? was) => [
  for (final c in changes)
    switch (c) {
      TvChange.firmware => 'Its firmware was updated.',
      TvChange.launcher when now.installedLauncherVersion == null => 'The launcher isn\'t on it any more.',
      TvChange.launcher =>
        'Its launcher is version ${now.installedLauncherVersion} now'
            '${was?.installedLauncherVersion == null ? '' : ', and was ${was!.installedLauncherVersion}'}.',
      TvChange.home => 'Home opens another app now.',
    },
];

/// Your TVs, from the editor: asks first when changes here aren't on the TV yet.
Future<void> goToYourTvs(BuildContext context, EditorController e) async {
  if (!e.setup.demo && e.unsent && !await confirmLeaveEditor(context, e)) return;
  e.setup.log.add('editor: to Your TVs');
  e.setup.showPicker();
}

// ---- Update the TV's launcher ----

Future<void> showLauncherUpdate(BuildContext context, SetupController c) =>
    showGlassDialog<void>(context, builder: (_) => LauncherUpdateDialog(c: c));

class LauncherUpdateDialog extends StatefulWidget {
  const LauncherUpdateDialog({super.key, required this.c});
  final SetupController c;

  @override
  State<LauncherUpdateDialog> createState() => _LauncherUpdateDialogState();
}

class _LauncherUpdateDialogState extends State<LauncherUpdateDialog> {
  SetupController get c => widget.c;
  late final String? _from = c.profile?.info.installedLauncherVersion;
  String? _error;
  bool _done = false;

  Future<void> _update() async {
    setState(() => _error = null);
    final error = await c.updateLauncher();
    if (!mounted) return;
    setState(() {
      _error = error;
      _done = error == null;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final to = c.env.launcher.versionName, busy = c.updatingLauncher;
      if (_done) {
        return GlassDialog(
          title: 'The TV\'s launcher is updated',
          body: Text('Version $to is on the TV, with your theme as it was.', style: Type.body),
          actions: [AppButton(label: 'Close', autofocus: true, onPressed: () => Navigator.of(context).pop())],
        );
      }
      return GlassDialog(
        title: 'Update the TV\'s launcher?',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('From version $_from to $to.', style: Type.body),
            const SizedBox(height: Space.s),
            MarkLine(
              mark: busy ? const Spinner() : const Mark.waiting(),
              title: 'Only when nothing is playing',
              detail: 'It\'s checked right before. Home closes and opens again once.',
            ),
            const MarkLine(mark: Mark.waiting(), title: 'Your theme stays as it is'),
            const MarkLine(
              mark: Mark.waiting(),
              title: 'Undo everything works as before',
              detail: 'The copy of how the TV was before setup is kept.',
            ),
            if (_error != null) MarkLine(mark: const Mark.problem(), title: _error!),
          ],
        ),
        actions: [
          AppButton.secondary(
            label: 'Cancel',
            autofocus: true,
            onPressed: busy ? null : () => Navigator.of(context).pop(),
          ),
          AppButton(label: busy ? 'Updating' : 'Update', onPressed: busy ? null : _update),
        ],
      );
    },
  );
}
