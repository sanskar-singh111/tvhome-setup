// TV Monitor: live numbers from the connected TV while this page is open and the app is in front. Read-only, apart
// from three actions behind a confirm (Stop and Clear cache for apps the person installed, Restart Home for this
// app's launcher), each held while anything plays or is paused. The TV's screen is shown only when asked, and only
// here: never saved or logged. A number this TV doesn't give hides its row and leaves one line saying so.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/playback_guard.dart';
import '../core/tv_monitor.dart';
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'editor_controller.dart';
import 'monitor_controller.dart';

/// The page, on a computer beside the sidebar and on a phone over the whole editor. It owns the readings: they start
/// when it opens and stop when it closes or the app leaves the front.
class MonitorView extends StatefulWidget {
  const MonitorView({super.key, required this.e, this.phone = false, this.monitor});
  final EditorController e;
  final bool phone;

  /// For tests: a controller made outside; the page then opens and closes it but doesn't dispose it.
  final MonitorController? monitor;

  @override
  State<MonitorView> createState() => _MonitorViewState();
}

class _MonitorViewState extends State<MonitorView> with WidgetsBindingObserver {
  late final MonitorController m;

  @override
  void initState() {
    super.initState();
    m = widget.monitor ?? MonitorController(setup: widget.e.setup, busy: () => widget.e.send == SendState.sending);
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    m.setForeground(state == null || state == AppLifecycleState.resumed);
    m.open();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => m.setForeground(state == AppLifecycleState.resumed);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    m.close();
    if (widget.monitor == null) m.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final body = _MonitorBody(m: m, e: widget.e);
        if (!widget.phone) {
          return Glass(
            padding: const EdgeInsets.fromLTRB(Space.xl, Space.xl, Space.xl, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(header: true, child: Text('TV Monitor', style: Type.heading)),
                const SizedBox(height: Space.xs),
                _StatusLine(m: m),
                const SizedBox(height: Space.l),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: Space.xl),
                    child: body,
                  ),
                ),
              ],
            ),
          );
        }
        final inset = MediaQuery.paddingOf(context).bottom;
        return Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: Sizes.minTap,
                child: Row(
                  children: [
                    AppButton.secondary(
                      label: 'Back to the editor',
                      icon: AppIcons.arrowLeft,
                      iconOnly: true,
                      onPressed: widget.e.closeMonitor,
                    ),
                    const SizedBox(width: Space.m),
                    Expanded(
                      child: Semantics(header: true, child: Text('TV Monitor', style: Type.titleCompact, maxLines: 1)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Space.m),
              Expanded(
                child: Glass(
                  padding: const EdgeInsets.fromLTRB(Space.l, Space.l, Space.l, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _StatusLine(m: m),
                      const SizedBox(height: Space.m),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.only(bottom: Space.l + inset),
                          child: body,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.m});
  final MonitorController m;

  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (m.status) {
      MonitorStatus.live => (AppIcons.wifi, 'Live, read every 3 seconds while this page is open.'),
      MonitorStatus.connecting || MonitorStatus.stopped => (AppIcons.refresh, 'Reading the TV…'),
      MonitorStatus.paused => (AppIcons.info, m.pausedBecause ?? 'Paused.'),
      MonitorStatus.lost => (AppIcons.warning, 'The TV isn\'t answering. Trying again shortly.'),
      MonitorStatus.noTv => (AppIcons.info, 'No TV connected. Connect a TV to see its numbers here.'),
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, color: Palette.white, size: 16),
          ),
          const SizedBox(width: Space.s),
          Expanded(child: Text(text, style: Type.bodySmall)),
        ],
      ),
    );
  }
}

