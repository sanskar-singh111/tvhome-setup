// The editor: a glass sidebar (210 px) on the left, the centre with theme picks and the mini TV, and the glass Adjust
// panel (300 px) on the right, all over the theme's wallpaper. The centre has no glass of its own, so the picture
// stays the star; its cards are the darker kind that never stacks glass on glass.
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/theme_pack.dart';
import '../setup/step_card.dart';
import '../platform/reveal.dart';
import '../setup/theme_picks.dart';
import '../setup/theme_question.dart';
import '../setup/undo_dialog.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/form_factor.dart';
import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'editor_controller.dart';
import 'editor_phone.dart';
import 'mini_tv.dart';
import '../ui/profile_knobs.dart';

class EditorScreen extends StatelessWidget {
  const EditorScreen({
    super.key,
    required this.e,
    required this.wallpaperOf,
    required this.onExportLog,
    required this.onSetUpAnother,
  });

  final EditorController e;
  final ImageProvider Function(ThemePack) wallpaperOf;
  final VoidCallback onExportLog;
  final VoidCallback onSetUpAnother;

  @override
  Widget build(BuildContext context) {
    if (FormFactor.of(context).isPhone) {
      return EditorPhone(e: e, wallpaperOf: wallpaperOf, onExportLog: onExportLog, onSetUpAnother: onSetUpAnother);
    }
    return ListenableBuilder(
      listenable: Listenable.merge([e, e.setup, e.art]),
      builder: (context, _) => Padding(
        padding: const EdgeInsets.all(Space.l),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: Sizes.sidebar,
              child: _Sidebar(e: e, onExportLog: onExportLog, onSetUpAnother: onSetUpAnother),
            ),
            const SizedBox(width: Space.xl),
            Expanded(
              child: _Centre(e: e, wallpaperOf: wallpaperOf),
            ),
            const SizedBox(width: Space.xl),
            SizedBox(
              width: Sizes.adjustPanel,
              child: _AdjustPanel(e: e),
            ),
          ],
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.e, required this.onExportLog, required this.onSetUpAnother});
  final EditorController e;
  final VoidCallback onExportLog, onSetUpAnother;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    return Glass(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xl, Space.l, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.demo ? 'Looking around' : c.profile?.info.displayName ?? 'Your TV',
                  style: Type.heading,
                  maxLines: 2,
                ),
                const SizedBox(height: Space.xs),
                Row(
                  children: [
                    Icon(
                      c.demo
                          ? AppIcons.info
                          : c.connected
                          ? AppIcons.wifi
                          : AppIcons.warning,
                      color: Palette.white,
                      size: 16,
                    ),
                    const SizedBox(width: Space.s),
                    Text(
                      c.demo
                          ? 'No TV connected'
                          : c.connected
                          ? 'Connected'
                          : 'Not connected',
                      style: Type.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.xl),
          const _NavItem(icon: AppIcons.palette, label: 'Theme', selected: true),
          const _NavItem(icon: AppIcons.apps, label: 'Dock'),
          const _NavItem(icon: AppIcons.clock, label: 'Clock'),
          const _NavItem(icon: AppIcons.image, label: 'Wallpaper'),
          const Spacer(),
          if (canRevealFolders) ...[
            AppButton.secondary(
              label: 'Backup folder',
              icon: AppIcons.folder,
              onPressed: c.demo ? null : () => revealFolder(c.backupFolder),
              expand: true,
            ),
            const SizedBox(height: Space.s),
          ],
          AppButton.secondary(label: 'Export log', icon: AppIcons.download, onPressed: onExportLog, expand: true),
          const SizedBox(height: Space.s),
          AppButton.secondary(
            label: 'Undo everything',
            onPressed: c.demo ? null : () => showUndoDialog(context, c),
            expand: true,
          ),
          const SizedBox(height: Space.s),
          AppButton.secondary(
            label: c.demo ? 'Find a TV' : 'Set up another TV',
            onPressed: onSetUpAnother,
            expand: true,
          ),
        ],
      ),
    );
  }
}

/// A section in the sidebar. Only Theme exists so far; the rest show what's coming, at the disabled opacity.
class _NavItem extends StatelessWidget {
  const _NavItem({required this.icon, required this.label, this.selected = false});
  final IconData icon;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Sizes.minTap),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 10),
        child: Row(
          children: [
            Icon(icon, color: Palette.white, size: 20),
            const SizedBox(width: Space.m),
            Text(label, style: selected ? Type.label : Type.body),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Semantics(
        selected: selected,
        enabled: selected,
        label: selected ? label : '$label, coming later',
        excludeSemantics: true,
        child: selected
            ? GlassCard(padding: EdgeInsets.zero, radius: Radii.button, selected: true, child: row)
            : Opacity(opacity: Palette.disabledOpacity, child: row),
      ),
    );
  }
}

/// Text straight on the wallpaper gets a soft shadow, so it reads on any picture.
/// The editor's text over the wallpaper: a soft shadow on the desktop; on a phone a sharp one a pixel down, because a
/// blurred text shadow is a blur pass on every frame (measured at about 2 ms on a Mali phone).
List<Shadow> get editorTextShadow => profiling && Knobs.noShadows
    ? const []
    : Platform.isAndroid || Platform.isIOS
    ? _sharpShadow
    : _softShadow;
const _softShadow = [Shadow(color: Color(0x99000000), blurRadius: 12)];
const _sharpShadow = [Shadow(color: Color(0x99000000), offset: Offset(0, 1))];

