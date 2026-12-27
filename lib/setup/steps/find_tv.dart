import '../../core/host_services.dart';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/discovery.dart';
import '../../core/setup_journal.dart';
import '../../editor/privacy.dart';
import '../../ui/buttons.dart';
import '../../ui/field.dart';
import '../../ui/glass.dart';
import '../../ui/icons.dart';
import '../../ui/motion.dart';
import '../../ui/tokens.dart';
import '../setup_controller.dart';
import '../step_card.dart';
import '../../ui/profile_knobs.dart';

class FindTvStep extends StatefulWidget {
  const FindTvStep({super.key, required this.c});
  final SetupController c;

  @override
  State<FindTvStep> createState() => _FindTvStepState();
}

class _FindTvStepState extends State<FindTvStep> {
  final _address = TextEditingController();
  final _pairAddress = TextEditingController();
  final _code = TextEditingController();
  String? _typedError;
  bool _help = false;
  _Platform _platform = _Platform.googleTv;

  SetupController get c => widget.c;

  @override
  void initState() {
    super.initState();
    if (c.found.isEmpty && !c.scanning) WidgetsBinding.instance.addPostFrameCallback((_) => c.startScan());
    if (profiling && !touchProfiling) {
      // After the scan's spinner has stopped.
      Future<void>.delayed(const Duration(seconds: 8), () {
        ProfileRun.start('find tv', [
          ('full', () {}),
          ('no text shadows', () => Knobs.noShadows = true),
          ('no glass samples', () => Knobs.noGlass = true),
          ('wave base only', () => Knobs.waveBaseOnly = true),
          ('no wave', () => Knobs.noWave = true),
          ('wave only', () => Knobs.hideUi = true),
          (
            'empty',
            () {
              Knobs.hideUi = true;
              Knobs.noWave = true;
            },
          ),
          ('full again', () {}),
        ]);
      });
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _pairAddress.dispose();
    _code.dispose();
    super.dispose();
  }

  void _connectTyped() => setState(() => _typedError = c.connectTyped(_address.text));

  @override
  Widget build(BuildContext context) {
    if (c.pairingTarget != null) return _pairing(context);
    return StepCard(
      title: 'Find your TV',
      lead: 'Your TV and $thisDevice need to be on the same Wi-Fi, with debugging turned on in the TV\'s settings.',
      actions: ButtonRow(
        leading: AppButton.secondary(
          label: _help ? 'Hide the steps' : 'How to turn on debugging',
          icon: _help ? AppIcons.chevronUp : AppIcons.chevronDown,
          onPressed: () => setState(() => _help = !_help),
        ),
        children: [
          AppButton.secondary(label: 'Look again', icon: AppIcons.refresh, onPressed: c.scanning ? null : c.startScan),
        ],
      ),
      children: [
        if (c.unfinished != null) ...[_unfinished(c.unfinished!), const SizedBox(height: Space.l)],
        if (c.findError != null) ...[
          MarkLine(mark: const Mark.problem(), title: c.findError!),
          const SizedBox(height: Space.s),
        ],
        _foundList(),
        const SizedBox(height: Space.l),
        Text('Or type the address shown in the TV\'s network settings', style: Type.label),
        const SizedBox(height: Space.s),
        Row(
          children: [
            Expanded(
              child: GlassField(
                controller: _address,
                hint: 'e.g. 192.168.1.50',
                onSubmitted: (_) => _connectTyped(),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.:]'))],
                semanticLabel: 'TV address',
              ),
            ),
            const SizedBox(width: Space.m),
            AppButton(label: 'Connect', onPressed: _connectTyped),
          ],
        ),
        if (_typedError != null) ...[
          const SizedBox(height: Space.s),
          MarkLine(mark: const Mark.problem(), title: _typedError!),
        ],
        const SizedBox(height: Space.m),
        Wrap(
          spacing: Space.l,
          children: [
            if (!c.saved.isEmpty) TextLink(label: 'Your TVs', onPressed: c.showPicker),
            TextLink(label: 'Look around without a TV', onPressed: c.openDemo),
            TextLink(label: 'Privacy', onPressed: () => showPrivacy(context)),
          ],
        ),
        _HelpSection(open: _help, platform: _platform, onPlatform: (p) => setState(() => _platform = p)),
      ],
    );
  }

