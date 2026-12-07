// How the launcher shows the weather (launcher 2.9: Weather.java, WeatherIcon.java, BigClock.java and
// MainActivity.addWeather), for the Weather page and the mini TV.
//
// One key: weather_city ("" by default, which is off and never touches the network), a place's name as "City" or
// "City, Region, Country". The launcher looks the first part up with Open-Meteo's geocoding (free, no key), takes the
// result whose region or country holds every other part (else the first), and keeps that place's latitude and
// longitude on the TV. The temperature comes from Open-Meteo too, always in Celsius: the launcher has no key for
// Fahrenheit and none for where the weather sits. It is shown
//   - beside the small clock, after the time and AM/PM: an outline icon (26 dp) and "24°C" in Outfit Light 24 sp;
//   - on the big clock's line, after the date: the icon (19 dp) and "24° Partly cloudy" in Inter 17 sp;
//   - under the screensaver's clock with screensaver "clock_weather": the icon (40 dp) and "24°C" at 36 sp.
// The place's name is never shown. The mini TV shows a fixed sample, never a reading: nothing here asks for the weather.
import 'dart:math' as math;
import 'dart:ui';

abstract final class WeatherKeys {
  static const city = 'weather_city';

  /// The screensaver's mode with the weather under its clock (Screensaver.CLOCK_WEATHER).
  static const saverMode = 'clock_weather';
}

/// What the theme says about the weather.
class WeatherLook {
  const WeatherLook({this.city = ''});

  /// weather_city as the launcher reads it (Config.string, trimmed); empty is off.
  final String city;

  bool get on => city.isNotEmpty;

  factory WeatherLook.fromConfig(Map<String, Object?> c) {
    final v = c[WeatherKeys.city];
    return WeatherLook(city: v is String ? v.trim() : '');
  }

  @override
  bool operator ==(Object other) => other is WeatherLook && other.city == city;

  @override
  int get hashCode => city.hashCode;
}

/// WeatherIcon's kinds.
enum WeatherKind { clearDay, clearNight, partlyDay, partlyNight, cloudy, fog, rain, snow, storm, haze }

/// WeatherIcon.forCode: the icon for a WMO weather code as Open-Meteo reports it.
WeatherKind weatherKindFor(int code, {required bool day}) {
  if (code == 0) return day ? WeatherKind.clearDay : WeatherKind.clearNight;
  if (code == 1 || code == 2) return day ? WeatherKind.partlyDay : WeatherKind.partlyNight;
  if (code == 45 || code == 48) return WeatherKind.fog;
  if (code >= 51 && code <= 67 || code >= 80 && code <= 82) return WeatherKind.rain;
  if (code >= 71 && code <= 77 || code == 85 || code == 86) return WeatherKind.snow;
  if (code >= 95 && code <= 99) return WeatherKind.storm;
  return WeatherKind.cloudy;
}

/// Weather.condition: the condition in words, empty when the code isn't known.
String weatherCondition(int code) {
  if (code == 0) return 'Clear';
  if (code == 1) return 'Mostly clear';
  if (code == 2) return 'Partly cloudy';
  if (code == 3) return 'Cloudy';
  if (code == 45 || code == 48) return 'Fog';
  if (code >= 51 && code <= 57) return 'Drizzle';
  if (code >= 61 && code <= 67) return 'Rain';
  if (code >= 71 && code <= 77) return 'Snow';
  if (code >= 80 && code <= 82) return 'Showers';
  if (code == 85 || code == 86) return 'Snow showers';
  if (code == 95) return 'Thunderstorm';
  if (code == 96 || code == 99) return 'Thunderstorm with hail';
  return '';
}

/// Every word the big clock's line can say: each condition, and Weather.HAZY.
const weatherWords = [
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
  'Hazy',
];

/// BigClock.line: "24° Partly cloudy", or "24°" when the condition isn't known.
String bigClockWeatherLine(int celsius, String condition) => '$celsius°${condition.isEmpty ? '' : ' $condition'}';

/// R.string.weather_celsius, beside the small clock and on the screensaver: "24°C".
String celsiusText(int celsius) => '$celsius°C';

/// The reading the mini TV shows: a mild, partly cloudy day. Fixed, so nothing asks for the weather.
const sampleWeather = (celsius: 24, code: 2, day: true);

