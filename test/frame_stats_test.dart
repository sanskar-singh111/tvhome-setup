import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/core/setup_log.dart';
import 'package:tvsetup/platform/frame_stats.dart';

void main() {
  test('a slow frame is put down to the last action before it', () {
    final f = FrameStats((_) {});
    f.note('theme: chose ruska', frame: 100);
    f.note('adjust dock_opacity = 60', frame: 140);
    expect(f.slowLine(120, 0.4, 3.0), isNull, reason: 'within 8 ms');
    expect(
      f.slowLine(120, 0.5, 27.2),
      'slow frame #120: 27.2 ms (build 0.5, raster 27.2), after "theme: chose ruska", 20 frames later',
    );
    expect(f.slowLine(141, 9.1, 2.0), contains('after "adjust dock_opacity = 60", 1 frames later'));
    expect(f.slowLine(140, 9.1, 2.0), contains('"theme: chose ruska"'), reason: 'an action follows its own frame');
    expect(FrameStats((_) {}).slowLine(5, 0, 12), endsWith('no action before it'));
  });

  test('log lines, and marks that aren\'t written down, reach the frame stats as actions', () {
    final log = SetupLog();
    final seen = <String>[];
    log.onAdd = seen.add;
    log.add('editor: opened');
    log.mark('adjust columns = 6');
    expect(seen, ['editor: opened', 'adjust columns = 6']);
    expect(log.lines.where((l) => l.contains('adjust')), isEmpty, reason: 'marks are not in the exported log');
  });
}
