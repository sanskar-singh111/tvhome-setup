// The Night light page, laid out as macOS lays out Night Shift: a schedule, "Turn on until tomorrow" and the warmth.
// It belongs to the TV, not the theme, so there is no Put on TV here: each change reaches the TV at once, and the mini
// TV shows how warm it gets. What the TV is doing now, and why it's leaving the picture alone when it is, is in words.
import 'package:flutter/widgets.dart';

import '../core/night_light.dart';
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'editor_controller.dart';
import 'mini_tv.dart' show clockText;
import 'saved_tv_ui.dart' show showLauncherUpdate;

/// The Night light page, scrolling, [width] wide inside [padding]: the panel on a computer, the sheet on a phone.
class NightLightPage extends StatefulWidget {
  const NightLightPage({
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
  State<NightLightPage> createState() => _NightLightPageState();
}

class _NightLightPageState extends State<NightLightPage> {
  @override
  void initState() {
    super.initState();
    widget.e.night.open();
  }

  @override
  void dispose() {
    widget.e.night.close();
    super.dispose();
  }

  /// "10:30 PM", or "22:30" where the TV's clocks show that.
  String _time(int minutes, bool use24h) {
    final t = DateTime(2025, 1, 1, minutes ~/ 60, minutes % 60);
    return use24h ? clockText(t, true) : '${clockText(t, false)} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.e, n = e.night, s = n.settings;
    final use24h = e.use24h ?? MediaQuery.maybeAlwaysUse24HourFormatOf(context) ?? false;
    final city = s.city.isNotEmpty ? s.city : n.weatherCity;
    final place = city.split(',').first.trim();
    final slider = widget.width - 44 - Space.m, times = widget.width - 72 - Space.m;
    String detail(NightSchedule v) => switch (v) {
      NightSchedule.off => 'Only when you turn it on below',
      NightSchedule.sun => place.isEmpty ? 'By the sun where the TV is' : 'By the sun in $place',
      NightSchedule.custom => 'From ${_time(s.from, use24h)} to ${_time(s.to, use24h)}',
    };
    Widget time(String label, int value, ValueChanged<int> set) => ControlRow(
      label: label,
      stacked: true,
      control: GlassSlider(
        value: value,
        min: 0,
        max: 1425,
        step: 15,
        label: label,
        format: (v) => _time(v, use24h),
        width: times,
        valueWidth: 72,
        onChanged: n.ready ? set : null,
      ),
    );
    return SingleChildScrollView(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'A warmer picture in the evening, with less blue. Changes here reach the TV at once; the mini TV shows '
            'roughly how warm it gets.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.s),
          ..._status(context),
          const SizedBox(height: Space.m),
          Semantics(header: true, child: Text('Schedule', style: Type.label)),
          const SizedBox(height: Space.s),
          for (final v in NightSchedule.values)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: ChoiceCard(
                selected: s.schedule == v,
                onTap: n.ready ? () => n.setSchedule(v) : null,
                semanticLabel: '${_names[v]}. ${detail(v)}',
                padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.m),
                child: ExcludeSemantics(
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_names[v]!, style: Type.label),
                        const SizedBox(height: 2),
                        Text(detail(v), style: Type.bodySmall),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (n.needsPlace) ...[
            Text('Sunset needs a place. Choose the TV\'s on the Weather page, then come back here.', style: Type.label),
            Align(
              alignment: Alignment.centerLeft,
              child: TextLink(label: 'Choose a place', onPressed: () => e.showPage(EditorPage.weather)),
            ),
          ] else if (n.ready && s.schedule == NightSchedule.sun && n.weatherCity.isNotEmpty && n.weatherCity != s.city)
            Align(
              alignment: Alignment.centerLeft,
              child: TextLink(
                label: 'Use ${n.weatherCity.split(',').first.trim()} instead',
                onPressed: () => n.usePlace(n.weatherCity),
              ),
            ),
          if (s.schedule == NightSchedule.custom) ...[
            time('From', s.from, (v) => n.setFrom(v == s.to ? v + 15 : v)),
            time('To', s.to, (v) => n.setTo(v == s.from ? v + 15 : v)),
          ],
          if (n.problem case final problem?) MarkLine(mark: const Mark.problem(), title: problem),
          const SizedBox(height: Space.s),
          ControlRow(
            label: 'Turn on until tomorrow',
            detail: s.schedule == NightSchedule.custom ? 'Until ${_time(s.to, use24h)}' : 'Until sunrise',
            control: GlassSwitch(
              value: n.untilTomorrow,
              label: 'Turn on until tomorrow',
              onChanged: n.ready ? n.setUntilTomorrow : null,
            ),
          ),
          const SizedBox(height: Space.s),
          ControlRow(
            label: 'Warmth',
            stacked: true,
            control: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GlassSlider(
                  // More warm is less blue, to the right.
                  value: _span - (s.warmth - NightSettings.warmest),
                  min: 0,
                  max: _span,
                  step: 20,
                  label: 'Warmth',
                  format: (v) => '${v * 100 ~/ _span}%',
                  width: slider,
                  onChanged: n.ready ? (v) => n.setWarmth(NightSettings.warmest + _span - v) : null,
                ),
                SizedBox(
                  width: slider,
                  child: ExcludeSemantics(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Less warm', style: Type.bodySmall),
                        Text('More warm', style: Type.bodySmall),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.s),
          ControlRow(
            label: 'Preview on TV',
            detail: n.ready && !n.canPreview
                ? 'Needs the newer launcher'
                : 'Shows the warmth for a few seconds when you stop dragging',
            control: GlassSwitch(
              value: n.preview,
              label: 'Preview on TV',
              onChanged: n.canPreview ? n.setPreview : null,
            ),
          ),
          if (n.ready && !n.canPreview && e.setup.canUpdateLauncher)
            Align(
              alignment: Alignment.centerLeft,
              child: TextLink(label: 'Update launcher', onPressed: () => showLauncherUpdate(context, e.setup)),
            ),
          const SizedBox(height: Space.l),
          Semantics(header: true, child: Text('On the TV', style: Type.label)),
          const SizedBox(height: Space.xs),
          for (final line in _about(n.now != null && n.now!.picture == null))
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: Text(line, style: Type.bodySmall),
            ),
          ...widget.trailing,
          SizedBox(height: widget.bottom),
        ],
      ),
    );
  }

  static const _span = NightSettings.mildest - NightSettings.warmest;

  static const _names = {
    NightSchedule.off: 'Off',
    NightSchedule.sun: 'Sunset to sunrise',
    NightSchedule.custom: 'Custom',
  };

  static List<String> _about(bool onlyTint) => [
    'On its schedule it fades in and out over about a minute; a warmth you choose here shows in two or three seconds. It '
        'never interrupts what\'s playing. The TV keeps the schedule itself, so nothing else has to be on.',
    onlyTint
        ? 'This TV has no colour settings the launcher can use, so it lays a light warm tint over the screen. It\'s kept '
              'mild, because a tint also lifts black a little.'
        : 'It lowers the blue in the TV\'s own picture settings, so black stays black, and puts your colours back '
              'afterwards. In a picture mode it hasn\'t been tried in, it lays a light warm tint over the screen instead.',
    'It leaves the picture alone while HDR, Dolby Vision, an HDMI input or Live TV is showing.',
    'Turning it on, or a preview, lets the launcher change the TV\'s settings and see what kind of video is showing, and turns on a small '
        'accessibility service for it. No button on the remote changes. Undo everything takes that back.',
  ];

  List<Widget> _status(BuildContext context) {
    final e = widget.e, n = e.night;
    if (n.demo) return [Text('With a TV connected, this works on the TV.', style: Type.bodySmall)];
    if (!e.setup.connected) {
      return [const MarkLine(mark: Mark.info(), title: 'The TV isn\'t connected, so nothing can be changed now.')];
    }
    if (n.needsUpdate) {
      return [
        const MarkLine(mark: Mark.info(), title: 'Night light needs a newer launcher on the TV.'),
        if (e.setup.canUpdateLauncher)
          AppButton.secondary(
            label: 'Update launcher',
            onPressed: () => showLauncherUpdate(context, e.setup),
            expand: true,
          ),
      ];
    }
    final now = n.now;
    if (now == null) return [const MarkLine(mark: Mark.waiting(), title: 'Reading the TV')];
    final (title, detail, problem) = nightWords(now);
    return [MarkLine(mark: problem ? const Mark.problem() : const Mark.info(), title: title, detail: detail)];
  }
}

/// What Night light is doing on the TV, in words: a title, more about it, and whether something is wrong.
(String, String?, bool) nightWords(NightNow n) {
  if (n.preview) {
    if (n.state == 'on' || n.state == 'fading') return ('Showing the preview', 'It ends by itself.', false);
    if (n.state.startsWith('skip-')) {
      return ('No preview now', 'The picture is left alone, because ${NightVideo.words(n.state.substring(5))}.', false);
    }
  }
  if (!n.preview && !n.settings.asks && n.owed(null).isEmpty) return ('Off', null, false);
  const later = 'It goes on by itself once that ends.';
  return switch (n.state) {
    'on' => (
      'On now',
      n.tint && n.picture != null ? 'With the light tint: it hasn\'t been tried in this picture mode yet.' : null,
      false,
    ),
    'fading' => ('Changing the colours', null, false),
    'waiting' => ('Off until it\'s time', null, false),
    'owes' => (
      'Off now',
      'Another of the TV\'s picture modes gets its own colours back the next time the TV uses it.',
      false,
    ),
    'hands' => (
      'Leaving the picture alone',
      'Its colours were changed in the TV\'s own settings, and those are kept. Move Warmth to take over again.',
      false,
    ),
    'skip-hdr' => ('Paused', 'The TV is showing HDR or Dolby Vision. $later', false),
    'skip-input' => ('Paused', 'The TV is showing an HDMI input or Live TV. $later', false),
    'skip-unknown' => ('Paused', 'The TV doesn\'t say what kind of video it\'s showing. $later', false),
    'permission' || 'refused' => (
      'The TV doesn\'t let the launcher change its picture',
      'Turn Night light off and on again here.',
      true,
    ),
    'helper' => (
      'Night light\'s service is off on the TV',
      'Turn Night light off and on again here, or turn it on in the TV\'s Accessibility settings.',
      true,
    ),
    'stuck' || 'unsaved' || 'unreadable' => (
      'The TV doesn\'t take the change',
      'The launcher keeps trying. If it stays like this, restart the TV.',
      true,
    ),
    'off' => ('Off', null, false),
    _ => ('Starting', null, false),
  };
}