class _MonitorBody extends StatelessWidget {
  const _MonitorBody({required this.m, required this.e});
  final MonitorController m;
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    final s = m.snapshot;
    if (s == null) return const SizedBox.shrink();
    final cards = <Widget>[
      _nowCard(context, s),
      _memoryCard(context, s),
      _systemCard(s),
      _storageNetworkCard(s),
      _homeCard(context, s),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final top = <Widget>[
          if (m.note != null) ...[_Line(m.note!, icon: m.acting ? AppIcons.refresh : AppIcons.check), const _Gap()],
        ];
        if (box.maxWidth < 720) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...top,
              for (final c in cards) ...[c, const _Gap()],
            ],
          );
        }
        // Two columns: what's happening and the apps on the left, the TV itself on the right.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...top,
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [cards[0], const _Gap(), cards[1]],
                  ),
                ),
                const SizedBox(width: Space.l),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [cards[2], const _Gap(), cards[3], const _Gap(), cards[4]],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  // ---- Now on the TV ----

  Widget _nowCard(BuildContext context, MonitorSnapshot s) {
    final front = s.front;
    return _Card(
      title: 'Now on the TV',
      children: [
        if (s.hidden.contains(MonitorPart.onScreen))
          const _Hidden('This TV doesn\'t say what\'s on screen.')
        else
          _Row(
            'On screen',
            front == null ? 'Reading…' : m.nameOf(front),
            actions: [if (front != null && m.canAct(front)) _stopButton(context, front)],
          ),
        if (s.hidden.contains(MonitorPart.playback))
          const _Hidden('This TV doesn\'t say whether anything is playing.')
        else
          _Row('Playing', _playingText(s.playback)),
        if (m.actionBlock case final why? when s.playback != null && m.status == MonitorStatus.live)
          _Line('Stop, Clear cache and Restart Home wait until nothing plays. $why'),
        const SizedBox(height: Space.s),
        if (s.hidden.contains(MonitorPart.screen))
          const _Hidden('This TV doesn\'t share a picture of its screen.')
        else ...[
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton.secondary(
              label: m.grabbing ? 'Reading the screen…' : 'Show the TV\'s screen',
              icon: AppIcons.preview,
              onPressed: m.grabbing || m.status != MonitorStatus.live ? null : () => _showScreen(context),
            ),
          ),
          const SizedBox(height: Space.xs),
          const _Line('Read once when you tap, shown here only, never saved. Protected videos show black.'),
        ],
      ],
    );
  }

  String _playingText(Playback? p) {
    if (p == null) return 'Reading…';
    if ((p.tvSessions ?? 0) > 0) return 'An input or Live TV is showing';
    final where = p.mediaPackage == null ? '' : ' in ${m.nameOf(p.mediaPackage!)}';
    return switch (p.media) {
      MediaKind.playing => 'Playing$where',
      MediaKind.paused => 'Paused$where',
      MediaKind.nothing => 'Nothing playing',
      null => 'Reading…',
    };
  }

  Future<void> _showScreen(BuildContext context) async {
    final png = await m.grabScreen();
    if (png == null || !context.mounted) return;
    await showGlassDialog<void>(
      context,
      builder: (context) => GlassDialog(
        title: 'The TV\'s screen',
        width: 760,
        body: _ScreenPicture(png: png),
        actions: [AppButton(label: 'Close', autofocus: true, onPressed: () => Navigator.of(context).pop())],
      ),
    );
  }

  // ---- Memory ----

  Widget _memoryCard(BuildContext context, MonitorSnapshot s) {
    final mem = s.memory;
    final apps = s.apps.take(5).toList();
    return _Card(
      title: 'Memory',
      children: [
        if (s.hidden.contains(MonitorPart.memory))
          const _Hidden('This TV doesn\'t share its memory.')
        else if (mem != null) ...[
          _Row('Memory', '${_size(mem.usedMB)} used of ${_size(mem.totalMB)}'),
          Meter(mem.usedMB / mem.totalMB),
          const SizedBox(height: Space.xs),
          _Row('Free', _size(mem.freeMB)),
          const _Line('Free counts cache Android can hand back.'),
        ],
        if (s.hidden.contains(MonitorPart.apps))
          const _Hidden('This TV doesn\'t list its apps\' memory.')
        else if (apps.isNotEmpty) ...[
          const SizedBox(height: Space.m),
          Text('Apps using the most', style: Type.label),
          const SizedBox(height: Space.xs),
          for (final a in apps)
            _Row(
              m.nameOf(a.package),
              _size(a.mb),
              actions: [
                if (m.canAct(a.package)) ...[
                  _stopButton(context, a.package),
                  if (m.canClearCache) _cacheButton(context, a.package),
                ],
              ],
            ),
          const _Line('Only apps you installed have buttons. The TV\'s own, Google\'s and Xiaomi\'s never do.'),
          if (s.hidden.contains(MonitorPart.cache))
            const _Hidden('Clearing an app\'s cache isn\'t possible on this TV.'),
        ],
      ],
    );
  }

  Widget _stopButton(BuildContext context, String package) => AppButton.secondary(
    label: 'Stop',
    onPressed: _enabled
        ? () => _confirm(
            context,
            title: 'Stop ${m.nameOf(package)}?',
            body:
                'It closes now and opens again the next time you choose it. TV Setup checks once more that nothing '
                'is playing or paused just before.',
            action: 'Stop',
            run: () => m.act(MonitorAction.stop, package: package),
          )
        : null,
  );

  Widget _cacheButton(BuildContext context, String package) => AppButton.secondary(
    label: 'Clear cache',
    onPressed: _enabled
        ? () => _confirm(
            context,
            title: 'Clear ${m.nameOf(package)}\'s cache?',
            body: m.snapshot?.cache == CacheWay.sharedFolder
                ? 'Its temporary files in shared storage are deleted. Sign-ins, settings and downloads stay. This '
                      'TV\'s Android lets TV Setup reach only that part of the cache.'
                : 'Its temporary files are deleted, as Settings does. Sign-ins, settings and downloads stay.',
            action: 'Clear cache',
            run: () => m.act(MonitorAction.clearCache, package: package),
          )
        : null,
  );

  bool get _enabled => !m.acting && m.actionBlock == null;

  Future<void> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String action,
    required Future<void> Function() run,
  }) async {
    final yes = await showGlassDialog<bool>(
      context,
      builder: (context) => GlassDialog(
        title: title,
        body: Text(body),
        actions: [
          AppButton.secondary(label: 'Cancel', autofocus: true, onPressed: () => Navigator.of(context).pop(false)),
          AppButton.danger(label: action, onPressed: () => Navigator.of(context).pop(true)),
        ],
      ),
    );
    if (yes == true) await run();
  }

  // ---- The TV ----

  Widget _systemCard(MonitorSnapshot s) {
    final p = e.setup.profile?.info;
    return _Card(
      title: 'The TV',
      children: [
        if (p != null) _Row('Model', p.displayName),
        if (p != null) _Row('Android', p.android),
        if (s.hidden.contains(MonitorPart.uptime))
          const _Hidden('This TV doesn\'t say how long it has been on.')
        else if (s.uptime != null)
          _Row('On for', _uptime(s.uptime!)),
        if (s.hidden.contains(MonitorPart.cpu))
          const _Hidden('This TV doesn\'t share how busy it is.')
        else
          _Row('Busy', s.cpu == null ? 'Reading…' : '${s.cpu!.round()} %'),
        if (s.hidden.contains(MonitorPart.temperature))
          const _Hidden('This TV doesn\'t share its temperature.')
        else if (s.temperature != null)
          _Row('Temperature', '${s.temperature!.round()} °C'),
        if (s.launcherKnown)
          _Row('Launcher', s.launcherVersion == null ? 'Not installed' : 'Version ${s.launcherVersion}'),
      ],
    );
  }

  Widget _storageNetworkCard(MonitorSnapshot s) {
    final free = s.diskFreeKB, total = s.diskTotalKB;
    return _Card(
      title: 'Storage and network',
      children: [
        if (s.hidden.contains(MonitorPart.storage))
          const _Hidden('This TV doesn\'t share its storage.')
        else if (free != null && total != null) ...[
          _Row('Storage', '${_size(free / 1024)} free of ${_size(total / 1024)}'),
          Meter((total - free) / total),
          const SizedBox(height: Space.xs),
        ],
        if (s.hidden.contains(MonitorPart.wifi))
          const _Hidden('This TV doesn\'t share its Wi-Fi signal.')
        else if (s.wired)
          const _Row('Connection', 'Network cable')
        else if (s.rssi != null)
          _Row('Wi-Fi signal', '${_signal(s.rssi!)}, ${s.rssi} dBm'),
        if (s.hidden.contains(MonitorPart.speed))
          const _Hidden('This TV doesn\'t share its network speed.')
        else ...[
          _Row('Download', s.downMbit == null ? 'Reading…' : _speed(s.downMbit!)),
          _Row('Upload', s.upMbit == null ? 'Reading…' : _speed(s.upMbit!)),
          const _Line('Upload includes these readings, a few KB every 3 seconds.'),
        ],
      ],
    );
  }

  Widget _homeCard(BuildContext context, MonitorSnapshot s) {
    if (s.home != m.launcher.package) return const SizedBox.shrink();
    final why = m.restartHomeBlock ?? m.actionBlock;
    return _Card(
      title: 'Home',
      children: [
        const _Line('If Home looks stuck, restart it. Your theme and apps stay as they are.'),
        const SizedBox(height: Space.s),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton.secondary(
            label: 'Restart Home',
            icon: AppIcons.refresh,
            onPressed: why == null && !m.acting
                ? () => _confirm(
                    context,
                    title: 'Restart Home?',
                    body:
                        'Home closes and opens again, which takes a few seconds. The remote\'s Home key helper is '
                        'switched back on after.',
                    action: 'Restart Home',
                    run: () => m.act(MonitorAction.restartHome),
                  )
                : null,
          ),
        ),
        if (why != null) ...[const SizedBox(height: Space.xs), _Line(why)],
      ],
    );
  }

  // ---- Words ----

  static String _size(double mb) => mb >= 1024 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '${mb.round()} MB';

  static String _uptime(double seconds) {
    final mins = seconds ~/ 60, hours = mins ~/ 60, days = hours ~/ 24;
    if (days > 0) return '$days day${days == 1 ? '' : 's'}, ${hours % 24} h';
    if (hours > 0) return '$hours h ${mins % 60} min';
    return '$mins min';
  }

  static String _signal(int dbm) => dbm >= -55
      ? 'Excellent'
      : dbm >= -67
      ? 'Good'
      : dbm >= -75
      ? 'Fair'
      : 'Weak';

  static String _speed(double mbit) => mbit < 0.1 ? 'Under 0.1 Mbit/s' : '${mbit.toStringAsFixed(1)} Mbit/s';
}

