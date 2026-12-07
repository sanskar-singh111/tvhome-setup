// The Screensaver page: how long Home sits untouched before it fades into its screensaver (the launcher's idle fade,
// which unlike Android's own screensaver never starts over live TV or an app), what it shows (a big clock, the
// wallpaper, or a photo of the person's own through the Wallpaper page's pipeline), how dark it gets, whether the dock
// rises back on a spring, and, on TVs whose remote has a known spare button, showing it with a few quick presses.
// Preview on TV shows the real thing for ten seconds, after the playback check. The keys are in clock_look.dart.
import 'package:flutter/widgets.dart';

import '../setup/setup_controller.dart';
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'clock_look.dart';
import 'editor_controller.dart';
import 'wallpaper_page.dart';

/// The Screensaver page, scrolling, [width] wide inside [padding]: the panel on a computer, the sheet on a phone.
class ScreensaverPage extends StatelessWidget {
  const ScreensaverPage({
    super.key,
    required this.e,
    required this.width,
    this.padding = EdgeInsets.zero,
    this.trailing = const [],
    this.bottom = 0,
  });
  final EditorController e;
  final double width;
  final EdgeInsets padding;
  final List<Widget> trailing;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final s = e.saverLook;
    final photo = e.photoIn(PhotoSlot.screensaver);
    final sliderWidth = width - 44 - Space.m;
    return SingleChildScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ControlRow(
            label: 'Screensaver',
            detail: 'When Home sits untouched, it fades into this. Any button brings Home back.',
            control: GlassSwitch(value: s.on, label: 'Screensaver', onChanged: e.setSaverOn),
          ),
          if (s.on) ...[
            ControlRow(
              label: 'Starts after',
              detail: 'Minutes with no button pressed on Home',
              stacked: true,
              control: GlassSlider(
                value: s.minutes.clamp(1, SaverKeys.minutesShownMax),
                min: 1,
                max: SaverKeys.minutesShownMax,
                step: 1,
                label: 'Starts after',
                format: (v) => '$v min',
                width: sliderWidth - 12,
                onChanged: e.setSaverMinutes,
              ),
            ),
            const SizedBox(height: Space.l),
            Semantics(header: true, child: Text('What it shows', style: Type.label)),
            const SizedBox(height: Space.s),
            for (final shows in SaverShows.values)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: _ShowsPick(
                  shows: shows,
                  selected: s.shows == shows,
                  onTap: () {
                    if (shows == SaverShows.photo && photo == null) {
                      chooseWallpaperPhoto(e, slot: PhotoSlot.screensaver);
                    } else {
                      e.setSaverShows(shows);
                    }
                  },
                ),
              ),
            if (e.openingPhoto && e.openingSlot == PhotoSlot.screensaver && photo == null)
              const PageBusy('Opening the photo'),
            if (e.photoProblem case final problem? when e.problemSlot == PhotoSlot.screensaver)
              MarkLine(mark: const Mark.problem(), title: problem),
            if (s.shows == SaverShows.photo && photo != null) ...[
              const SizedBox(height: Space.xs),
              ...photoCropControls(context, e, photo, width: width, slot: PhotoSlot.screensaver),
            ],
            const SizedBox(height: Space.s),
            ControlRow(
              label: 'How dark it gets',
              detail: 'Black over the screen while it shows',
              stacked: true,
              control: GlassSlider(
                value: s.dim,
                min: 0,
                max: SaverKeys.dimMax,
                step: 5,
                label: 'How dark it gets',
                format: (v) => '$v%',
                width: sliderWidth,
                onChanged: e.setSaverDim,
              ),
            ),
            ControlRow(
              label: 'Wake animation',
              detail: 'A button brings the dock up from below on a spring. Off, Home just fades back.',
              control: GlassSwitch(value: s.wake, label: 'Wake animation', onChanged: e.setWakeAnimation),
            ),
          ],
          const SizedBox(height: Space.l),
          Semantics(header: true, child: Text('From the remote', style: Type.label)),
          const SizedBox(height: Space.xs),
          ..._remote(),
          const SizedBox(height: Space.l),
          Semantics(header: true, child: Text('On the TV', style: Type.label)),
          const SizedBox(height: Space.s),
          ..._preview(),
          ...trailing,
          SizedBox(height: bottom),
        ],
      ),
    );
  }

  List<Widget> _remote() {
    final b = e.idleButton, s = e.saverLook;
    if (b == null) {
      return [
        Text(
          e.setup.demo
              ? 'With a TV connected, this says whether its remote has a button that can show the screensaver.'
              : 'This TV\'s remote has no button this app knows to be free, so the screensaver starts by itself only.',
          style: Type.bodySmall,
        ),
      ];
    }
    return [
      ControlRow(
        label: 'Show it from the remote',
        detail: 'Press the ${b.name} ${_times(s.presses)} quickly, from Home or an app. Any button brings Home back.',
        control: GlassSwitch(value: s.idleKey, label: 'Show it from the remote', onChanged: e.setIdleKey),
      ),
      if (s.idleKey)
        ControlRow(
          label: 'Presses',
          control: GlassStepper(
            value: s.presses,
            min: SaverKeys.pressesMin,
            max: SaverKeys.pressesMax,
            label: 'Presses',
            onChanged: e.setIdlePresses,
          ),
        ),
    ];
  }

  static String _times(int n) => switch (n) {
    2 => 'twice',
    3 => 'three times',
    4 => 'four times',
    _ => '$n times',
  };

  List<Widget> _preview() {
    final c = e.setup, s = e.saverLook;
    if (c.previewing) {
      return [PageBusy('On the TV for ${c.previewLeft} more ${c.previewLeft == 1 ? 'second' : 'seconds'}')];
    }
    final why = c.demo
        ? 'Connect a TV to see it there.'
        : !c.connected
        ? 'The TV isn\'t connected.'
        : !s.on && !s.idleKey
        ? 'Turn the screensaver on to see it on the TV.'
        : e.unsent || e.send == SendState.sending
        ? 'Put your changes on the TV first, then preview them.'
        : null;
    return [
      AppButton.secondary(
        label: 'Preview on TV',
        icon: AppIcons.preview,
        expand: true,
        onPressed: why == null ? e.previewOnTv : null,
      ),
      const SizedBox(height: Space.s),
      Text(
        why ??
            'Checks that nothing is playing, then shows it on the TV for ${SetupController.previewSeconds} seconds. '
                'Then Home comes back.',
        style: Type.bodySmall,
      ),
      if (e.previewProblem case final problem?) ...[
        const SizedBox(height: Space.s),
        MarkLine(mark: const Mark.problem(), title: problem),
      ],
    ];
  }
}

/// What the screensaver shows: a title and a line under it.
class _ShowsPick extends StatelessWidget {
  const _ShowsPick({required this.shows, required this.selected, required this.onTap});
  final SaverShows shows;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceCard(
    selected: selected,
    onTap: onTap,
    semanticLabel: '${shows.title}, ${shows.detail}',
    padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.m),
    child: ExcludeSemantics(
      child: Row(
        children: [
          Icon(
            switch (shows) {
              SaverShows.clock => AppIcons.clock,
              SaverShows.wallpaper => AppIcons.palette,
              SaverShows.photo => AppIcons.image,
            },
            size: 20,
            color: Palette.white,
          ),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(shows.title, style: Type.label),
                const SizedBox(height: 2),
                Text(shows.detail, style: Type.bodySmall),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