/// WeatherIcon.draw: a thin outline in [bounds] (a square in the middle of it), strokes 7 % of its size.
void paintWeatherIcon(Canvas canvas, Rect bounds, WeatherKind kind, {Color color = const Color(0xFFFFFFFF)}) {
  final s = math.min(bounds.width, bounds.height);
  if (s <= 0) return;
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = color
    ..isAntiAlias = true
    ..strokeWidth = math.max(1.5, s * 0.07);
  canvas.save();
  canvas.translate(bounds.left + (bounds.width - s) / 2, bounds.top + (bounds.height - s) / 2);
  switch (kind) {
    case WeatherKind.clearDay:
      _sun(canvas, paint, s * 0.5, s * 0.5, s * 0.2, s);
    case WeatherKind.clearNight:
      _moon(canvas, paint, s * 0.5, s * 0.5, s * 0.3);
    case WeatherKind.partlyDay:
      _sun(canvas, paint, s * 0.36, s * 0.36, s * 0.14, s * 0.7);
      _cloud(canvas, paint, s, s * 0.14);
    case WeatherKind.partlyNight:
      _moon(canvas, paint, s * 0.36, s * 0.34, s * 0.2);
      _cloud(canvas, paint, s, s * 0.14);
    case WeatherKind.fog:
      for (var i = 0; i < 3; i++) {
        final y = s * (0.32 + i * 0.18), inset = i == 1 ? 0.1 : 0.18;
        canvas.drawLine(Offset(s * inset, y), Offset(s * (1 - inset), y), paint);
      }
    case WeatherKind.haze:
      for (var i = 0; i < 3; i++) {
        final y = s * (0.32 + i * 0.18), inset = i == 1 ? 0.1 : 0.18, wide = s * (1 - 2 * inset), bend = s * 0.07;
        final path = Path()
          ..moveTo(s * inset, y)
          ..cubicTo(s * inset + wide / 3, y - bend * 2, s * inset + wide * 2 / 3, y + bend * 2, s * (1 - inset), y);
        canvas.drawPath(path, paint);
      }
    case WeatherKind.rain:
      _cloud(canvas, paint, s, -s * 0.1);
      for (var i = 0; i < 3; i++) {
        final x = s * (0.34 + i * 0.16);
        canvas.drawLine(Offset(x, s * 0.7), Offset(x - s * 0.06, s * 0.86), paint);
      }
    case WeatherKind.snow:
      _cloud(canvas, paint, s, -s * 0.1);
      paint.style = PaintingStyle.fill;
      for (var i = 0; i < 3; i++) {
        canvas.drawCircle(Offset(s * (0.34 + i * 0.16), s * (i == 1 ? 0.84 : 0.76)), s * 0.04, paint);
      }
      paint.style = PaintingStyle.stroke;
    case WeatherKind.storm:
      _cloud(canvas, paint, s, -s * 0.1);
      canvas.drawPath(
        Path()
          ..moveTo(s * 0.54, s * 0.6)
          ..lineTo(s * 0.44, s * 0.76)
          ..lineTo(s * 0.56, s * 0.76)
          ..lineTo(s * 0.46, s * 0.92),
        paint,
      );
    case WeatherKind.cloudy:
      _cloud(canvas, paint, s, 0);
  }
  canvas.restore();
}

double _rad(double degrees) => degrees * math.pi / 180;

void _sun(Canvas canvas, Paint paint, double cx, double cy, double r, double size) {
  canvas.drawCircle(Offset(cx, cy), r, paint);
  final inner = r + size * 0.09, outer = r + size * 0.19;
  for (var i = 0; i < 8; i++) {
    final a = math.pi / 4 * i, dx = math.cos(a), dy = math.sin(a);
    canvas.drawLine(Offset(cx + dx * inner, cy + dy * inner), Offset(cx + dx * outer, cy + dy * outer), paint);
  }
}

/// A crescent: the outer arc of one circle closed by the inner arc of a second one shifted up and right.
void _moon(Canvas canvas, Paint paint, double cx, double cy, double r) {
  final d = r * 0.55;
  final path = Path()
    ..arcTo(Rect.fromLTRB(cx - r, cy - r, cx + r, cy + r), _rad(-40), _rad(260), true)
    ..arcTo(Rect.fromLTRB(cx - r + d, cy - r - d * 0.5, cx + r + d, cy + r - d * 0.5), _rad(160), _rad(-230), false)
    ..close();
  canvas.drawPath(path, paint);
}

/// A cloud along the lower half, shifted down by [dy] (negative raises it, to leave room for rain under it).
void _cloud(Canvas canvas, Paint paint, double s, double dy) {
  final base = s * 0.78 + dy;
  final path = Path()
    ..moveTo(s * 0.3, base)
    ..arcTo(Rect.fromLTRB(s * 0.14, base - s * 0.3, s * 0.44, base), _rad(90), _rad(180), false)
    ..arcTo(Rect.fromLTRB(s * 0.3, base - s * 0.46, s * 0.66, base - s * 0.1), _rad(190), _rad(160), false)
    ..arcTo(Rect.fromLTRB(s * 0.58, base - s * 0.3, s * 0.88, base), _rad(270), _rad(180), false)
    ..close();
  canvas.drawPath(path, paint);
}
