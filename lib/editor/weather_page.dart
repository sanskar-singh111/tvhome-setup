// The Weather page: the weather beside the clock on or off, and its place, found by name the way the launcher finds it
// (weather_places.dart). Only the place's name is kept, as weather_city; the launcher looks it up itself. No location
// of this device is used. The temperature is in Celsius and its place on screen follows the clock: the launcher has no
// key for either. With the screensaver's big clock the weather can show under it too. The mini TV shows a fixed sample.
import 'package:flutter/widgets.dart';

import '../core/weather_places.dart';
import '../setup/step_card.dart';
import '../ui/controls.dart';
import '../ui/field.dart';
import '../ui/icons.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import 'clock_page.dart' show ClockClearLine;
import 'editor_controller.dart';
import 'screensaver_page.dart' show DoubleClockLine;
import 'weather_look.dart';

/// The Weather page, scrolling, [width] wide inside [padding]: the panel on a computer, the sheet on a phone.
class WeatherPage extends StatefulWidget {
  const WeatherPage({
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
  State<WeatherPage> createState() => _WeatherPageState();
}

class _WeatherPageState extends State<WeatherPage> {
  late final _query = TextEditingController(text: widget.e.placeQuery);

  /// Weather was switched on before any place was chosen: the page asks for one.
  bool _needPlace = false;

  /// The search field, so new results can be brought into view under it.
  final _field = GlobalKey();

  /// The results last brought into view, so each new set is scrolled to once.
  List<WeatherPlace>? _shown;

  /// With the keyboard up on a phone the sheet ends at the keyboard, and results arriving under the field would be
  /// behind it: the field moves to the top of what can be seen, with the results right under it.
  void _showResults(List<WeatherPlace> places) {
    if (places.isEmpty || identical(places, _shown)) return;
    _shown = places;
    if (MediaQuery.viewInsetsOf(context).bottom == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final field = _field.currentContext;
      if (!mounted || field == null) return;
      Scrollable.ensureVisible(field, duration: Motion.of(context, Motion.enter), curve: Motion.curve);
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _turn(bool on) {
    final done = widget.e.setWeatherOn(on);
    setState(() => _needPlace = on && !done);
  }

  Future<void> _choose(WeatherPlace p) async {
    await widget.e.choosePlace(p);
    if (!mounted) return;
    if (widget.e.weatherLook.on) {
      _query.clear();
      setState(() => _needPlace = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.e;
    final w = e.weatherLook;
    final saver = e.saverLook;
    final city = w.city;
    _showResults(e.places);
    return SingleChildScrollView(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ControlRow(
            label: 'Weather',
            detail: 'The temperature and an outline of the sky, beside the clock',
            control: GlassSwitch(value: w.on, label: 'Weather', onChanged: _turn),
          ),
          if (_needPlace && !w.on)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text('Find its place below to turn it on.', style: Type.label),
            ),
          const SizedBox(height: Space.l),
          Semantics(header: true, child: Text('Place', style: Type.label)),
          const SizedBox(height: Space.s),
          if (city.isNotEmpty) ...[_ChosenPlace(city: city, on: w.on), const SizedBox(height: Space.m)],
          GlassField(
            key: _field,
            controller: _query,
            hint: city.isEmpty ? 'A city, like Pune' : 'Another city',
            semanticLabel: 'Find a place for the weather',
            width: widget.width,
            onChanged: e.searchPlaces,
            onSubmitted: e.searchPlaces,
          ),
          if (e.searching)
            const MarkLine(mark: Mark.waiting(), title: 'Looking it up')
          else if (e.placeProblem case final problem?)
            MarkLine(mark: const Mark.problem(), title: problem),
          if (e.places.isNotEmpty) ...[
            const SizedBox(height: Space.s),
            for (final p in e.places)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: _PlacePick(
                  place: p,
                  checking: e.checking == p,
                  onTap: e.checking == null ? () => _choose(p) : null,
                ),
              ),
          ],
          const SizedBox(height: Space.s),
          Text(
            'Searching sends only what you type to Open-Meteo, the free weather service the TV uses. Your location '
            'isn\'t used, and only the place\'s name goes to the TV, which never shows it.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.xl),
          Semantics(header: true, child: Text('On the TV', style: Type.label)),
          const SizedBox(height: Space.xs),
          Text(
            e.clockLook.big
                ? 'On the big clock\'s line, after the date: ${bigClockWeatherLine(sampleWeather.celsius, 'Partly cloudy')}.'
                : 'Beside the clock at the top left, after the time: ${celsiusText(sampleWeather.celsius)}.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.xs),
          Text(
            'In degrees Celsius: the TV has no Fahrenheit setting. It moves with the clock (Clock page).',
            style: Type.bodySmall,
          ),
          if (w.on && e.clockNotClear) ClockClearLine(e: e),
          const SizedBox(height: Space.s),
          ControlRow(
            label: 'On the screensaver',
            detail: e.saverClockBlocked
                ? 'Only with the small clock on Home: the big one stays on screen behind the screensaver'
                : !saver.showsClock
                ? 'Under the screensaver\'s big clock, when it shows one (Screensaver page)'
                : 'Under the screensaver\'s big clock',
            control: GlassSwitch(
              value: saver.mode == WeatherKeys.saverMode,
              label: 'On the screensaver',
              onChanged: w.on && saver.showsClock && !e.saverClockBlocked ? e.setSaverWeather : null,
            ),
          ),
          if (e.doubleClock) DoubleClockLine(e: e),
          const SizedBox(height: Space.s),
          Text(
            'The TV asks Open-Meteo for the weather at most every 30 minutes while Home is showing, never while an app is '
            'open. Free, with no account or key.',
            style: Type.bodySmall,
          ),
          ...widget.trailing,
          SizedBox(height: widget.bottom),
        ],
      ),
    );
  }
}

/// The place weather_city names: its first part large, the rest under it.
class _ChosenPlace extends StatelessWidget {
  const _ChosenPlace({required this.city, required this.on});
  final String city;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final parts = city.split(',').map((s) => s.trim()).toList();
    final rest = parts.skip(1).join(', ');
    return Semantics(
      label: 'Weather for $city${on ? '' : ', weather off'}',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Palette.cardFillSelected,
            borderRadius: BorderRadius.circular(Radii.card),
            border: Border.all(color: on ? Palette.cardBorderSelected : Palette.cardBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Row(
              children: [
                const Icon(AppIcons.place, color: Palette.white, size: 22),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(parts.first, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (rest.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(rest, style: Type.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A search result: its name and where it is; "Checking" while the launcher's lookup is tried for it.
class _PlacePick extends StatelessWidget {
  const _PlacePick({required this.place, required this.checking, required this.onTap});
  final WeatherPlace place;
  final bool checking;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ChoiceCard(
    selected: checking,
    onTap: onTap,
    semanticLabel: '${place.name}${place.where.isEmpty ? '' : ', ${place.where}'}',
    padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.m),
    child: ExcludeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(place.name, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (place.where.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(place.where, style: Type.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
          if (checking) ...[const SizedBox(width: Space.s), Text('Checking', style: Type.bodySmall)],
        ],
      ),
    ),
  );
}
