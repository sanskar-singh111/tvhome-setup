// The Clock page: the small clock at the top left or the big clock in the middle, with the big clock's size, place and
// opacity; the greeting and date beside the small clock; 12 or 24-hour time; and the clock's font, from the free fonts
// the launcher bundles. Every change shows on the mini TV at once. The keys are in clock_look.dart.
import 'package:flutter/widgets.dart';

import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'clock_look.dart';
import 'editor_controller.dart';
import 'mini_tv.dart' show clockStyle;
import 'screensaver_page.dart' show DoubleClockLine;

/// The Clock page, scrolling, [width] wide inside [padding]: the panel on a computer, the sheet on a phone.
class ClockPage extends StatelessWidget {
  const ClockPage({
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
    final c = e.clockLook;
    final sliderWidth = width - 44 - Space.m;
    final use24h = e.use24h ?? MediaQuery.maybeAlwaysUse24HourFormatOf(context) ?? false;
    return SingleChildScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(header: true, child: Text('Style', style: Type.label)),
          const SizedBox(height: Space.s),
          Row(
            children: [
              Expanded(
                child: _Pick(
                  title: 'Small',
                  detail: 'At the top left',
                  selected: !c.big,
                  onTap: () => e.setBigClock(false),
                ),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: _Pick(title: 'Big', detail: 'In the middle', selected: c.big, onTap: () => e.setBigClock(true)),
              ),
            ],
          ),
          const SizedBox(height: Space.s),
          if (c.big) ...[
            ControlRow(
              label: 'Size',
              detail: 'Of the screen\'s height',
              stacked: true,
              control: GlassSlider(
                value: c.size,
                min: ClockKeys.sizeMin,
                max: ClockKeys.sizeMax,
                step: 1,
                label: 'Size',
                format: (v) => '$v%',
                width: sliderWidth,
                allowedMax: e.clockSizeLimit,
                onChanged: e.setClockSize,
              ),
            ),
            ControlRow(
              label: 'Position',
              detail: 'How far down the screen it starts',
              stacked: true,
              control: GlassSlider(
                value: c.top,
                min: ClockKeys.topMin,
                max: ClockKeys.topMax,
                step: 1,
                label: 'Position',
                format: (v) => '$v%',
                width: sliderWidth,
                allowedMin: e.clockTopLimit,
                onChanged: e.setClockTop,
              ),
            ),
            if (e.clockReachesTopBar) ClockClearLine(e: e),
            if (e.doubleClock) DoubleClockLine(e: e),
            ControlRow(
              label: 'Opacity',
              detail: 'Lower lets the wallpaper show through the digits',
              stacked: true,
              control: GlassSlider(
                value: c.opacity,
                min: ClockKeys.opacityMin,
                max: ClockKeys.opacityMax,
                step: 5,
                label: 'Opacity',
                format: (v) => '$v%',
                width: sliderWidth,
                onChanged: e.setClockOpacity,
              ),
            ),
            Text(
              'The big clock always has the date above it. Size and position stop where the clock or the date would '
              'reach the top bar, marked on the TV.',
              style: Type.bodySmall,
            ),
          ] else ...[
            ControlRow(
              label: 'Greeting and date',
              detail: 'Beside the time',
              control: GlassSwitch(value: !c.clockOnly, label: 'Greeting and date', onChanged: e.setGreetingAndDate),
            ),
            Text('Size, position and opacity are for the big clock.', style: Type.bodySmall),
          ],
          const SizedBox(height: Space.xl),
          Semantics(header: true, child: Text('Time', style: Type.label)),
          const SizedBox(height: Space.xs),
          ControlRow(
            label: '24-hour time',
            detail: e.setup.demo
                ? 'Shown here only. With a TV, this is its own setting.'
                : 'The TV\'s own setting, which its clock follows',
            control: GlassSwitch(value: use24h, label: '24-hour time', onChanged: e.setUse24h),
          ),
          const SizedBox(height: Space.xl),
          Semantics(header: true, child: Text('Font', style: Type.label)),
          const SizedBox(height: Space.s),
          for (final f in ClockFont.values)
            if (f != ClockFont.theme || c.font == ClockFont.theme)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: _FontPick(font: f, selected: c.font == f, onTap: () => e.setClockFont(f)),
              ),
          ...trailing,
          SizedBox(height: bottom),
        ],
      ),
    );
  }
}

/// The big clock or its date line reaches the top bar (a theme's own place, or the weather made the line longer), with
/// the place that clears it.
class ClockClearLine extends StatelessWidget {
  const ClockClearLine({super.key, required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    final to = e.clockTopLimit;
    return Padding(
      padding: const EdgeInsets.only(top: Space.s, bottom: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MarkLine(
            mark: const Mark.problem(),
            title: 'The clock reaches the top bar',
            detail:
                'Inputs, Wi-Fi and Settings would sit over the ${e.clockRoom.lineClear(e.clockLook.top) ? 'digits' : 'date'}. '
                'At $to% it clears them.',
          ),
          const SizedBox(height: Space.s),
          AppButton.secondary(label: 'Move it to $to%', expand: true, onPressed: e.moveClockClear),
        ],
      ),
    );
  }
}

/// A choice with a title and a line under it.
class _Pick extends StatelessWidget {
  const _Pick({required this.title, required this.detail, required this.selected, required this.onTap});
  final String title, detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceCard(
    selected: selected,
    onTap: onTap,
    semanticLabel: '$title, $detail',
    padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.m),
    child: ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Type.label),
          const SizedBox(height: 2),
          Text(detail, style: Type.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    ),
  );
}

/// A clock font, shown in itself: the time in that font, its name and a line about it.
class _FontPick extends StatelessWidget {
  const _FontPick({required this.font, required this.selected, required this.onTap});
  final ClockFont font;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceCard(
    selected: selected,
    onTap: font == ClockFont.theme ? null : onTap,
    semanticLabel: '${font.title}, ${font.detail}',
    padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
    child: ExcludeSemantics(
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(
              font == ClockFont.theme ? '--:--' : '10:08',
              style: clockStyle(font, 30, Palette.white, em: -0.02),
              maxLines: 1,
            ),
          ),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(font.title, style: Type.label),
                const SizedBox(height: 2),
                Text(font.detail, style: Type.bodySmall),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