class _Gap extends StatelessWidget {
  const _Gap();
  @override
  Widget build(BuildContext context) => const SizedBox(height: Space.l);
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => GlassCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text(title, style: Type.label)),
        const SizedBox(height: Space.s),
        ...children,
      ],
    ),
  );
}

/// A label and its value, with buttons after it; on a narrow card the buttons go under the line.
class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.actions = const []});
  final String label, value;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final line = Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text(label, style: Type.body, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: Space.m),
          Text(value, style: Type.mono, textAlign: TextAlign.end),
        ],
      ),
    );
    final buttons = [
      for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(width: Space.s), actions[i]],
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: LayoutBuilder(
        builder: (context, box) {
          if (actions.isEmpty) return line;
          if (box.maxWidth < 440) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                line,
                const SizedBox(height: Space.xs),
                Row(children: buttons),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: line),
              const SizedBox(width: Space.m),
              ...buttons,
            ],
          );
        },
      ),
    );
  }
}

/// A short line of explanation under a row, in the body's white (never grey on glass).
class _Line extends StatelessWidget {
  const _Line(this.text, {this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, color: Palette.white, size: 16),
          ),
          const SizedBox(width: Space.s),
        ],
        Expanded(child: Text(text, style: Type.bodySmall)),
      ],
    ),
  );
}

