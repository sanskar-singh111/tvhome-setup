// Finding a place for the weather by name, the way the launcher will (Weather.java, launcher 2.9). No GPS and no
// location of this device: only the words typed are sent, to Open-Meteo's geocoding, the free service with no key
// that the launcher itself asks.
//
// The launcher keeps one thing, weather_city, a name like "New Delhi, Delhi, India". On the TV it looks up the part
// before the first comma (count=10, language=en) and takes the first result whose region or country holds every
// other part, else the first result. So a place picked here is written as a name, and that name is checked by doing
// the launcher's own lookup and match: only a name that leads the TV to the same place is used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One geocoding result.
class WeatherPlace {
  const WeatherPlace({
    required this.name,
    this.admin1 = '',
    this.admin2 = '',
    this.country = '',
    this.countryCode = '',
    required this.latitude,
    required this.longitude,
  });

  final String name, admin1, admin2, country, countryCode;
  final double latitude, longitude;

  /// "Delhi, India": where it is, for a result's second line.
  String get where => [admin1, country].where((s) => s.isNotEmpty && s != name).join(', ');

  /// The same spot as [o], to the four decimals the launcher keeps.
  bool sameAs(WeatherPlace o) =>
      (latitude - o.latitude).abs() < 0.00005 && (longitude - o.longitude).abs() < 0.00005 && name == o.name;

  static WeatherPlace? fromJson(Object? j) {
    if (j is! Map) return null;
    final lat = j['latitude'], lon = j['longitude'], name = j['name'];
    if (lat is! num || lon is! num || name is! String || name.trim().isEmpty) return null;
    String s(String k) => j[k] is String ? (j[k] as String).trim() : '';
    return WeatherPlace(
      name: name.trim(),
      admin1: s('admin1'),
      admin2: s('admin2'),
      country: s('country'),
      countryCode: s('country_code'),
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
    );
  }

  @override
  String toString() => 'WeatherPlace($name, $where)';
}

/// The results in a geocoding answer, in its order; none when it has none.
List<WeatherPlace> parsePlaces(String json) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return const [];
  }
  final results = decoded is Map ? decoded['results'] : null;
  if (results is! List) return const [];
  return [for (final r in results) ?WeatherPlace.fromJson(r)];
}

/// Weather.place: the result the launcher takes for [city], or null when there are none.
WeatherPlace? launcherPick(List<WeatherPlace> results, String city) {
  if (results.isEmpty) return null;
  final parts = city.split(',');
  for (final r in results) {
    final where = '${r.admin1} ${r.admin2} ${r.country} ${r.countryCode}'.toLowerCase();
    var all = true;
    for (var p = 1; p < parts.length; p++) {
      if (!where.contains(parts[p].trim().toLowerCase())) all = false;
    }
    if (all) return r;
  }
  return results.first;
}

/// What the launcher looks up for [city]: the part before the first comma.
String lookupName(String city) => city.split(',').first.trim();

/// Looks places up by name.
typedef PlaceSearch = Future<List<WeatherPlace>> Function(String name);

/// Why a search found nothing it could use, in words.
class PlaceSearchFailed implements Exception {
  const PlaceSearchFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Open-Meteo's geocoding, asked exactly as the launcher asks it.
class OpenMeteoPlaces {
  OpenMeteoPlaces({HttpClient? client}) : _client = client ?? HttpClient();
  final HttpClient _client;

  static Uri uriFor(String name) => Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
    'count': '10',
    'language': 'en',
    'format': 'json',
    'name': name,
  });

  Future<List<WeatherPlace>> search(String name) async {
    try {
      _client.connectionTimeout = const Duration(seconds: 10);
      final request = await _client.getUrl(uriFor(name)).timeout(const Duration(seconds: 10));
      final response = await request.close().timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw PlaceSearchFailed('Open-Meteo answered ${response.statusCode}. Try again in a moment.');
      }
      // The launcher reads at most 256 KB; so does this.
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        bytes.addAll(chunk);
        if (bytes.length > 256 * 1024) break;
      }
      return parsePlaces(utf8.decode(bytes, allowMalformed: true));
    } on PlaceSearchFailed {
      rethrow;
    } on TimeoutException {
      throw const PlaceSearchFailed('Open-Meteo didn\'t answer. Check this device is online and try again.');
    } on SocketException {
      throw const PlaceSearchFailed('Open-Meteo couldn\'t be reached. Check this device is online and try again.');
    } on HandshakeException {
      throw const PlaceSearchFailed('Open-Meteo couldn\'t be reached safely. Try again on another network.');
    } on HttpException {
      throw const PlaceSearchFailed('Open-Meteo couldn\'t be reached. Try again in a moment.');
    }
  }
}

/// The weather_city for [place] that leads the launcher to it: "Name, Region, Country" when that is enough, else with
/// the district too, else the name alone; each checked with [search] as the launcher would look it up. Null when no
/// name leads there (the launcher would take another place of that name).
Future<String?> cityFor(WeatherPlace place, PlaceSearch search) async {
  String join(List<String> parts) {
    final seen = <String>{};
    return [
      for (final p in parts)
        if (p.isNotEmpty && !p.contains(',') && seen.add(p.toLowerCase())) p,
    ].join(', ');
  }

  final candidates = <String>{
    join([place.name, place.admin1, place.country]),
    join([place.name, place.admin2, place.admin1, place.country]),
    join([place.name, place.admin1, place.countryCode]),
    place.name,
  };
  // The launcher looks up the name alone: one search answers for every candidate.
  final results = await search(place.name);
  for (final city in candidates) {
    if (city.isEmpty || lookupName(city) != place.name) continue;
    final pick = launcherPick(results, city);
    if (pick != null && pick.sameAs(place)) return city;
  }
  return null;
}
