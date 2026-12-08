// The Weather page: weather_city as the launcher reads it (Config.java, launcher 2.9), its icons and words
// (WeatherIcon.forCode, Weather.condition), the place search and the launcher's own match (Weather.place) on real
// Open-Meteo answers (test/weather/, recorded for "Springfield" and "Delhi"), what the editor writes and sends, and that
// nothing here asks the network or writes a place to the log. The big clock's room is in clock_room_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/app.dart';
import 'package:tvsetup/core/launcher_info.dart';
import 'package:tvsetup/core/secrets/secret_store.dart';
import 'package:tvsetup/core/theme_pack.dart';
import 'package:tvsetup/core/weather_places.dart';
import 'package:tvsetup/editor/clock_look.dart';
import 'package:tvsetup/editor/editor_controller.dart';
import 'package:tvsetup/editor/weather_look.dart';
import 'package:tvsetup/setup/setup_controller.dart';

String fixture(String name) => File('test/weather/$name.json').readAsStringSync();

/// Answers from the recorded files by the name looked up, counting the lookups; never the network.
class FakePlaces {
  final asked = <String>[];
  List<WeatherPlace> Function(String name)? answer;

  Future<List<WeatherPlace>> search(String name) async {
    asked.add(name);
    if (answer != null) return answer!(name);
    final file = File('test/weather/${name.toLowerCase()}.json');
    return file.existsSync() ? parsePlaces(file.readAsStringSync()) : const [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('weather_city and how it shows', () {
    test('unset or empty is off; a string is trimmed; anything else is ignored', () {
      expect(WeatherLook.fromConfig(const {}).on, isFalse);
      expect(WeatherLook.fromConfig(const {'weather_city': '  '}).on, isFalse);
      expect(
        WeatherLook.fromConfig(const {'weather_city': ' Pune, Maharashtra, India '}).city,
        'Pune, Maharashtra, India',
      );
      expect(WeatherLook.fromConfig(const {'weather_city': 42}).on, isFalse);
    });

    test('icons and words for WMO codes, as the launcher has them', () {
      // PersonalHomeTest.weatherCodesMapToIcons
      expect(weatherKindFor(0, day: true), WeatherKind.clearDay);
      expect(weatherKindFor(0, day: false), WeatherKind.clearNight);
      expect(weatherKindFor(2, day: true), WeatherKind.partlyDay);
      expect(weatherKindFor(1, day: false), WeatherKind.partlyNight);
      expect(weatherKindFor(3, day: true), WeatherKind.cloudy);
      expect(weatherKindFor(45, day: true), WeatherKind.fog);
      expect(weatherKindFor(61, day: true), WeatherKind.rain);
      expect(weatherKindFor(81, day: false), WeatherKind.rain);
      expect(weatherKindFor(73, day: true), WeatherKind.snow);
      expect(weatherKindFor(95, day: true), WeatherKind.storm);
      expect(weatherKindFor(1234, day: true), WeatherKind.cloudy);
      expect(
        [
          for (final c in [0, 1, 2, 3, 48, 55, 65, 77, 82, 86, 95, 99, 7]) weatherCondition(c),
        ],
        [
          'Clear',
          'Mostly clear',
          'Partly cloudy',
          'Cloudy',
          'Fog',
          'Drizzle',
          'Rain',
          'Snow',
          'Showers',
          'Snow showers',
          'Thunderstorm',
          'Thunderstorm with hail',
          '',
        ],
      );
      expect(bigClockWeatherLine(24, 'Partly cloudy'), '24° Partly cloudy');
      expect(bigClockWeatherLine(-3, ''), '-3°');
      expect(celsiusText(24), '24°C');
      for (var c = 0; c < 100; c++) {
        final w = weatherCondition(c);
        if (w.isNotEmpty) expect(weatherWords, contains(w));
      }
    });
  });

  group('finding a place the way the launcher does', () {
    test('Open-Meteo is asked exactly as the launcher asks it, with no key', () {
      final uri = OpenMeteoPlaces.uriFor('New Delhi');
      expect(uri.host, 'geocoding-api.open-meteo.com');
      expect(uri.path, '/v1/search');
      expect(uri.queryParameters, {'count': '10', 'language': 'en', 'format': 'json', 'name': 'New Delhi'});
    });

    test('a geocoding answer is read in its order; a broken one is empty', () {
      final places = parsePlaces(fixture('springfield'));
      expect(places, hasLength(10));
      expect(places.first.admin1, 'Missouri');
      expect(places.first.where, 'Missouri, United States');
      expect(parsePlaces('{"generationtime_ms": 0.5}'), isEmpty);
      expect(parsePlaces('not json'), isEmpty);
      // A result without a place to stand on is skipped.
      expect(parsePlaces('{"results": [{"name": "Nowhere"}, {"name": "X", "latitude": 1, "longitude": 2}]}'), [
        isA<WeatherPlace>().having((p) => p.name, 'name', 'X'),
      ]);
    });

    test('Weather.place: every part after the name must be in the region or country, else the first result', () {
      final spring = parsePlaces(fixture('springfield'));
      expect(launcherPick(spring, 'Springfield')!.admin1, 'Missouri');
      expect(launcherPick(spring, 'Springfield, Illinois, United States')!.admin1, 'Illinois');
      expect(launcherPick(spring, 'Springfield, Oregon')!.admin1, 'Oregon');
      expect(launcherPick(spring, 'Springfield, Sangamon, Illinois, US')!.admin1, 'Illinois');
      // Nothing holds every part: the first.
      expect(launcherPick(spring, 'Springfield, Texas')!.admin1, 'Missouri');
      final delhi = parsePlaces(fixture('delhi'));
      expect(launcherPick(delhi, 'Delhi, National Capital Territory of Delhi, India')!.country, 'India');
      expect(launcherPick(delhi, 'Delhi, Ontario, Canada')!.country, 'Canada');
      expect(launcherPick(const [], 'Delhi'), isNull);
    });

    test('a chosen place is written as the name that leads the TV to it, found with one lookup', () async {
      final fake = FakePlaces();
      final spring = parsePlaces(fixture('springfield'));
      final virginia = spring.firstWhere((p) => p.admin1 == 'Virginia');
      expect(await cityFor(virginia, fake.search), 'Springfield, Virginia, United States');
      expect(fake.asked, ['Springfield']);
      final delhi = parsePlaces(fixture('delhi')).first;
      // "Delhi" twice is said once.
      expect(await cityFor(delhi, fake.search), 'Delhi, National Capital Territory of Delhi, India');
      // A place whose name isn't the one looked up (Radnor, found for "Delhi") is checked under its own name.
      final radnor = parsePlaces(fixture('delhi')).firstWhere((p) => p.name == 'Radnor');
      expect(await cityFor(radnor, fake.search), isNull, reason: 'no recorded answer for Radnor');
    });

    test('two places alike in region and country need the district, and a place nothing leads to is refused', () async {
      const a = WeatherPlace(
        name: 'Fairview',
        admin1: 'Utah',
        admin2: 'Sanpete',
        country: 'United States',
        countryCode: 'US',
        latitude: 39.6,
        longitude: -111.4,
      );
      const b = WeatherPlace(
        name: 'Fairview',
        admin1: 'Utah',
        admin2: 'Davis',
        country: 'United States',
        countryCode: 'US',
        latitude: 41.0,
        longitude: -111.9,
      );
      const c = WeatherPlace(
        name: 'Fairview',
        admin1: 'Utah',
        country: 'United States',
        latitude: 40.1,
        longitude: -112,
      );
      final fake = FakePlaces()..answer = (_) => [a, b, c];
      expect(await cityFor(a, fake.search), 'Fairview, Utah, United States');
      expect(await cityFor(b, fake.search), 'Fairview, Davis, Utah, United States');
      expect(
        await cityFor(c, fake.search),
        isNull,
        reason: 'it has no district, and the first Utah one comes before it',
      );
    });
  });

  group('the editor', () {
    late SetupEnvironment env;
    late FakePlaces fake;
    setUpAll(() async {
      env = SetupEnvironment(
        supportFolder: Directory.systemTemp.createTempSync('tvsetup-weather'),
        secrets: MemorySecretStore(),
        launcher: const LauncherInfo(package: 'com.gathin.tvhome', versionName: '2.9', minSdk: 26),
        launcherApk: Uint8List(1),
        themes: [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)],
      );
    });
    setUp(() {
      fake = FakePlaces();
      EditorController.placeSearch = fake.search;
    });

    EditorController editor() => EditorController(SetupController(env)..openDemo());
    Map<String, dynamic> config(EditorController e) =>
        jsonDecode(utf8.decode(e.draft().files['config.json']!)) as Map<String, dynamic>;

    Future<void> waitForSearch(EditorController e) async {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      for (var i = 0; i < 20 && e.searching; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('the shipped themes have no weather; on needs a place first', () {
      final e = editor();
      expect(e.weatherLook.on, isFalse);
      expect(e.setWeatherOn(true), isFalse);
      expect(config(e).containsKey('weather_city'), isFalse);
      expect(fake.asked, isEmpty);
    });

    test('search, choose: only the place\'s name is written, and it passes the theme check', () async {
      final e = editor();
      e.searchPlaces('S');
      expect(e.searching, isFalse, reason: 'two letters at least');
      e.searchPlaces('Springfield');
      expect(e.searching, isTrue);
      await waitForSearch(e);
      expect(e.places, hasLength(10));
      expect(fake.asked, ['Springfield']);
      await e.choosePlace(e.places.firstWhere((p) => p.admin1 == 'Oregon'));
      expect(e.weatherLook.city, 'Springfield, Oregon, United States');
      expect(e.places, isEmpty);
      final sent = config(e);
      expect(sent['weather_city'], 'Springfield, Oregon, United States');
      // Nothing else about the place: no latitude, longitude or key of any kind.
      final before = jsonDecode(utf8.decode(env.themes.first.files['config.json']!)) as Map<String, dynamic>;
      expect(sent.keys.toSet().difference(before.keys.toSet()), {'weather_city'});
      expect(ThemePack.knownKeys, contains('weather_city'));
      expect(e.draft().check(), isEmpty);
      // Off, and on again with the same place, without asking again.
      expect(e.setWeatherOn(false), isTrue);
      expect(config(e).containsKey('weather_city'), isFalse, reason: 'the theme has none, so off writes nothing');
      expect(e.setWeatherOn(true), isTrue);
      expect(config(e)['weather_city'], 'Springfield, Oregon, United States');
    });

    test('a theme with a place of its own is turned off with an empty name', () {
      final c = EditorController(
        SetupController(
          SetupEnvironment(
            supportFolder: env.supportFolder,
            secrets: env.secrets,
            launcher: env.launcher,
            launcherApk: env.launcherApk,
            themes: [
              ThemePack(env.themes.first.manifest, {
                ...env.themes.first.files,
                'config.json': Uint8List.fromList(
                  utf8.encode(
                    jsonEncode({
                      ...jsonDecode(utf8.decode(env.themes.first.files['config.json']!)) as Map,
                      'weather_city': 'Delhi, National Capital Territory of Delhi, India',
                    }),
                  ),
                ),
              }),
            ],
          ),
        )..openDemo(),
      );
      expect(c.weatherLook.on, isTrue);
      c.setWeatherOn(false);
      expect(config(c)['weather_city'], '');
      c.setWeatherOn(true);
      expect(config(c)['weather_city'], 'Delhi, National Capital Territory of Delhi, India');
    });

    test('the double clock: no screensaver clock under a big Home clock, and a way out of a theme with both', () {
      EditorController themed(Map<String, Object?> extra) => EditorController(
        SetupController(
          SetupEnvironment(
            supportFolder: env.supportFolder,
            secrets: env.secrets,
            launcher: env.launcher,
            launcherApk: env.launcherApk,
            themes: [
              ThemePack(env.themes.first.manifest, {
                ...env.themes.first.files,
                'config.json': Uint8List.fromList(
                  utf8.encode(
                    jsonEncode({...jsonDecode(utf8.decode(env.themes.first.files['config.json']!)) as Map, ...extra}),
                  ),
                ),
              }),
            ],
          ),
        )..openDemo(),
      );

      // The big clock on Home, the screensaver on the wallpaper: its clock can't be chosen, nor the weather under it.
      final e = themed({'big_clock': true, 'idle_fade_minutes': 5, 'screensaver': 'wallpaper'});
      expect(e.saverClockBlocked, isTrue);
      expect(e.doubleClock, isFalse);
      e.setSaverShows(SaverShows.clock);
      expect(config(e)['screensaver'], 'wallpaper');
      e.setSaverWeather(true);
      expect(config(e)['screensaver'], 'wallpaper');
      // The small clock again: the screensaver's clock is back.
      e.setBigClock(false);
      expect(e.saverClockBlocked, isFalse);
      e.setSaverShows(SaverShows.clock);
      expect(config(e)['screensaver'], 'clock');

      // A theme with both, with the weather too: Use the wallpaper instead.
      final both = themed({'big_clock': true, 'idle_fade_minutes': 5, 'screensaver': 'clock_weather'});
      expect(both.doubleClock, isTrue);
      both.useWallpaperSaver();
      expect(config(both)['screensaver'], 'wallpaper');
      expect(both.doubleClock, isFalse);
      expect(both.draft().check(), isEmpty);
      // A screensaver that is off never shows its clock.
      expect(themed({'big_clock': true, 'idle_fade_minutes': 0, 'screensaver': 'clock'}).doubleClock, isFalse);
    });

    test('neither what was typed nor the place chosen goes to the log', () async {
      final e = editor();
      e.searchPlaces('Delhi');
      await waitForSearch(e);
      await e.choosePlace(e.places.firstWhere((p) => p.country == 'Canada'));
      expect(e.weatherLook.city, 'Delhi, Ontario, Canada');
      final log = e.setup.log.lines.join('\n');
      expect(log, contains('weather: a place chosen'));
      expect(log.toLowerCase(), isNot(contains('delhi')));
      expect(log.toLowerCase(), isNot(contains('ontario')));
    });

    test('a search that fails says so in words; one that finds nothing too', () async {
      final e = editor();
      fake.answer = (_) => throw const PlaceSearchFailed('Open-Meteo couldn\'t be reached.');
      e.searchPlaces('Pune');
      await waitForSearch(e);
      expect(e.placeProblem, 'Open-Meteo couldn\'t be reached.');
      fake.answer = (_) => const [];
      e.searchPlaces('Qwxz');
      await waitForSearch(e);
      expect(e.placeProblem, contains('No place called "Qwxz"'));
      expect(e.weatherLook.on, isFalse);
    });

    test('on the screensaver: only while it shows the big clock', () async {
      final e = editor();
      e.searchPlaces('Springfield');
      await waitForSearch(e);
      await e.choosePlace(e.places.first);
      e.setSaverWeather(true);
      expect(config(e).containsKey('screensaver'), isFalse, reason: 'the screensaver shows the wallpaper');
      e
        ..setSaverOn(true)
        ..setSaverShows(SaverShows.clock)
        ..setSaverWeather(true);
      expect(config(e)['screensaver'], 'clock_weather');
      expect(e.saverLook.shows, SaverShows.clock);
      e.setSaverWeather(false);
      expect(config(e)['screensaver'], 'clock');
    });
  });
}