  Widget _foundList() {
    final rows = <Widget>[
      for (final t in c.found)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: ChoiceCard(
            onTap: t.debuggingOn ? () => c.choose(t) : null,
            semanticLabel: '${t.name} at ${t.host}',
            padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: 14),
            child: Row(
              children: [
                const Icon(AppIcons.tv, color: Palette.white, size: 22),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.name, style: Type.label),
                      const SizedBox(height: 2),
                      Text(_status(t), style: Type.bodySmall),
                    ],
                  ),
                ),
                if (t.debuggingOn) const Icon(AppIcons.arrowRight, color: Palette.white, size: 20),
              ],
            ),
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...rows,
        if (c.scanning)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s),
            child: Row(
              children: [
                const Spinner(),
                const SizedBox(width: Space.m),
                Text('Looking on your network', style: Type.body),
              ],
            ),
          )
        else if (c.found.isEmpty)
          const MarkLine(
            mark: Mark.info(),
            title: 'No TV found yet',
            detail: 'Turn on debugging on the TV, then choose Look again. Typing the address below also works.',
          ),
      ],
    );
  }

  /// A setup on this device that was cut off: the TV it was on, where it stopped, and the way back to it.
  Widget _unfinished(UnfinishedSetup u) {
    final at = u.stoppedAt;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MarkLine(
            mark: const Mark.problem(),
            title: 'Setup on ${u.name} didn\'t finish',
            // Where it stopped, never a promise about the TV: an earlier run may have changed it already.
            detail: at == null
                ? 'Every step was done, but the app closed before the end. Connect again to check it.'
                : 'It stopped at "${at.title}". Connect again to finish setup, or to undo everything.',
          ),
          const SizedBox(height: Space.m),
          ButtonRow(
            leading: AppButton.secondary(label: 'Forget it', onPressed: c.forgetUnfinished),
            children: [AppButton(label: 'Connect again', icon: AppIcons.wifi, onPressed: c.resumeUnfinished)],
          ),
        ],
      ),
    );
  }

  String _status(FoundTv t) => switch (t.by) {
    FoundBy.networkDebugging || FoundBy.typed => '${t.host}, ready to connect',
    FoundBy.wirelessDebugging => '${t.host}, needs a pairing code the first time',
    FoundBy.remoteService => '${t.host}, debugging is off. Turn it on, then look again.',
  };

  Widget _pairing(BuildContext context) {
    final t = c.pairingTarget!;
    if (_pairAddress.text.isEmpty) _pairAddress.text = '${t.host}:';
    return StepCard(
      title: 'Pair with a code',
      lead:
          'On the TV, open Developer options, then Wireless debugging, then Pair device with pairing code. '
          'Type the address and the code it shows.',
      actions: ButtonRow(
        leading: AppButton.secondary(label: 'Back', icon: AppIcons.arrowLeft, onPressed: c.cancelPairing),
        children: [
          AppButton(
            label: c.pairing ? 'Pairing' : 'Pair',
            onPressed: c.pairing ? null : () => c.pair(_pairAddress.text, _code.text),
          ),
        ],
      ),
      children: [
        Text('IP address and port', style: Type.label),
        const SizedBox(height: Space.s),
        GlassField(
          controller: _pairAddress,
          hint: 'e.g. 192.168.1.50:37123',
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.:]'))],
        ),
        const SizedBox(height: Space.l),
        Text('Wi-Fi pairing code', style: Type.label),
        const SizedBox(height: Space.s),
        GlassField(
          controller: _code,
          hint: '6 digits',
          width: 200,
          autofocus: true,
          onSubmitted: (_) => c.pair(_pairAddress.text, _code.text),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        ),
        if (c.pairingError != null) ...[
          const SizedBox(height: Space.m),
          MarkLine(mark: const Mark.problem(), title: c.pairingError!),
        ],
      ],
    );
  }
}

enum _Platform { googleTv, androidTv, fireTv }

class _HelpSection extends StatelessWidget {
  const _HelpSection({required this.open, required this.platform, required this.onPlatform});
  final bool open;
  final _Platform platform;
  final ValueChanged<_Platform> onPlatform;

  static const _steps = {
    _Platform.googleTv: [
      'Open Settings, then System, then About.',
      'Select Android TV OS build seven times, until it says you are a developer.',
      'Go back to System, open Developer options and turn on USB debugging.',
      'On Google TV with Android 12 or newer, also turn on Wireless debugging. This app then asks for a pairing code.',
    ],
    _Platform.androidTv: [
      'Open Settings, then Device Preferences, then About.',
      'Select Build seven times, until it says you are a developer.',
      'Go back to Device Preferences, open Developer options and turn on USB debugging.',
      'If you see Network debugging there, turn it on too.',
    ],
    _Platform.fireTv: [
      'Open Settings, then My Fire TV, then About.',
      'Select your device name seven times, until it says you are a developer.',
      'Go back to My Fire TV, open Developer options and turn on ADB debugging.',
      'Fire TV keeps its own Home screen. The launcher can still be installed and opened from your apps.',
    ],
  };

  @override
  Widget build(BuildContext context) {
    if (!open) return const SizedBox.shrink();
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.fade(context, Motion.enter),
      curve: Motion.curve,
      builder: (context, t, child) => Opacity(opacity: t, child: child),
      child: Padding(
        padding: const EdgeInsets.only(top: Space.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Which kind of TV is it?', style: Type.label),
            const SizedBox(height: Space.s),
            Row(
              children: [
                for (final p in _Platform.values) ...[
                  if (p != _Platform.googleTv) const SizedBox(width: Space.s),
                  Expanded(
                    child: ChoiceCard(
                      selected: p == platform,
                      onTap: () => onPlatform(p),
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                      child: Center(
                        child: Text(switch (p) {
                          _Platform.googleTv => 'Google TV',
                          _Platform.androidTv => 'Android TV',
                          _Platform.fireTv => 'Fire TV',
                        }, style: Type.label),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: Space.m),
            for (final (i, s) in _steps[platform]!.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 22, child: Text('${i + 1}', style: Type.label)),
                    const SizedBox(width: Space.s),
                    Expanded(child: Text(s, style: Type.bodySmall)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