/// Where the edited theme stands against the TV, with a spinner while it's being sent.
class SendStatus extends StatelessWidget {
  const SendStatus({super.key, required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    final status = switch (e.send) {
      SendState.sending => 'Putting it on the TV',
      SendState.sent => 'On your TV now.',
      SendState.failed => e.sendMessage ?? 'It didn\'t reach the TV.',
      SendState.idle when c.demo => 'Connect a TV to apply this',
      SendState.idle when c.keepingTheme => 'Your TV keeps its own theme until you replace it.',
      SendState.idle => e.unsent ? 'These changes aren\'t on the TV yet.' : 'This is what your TV shows.',
    };
    return Row(
      children: [
        if (e.send == SendState.sending) ...[
          const SizedBox(width: 22, child: Center(child: Spinner())),
          const SizedBox(width: Space.m),
        ] else if (e.send == SendState.failed) ...[
          const Mark.problem(),
          const SizedBox(width: Space.m),
        ],
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(status, style: Type.body.copyWith(shadows: editorTextShadow)),
          ),
        ),
      ],
    );
  }
}

class PutOnTvButton extends StatelessWidget {
  const PutOnTvButton({super.key, required this.e, this.expand = false});
  final EditorController e;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    return AppButton(
      label: c.keepingTheme ? 'Replace my theme with this' : 'Put on TV',
      icon: AppIcons.send,
      expand: expand,
      onPressed: !c.demo && e.unsent && c.connected && e.send != SendState.sending
          ? () async {
              if (await confirmThemeReplace(context, c)) await e.putOnTv();
            }
          : null,
    );
  }
}

class _Centre extends StatelessWidget {
  const _Centre({required this.e, required this.wallpaperOf});
  final EditorController e;
  final ImageProvider Function(ThemePack) wallpaperOf;

  static List<Shadow> get _shadow => editorTextShadow;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    return LayoutBuilder(
      builder: (context, box) {
        // The mini TV takes what's left after the title, the picks and the bar, at 16:9.
        final tvWidth = (box.maxWidth).clamp(0.0, 880.0);
        return Center(
          child: SingleChildScrollView(
            child: SizedBox(
              width: tvWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    child: Text('Home screen', style: Type.title.copyWith(shadows: _shadow)),
                  ),
                  const SizedBox(height: Space.l),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: ThemePicks(
                      themes: c.env.themes,
                      selected: c.selectedTheme,
                      onPick: e.chooseTheme,
                      wallpaperOf: wallpaperOf,
                    ),
                  ),
                  const SizedBox(height: Space.xl),
                  MiniTv(
                    config: e.config,
                    wallpaper: wallpaperOf(c.selectedTheme),
                    apps: e.apps,
                    art: e.art.images,
                    now: c.env.fixedTime,
                    // The other themes, so switching to one draws it at once.
                    preload: [
                      for (final t in c.env.themes)
                        if (t != c.selectedTheme) (config: e.configOf(t), wallpaper: wallpaperOf(t)),
                    ],
                  ),
                  const SizedBox(height: Space.xl),
                  Row(
                    children: [
                      Expanded(child: SendStatus(e: e)),
                      // Without a TV there is nothing to put it on: only the note shows.
                      if (!c.demo) ...[const SizedBox(width: Space.m), PutOnTvButton(e: e)],
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AdjustPanel extends StatelessWidget {
  const _AdjustPanel({required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    return Glass(
      padding: const EdgeInsets.fromLTRB(Space.xl, Space.xl, Space.xl, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Adjust', style: Type.heading),
          const SizedBox(height: Space.xs),
          Text(e.theme.manifest.name, style: Type.bodySmall),
          const SizedBox(height: Space.l),
          Expanded(
            // When the list is longer than the panel, it fades out at the bottom instead of being cut.
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [0, 0.9, 1],
              ).createShader(r),
              child: SingleChildScrollView(
                child: AdjustList(e: e, width: Sizes.adjustPanel - 2 * Space.xl),
              ),
            ),
          ),
          const SizedBox(height: Space.m),
          AppButton.secondary(label: 'Reset to the theme', onPressed: e.hasOverrides ? e.reset : null, expand: true),
        ],
      ),
    );
  }
}

/// Every Adjust control for the edited theme, for a column [width] wide.
class AdjustList extends StatelessWidget {
  const AdjustList({super.key, required this.e, required this.width});
  final EditorController e;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final a in adjustments)
          ControlRow(
            label: a.label,
            detail: a.detail,
            stacked: a.kind == AdjustKind.slider,
            control: switch (a.kind) {
              AdjustKind.toggle => GlassSwitch(
                value: e.valueOf(a) as bool,
                label: a.label,
                onChanged: (v) => e.set(a, v),
              ),
              AdjustKind.slider => GlassSlider(
                value: e.valueOf(a) as int,
                min: a.min,
                max: a.max,
                step: a.step,
                label: a.label,
                format: (v) => '$v${a.unit}',
                // The column's width, less the value beside the track.
                width: width - 44 - Space.m,
                onChanged: (v) => e.set(a, v),
              ),
              AdjustKind.stepper => GlassStepper(
                value: e.valueOf(a) as int,
                min: a.min,
                max: a.max,
                label: a.label,
                onChanged: (v) => e.set(a, v),
              ),
            },
          ),
      ],
    );
  }
}
