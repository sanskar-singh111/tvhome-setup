// Gets the Night Wave drawn in a widget test. Its layers and blurred copy are rendered from timers, and image renders
// started that way never finish under the test clock, so the test renders them in real time instead and then lets
// the page fade in.
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/ui/night_wave.dart';

Future<void> waitForNightWave(WidgetTester t) async {
  await t.pump();
  final wave = find.byType(NightWave);
  if (wave.evaluate().isEmpty) return; // the editor has no Night Wave
  final state = t.state<NightWaveState>(wave);
  if (!state.ready) await t.runAsync(state.debugPrepare);
  if (!state.ready) throw StateError('the Night Wave never finished drawing its layers');
  await t.pump();
  await t.pump(const Duration(milliseconds: 400)); // the fade-in
}
