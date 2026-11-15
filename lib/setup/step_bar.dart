// The phone's step list: one slim straight line across the top, a segment per step, with the current step's number and
// name above it. Finished segments are white at the path's finished strength, the current one full white, the rest the
// path's to-come colour. A segment changes by fading, never by moving.
import 'package:flutter/widgets.dart';

import '../ui/dotted_path.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';

class StepBar extends StatelessWidget {
  const StepBar({super.key, required this.steps, required this.current});

  final List<String> steps;

  /// The step being shown; the ones before it count as finished. Equal to [steps].length - 1 once Done is reached.
  final int current;

  @override
  Widget build(BuildContext context) {
    final i = current.clamp(0, steps.length - 1);
    return Semantics(
      label: 'Step ${i + 1} of ${steps.length}, ${steps[i]}',
      excludeSemantics: true,
      child: SizedBox(
        height: Sizes.stepBar,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.xs),
              child: Row(
                children: [
                  Text('Step ${i + 1} of ${steps.length}', style: Type.bodySmall.copyWith(shadows: _shadow)),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Text(
                      steps[i],
                      style: Type.label.copyWith(shadows: _shadow),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.s),
            Row(
              children: [
                for (var s = 0; s < steps.length; s++) ...[
                  if (s > 0) const SizedBox(width: Space.xs),
                  Expanded(child: _Segment(state: s < i ? _State.done : (s == i ? _State.current : _State.todo))),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  static const _shadow = DottedPath.labelShadows;
}

enum _State { done, current, todo }

class _Segment extends StatelessWidget {
  const _Segment({required this.state});
  final _State state;

  @override
  Widget build(BuildContext context) {
    final d = Motion.fade(context, Motion.enter);
    return SizedBox(
      height: Sizes.stepBarLine,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Palette.pathTodo),
          AnimatedOpacity(
            opacity: switch (state) {
              _State.done => DottedPath.finishedOpacity,
              _State.current => 1,
              _State.todo => 0,
            },
            duration: d,
            curve: Motion.curve,
            child: const ColoredBox(color: Palette.white),
          ),
        ],
      ),
    );
  }
}