/// In place of a row this TV doesn't give: one line, no error.
class _Hidden extends StatelessWidget {
  const _Hidden(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => _Line(text, icon: AppIcons.info);
}

/// How full something is: a track with the used part filled from the left, white, amber above 80 % and red above 90 %.
/// The row above says the same in numbers, so the colour is never the only sign.
class Meter extends StatelessWidget {
  const Meter(this.used, {super.key});

  /// The used part, 0 to 1.
  final double used;

  static const fillKey = ValueKey('meter fill');
  static const _height = 8.0;

  static Color colorFor(double used) => used > 0.9
      ? Palette.meterRed
      : used > 0.8
      ? Palette.meterAmber
      : Palette.white;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(_height / 2);
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: SizedBox(
          height: _height,
          child: DecoratedBox(
            decoration: BoxDecoration(color: Palette.switchTrack, borderRadius: radius),
            child: FractionallySizedBox(
              key: fillKey,
              alignment: Alignment.centerLeft,
              widthFactor: used.clamp(0.0, 1.0),
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(color: colorFor(used), borderRadius: radius),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The TV's screen, decoded off the UI thread at no more than 1280 pixels across, kept only while the dialog is open
/// and let go when it closes. Not through Flutter's image cache, so no copy outlives the dialog.
class _ScreenPicture extends StatefulWidget {
  const _ScreenPicture({required this.png});
  final Uint8List png;
  @override
  State<_ScreenPicture> createState() => _ScreenPictureState();
}

class _ScreenPictureState extends State<_ScreenPicture> {
  ui.Image? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.png, targetWidth: 1280);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AspectRatio(
          aspectRatio: img == null ? 16 / 9 : img.width / img.height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Radii.button),
            child: img == null
                ? Center(child: Text(_failed ? 'The picture couldn\'t be shown.' : 'Opening…', style: Type.bodySmall))
                : Semantics(
                    image: true,
                    label: 'The TV\'s screen',
                    child: RawImage(image: img, fit: BoxFit.contain),
                  ),
          ),
        ),
        const SizedBox(height: Space.m),
        const Text('Shown here only. It isn\'t saved anywhere and goes when you close this.'),
      ],
    );
  }
}
