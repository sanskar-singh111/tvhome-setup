// The Clock page: the small clock at the top left or the big clock in the middle, with the big clock's size, place and
// opacity; the greeting and date beside the small clock; 12 or 24-hour time; and which font the clock has, which the
// Fonts page chooses (it owns every font). Every change shows on the mini TV at once. The keys are in clock_look.dart.
import 'package:flutter/widgets.dart';

import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'clock_look.dart';
import 'editor_controller.dart';
import 'home_look.dart';
import 'font_look.dart';
import '../core/glass.dart';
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
                allowedMax: e.clockBottomLimit,
                onChanged: e.setClockTop,
              ),
            ),
            if (e.clockNotClear) ClockClearLine(e: e),
            if (e.doubleClock) DoubleClockLine(e: e),
            ControlRow(
              label: 'Glass digits',
              detail: 'The wallpaper seen through the digits, blurred, as thick glass',
              control: GlassSwitch(value: e.clockGlass, label: 'Glass digits', onChanged: e.setClockGlass),
            ),
            ControlRow(
              label: e.clockGlass ? 'Milkiness' : 'Opacity',
              detail: e.clockGlass
                  ? 'How milky the glass is, from clear to nearly white'
                  : 'Lower lets the wallpaper show through the digits',
              stacked: true,
              control: GlassSlider(
                value: c.opacity,
                min: ClockKeys.opacityMin,
                max: ClockKeys.opacityMax,
                step: 5,
                label: e.clockGlass ? 'Milkiness' : 'Opacity',
                format: (v) => '$v%',
                width: sliderWidth,
                onChanged: e.setClockOpacity,
              ),
            ),
            if (e.clockGlass)
              ControlRow(
                label: 'Shine',
                detail: 'A light edge along each stroke. The glass dock shines with it',
                stacked: true,
                control: GlassSlider(
                  value: e.glassLook.shine,
                  min: 0,
                  max: 100,
                  step: 5,
                  label: 'Shine',
                  format: (v) => '$v',
                  width: sliderWidth,
                  onChanged: (v) => e.setGlassNumber(GlassLook.keys.shine, v),
                ),
              ),
            Text(
              'The big clock always has the date above it. Size and position stop where the clock or the date would '
              'reach the top bar or the app\'s name above the dock, both marked on the TV.',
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
          _FontLink(font: c.font, onTap: () => e.showPage(EditorPage.fonts)),
          ...trailing,
          SizedBox(height: bottom),
        ],
      ),
    );
  }
}

/// The big clock or its date line reaches the top bar or the line above the dock (a theme's own place, or the
/// weather, a font or the TV's apps made a line longer), with the place that clears it.
class ClockClearLine extends StatelessWidget {
  const ClockClearLine({super.key, required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    final c = e.clockLook, room = e.clockRoom, to = e.clockClearPlace;
    // The top bar first: a theme's own place up there is the likelier slip, and the way out moves it down anyway.
    final hero = !room.reachesBar(c.size, c.top) && room.reachesHero(c.size, c.top);
    final resized = to.size != c.size;
    final what = HomeLook.fromConfig(e.config).dockTaglines.isNotEmpty ? 'tagline' : 'name';
    return Padding(
      padding: const EdgeInsets.only(top: Space.s, bottom: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MarkLine(
            mark: const Mark.problem(),
            title: hero ? 'The clock reaches the app\'s $what' : 'The clock reaches the top bar',
            detail: hero
                ? 'The $what shown above the dock for the app in focus would sit over the digits. '
                      '${resized ? 'At size ${to.size}% and position ${to.top}%' : 'At ${to.top}%'} it clears it.'
                : 'Inputs, Wi-Fi and Settings would sit over the ${room.lineClear(c.top) ? 'digits' : 'date'}. '
                      '${resized ? 'At size ${to.size}% and position ${to.top}%' : 'At ${to.top}%'} it clears them.',
          ),
          const SizedBox(height: Space.s),
          AppButton.secondary(
            label: resized ? 'Size ${to.size}%, position ${to.top}%' : 'Move it to ${to.top}%',
            expand: true,
            onPressed: e.moveClockClear,
          ),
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

/// The clock's font, shown in itself, opening the Fonts page, where every font is chosen.
class _FontLink extends StatelessWidget {
  const _FontLink({required this.font, required this.onTap});
  final PlaceFont font;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceCard(
    onTap: onTap,
    semanticLabel: 'Font: ${font.title}. Change it on the Fonts page',
    padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
    child: ExcludeSemantics(
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(
              font.font == TvFont.theme && !font.drawnTheme ? '--:--' : '10:08',
              style: clockStyle(font, 30, Palette.white, em: -0.02),
              maxLines: 1,
            ),
          ),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(font.title, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text('Change it on the Fonts page', style: Type.bodySmall),
              ],
            ),
          ),
          const Icon(AppIcons.arrowRight, color: Palette.white, size: 18),
        ],
      ),
    ),
  );
}
