// TV Monitor's bars: the used part is really drawn. Not a golden, so CI runs it on Linux too.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/editor/monitor_page.dart';
import 'package:tvsetup/ui/tokens.dart';

void main() {
  Future<(Rect track, Rect fill)> pump(WidgetTester t, double used) async {
    await t.pumpWidget(Center(child: SizedBox(width: 400, child: Meter(used))));
    final fill = find.descendant(of: find.byKey(Meter.fillKey), matching: find.byType(DecoratedBox));
    return (t.getRect(find.byKey(Meter.fillKey)), t.getRect(fill));
  }

  testWidgets('the fill is as tall as the track, starts at its left and is as wide as the used part', (t) async {
    for (final (used, width) in [(0.0, 0.0), (0.25, 100.0), (0.65, 260.0), (1.0, 400.0), (1.4, 400.0)]) {
      final (track, fill) = await pump(t, used);
      expect(track.width, 400);
      expect(fill.height, track.height, reason: '$used');
      expect(fill.height, greaterThan(0));
      expect(fill.left, track.left, reason: '$used');
      expect(fill.width, closeTo(width, 0.01), reason: '$used');
    }
  });

  test('white up to 80 %, amber above it, red above 90 %', () {
    expect(Meter.colorFor(0.65), Palette.white);
    expect(Meter.colorFor(0.8), Palette.white);
    expect(Meter.colorFor(0.81), Palette.meterAmber);
    expect(Meter.colorFor(0.9), Palette.meterAmber);
    expect(Meter.colorFor(0.91), Palette.meterRed);
  });
}
