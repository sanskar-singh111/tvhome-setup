// The setup screen: one centred glass card per step over the wallpaper, and the dotted path on the left climbing as
// steps finish. A new card fades in and settles up 12 px (260 ms); the old one only fades out, faster (170 ms).
import 'package:flutter/widgets.dart';

import '../core/theme_pack.dart';
import '../ui/motion.dart';
import '../ui/dotted_path.dart';
import '../ui/tokens.dart';
import 'setup_controller.dart';
import 'steps/allow_on_tv.dart';
import 'steps/done.dart';
import 'steps/find_tv.dart';
import 'steps/installing.dart';
import 'steps/model_check.dart';
import 'steps/review_changes.dart';

class SetupFlow extends StatelessWidget {
  const SetupFlow({
    super.key,
    required this.c,
    required this.wallpaperOf,
    required this.onExportLog,
    required this.onFinish,
  });

  final SetupController c;
  final ImageProvider Function(ThemePack) wallpaperOf;
  final VoidCallback onExportLog;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final card = switch (c.step) {
          SetupStep.findTv => FindTvStep(c: c),
          SetupStep.allow => AllowStep(c: c),
          SetupStep.modelCheck => ModelCheckStep(c: c),
          SetupStep.review => ReviewStep(c: c, wallpaperOf: wallpaperOf),
          SetupStep.installing => InstallingStep(c: c, onExportLog: onExportLog),
          SetupStep.done => DoneStep(c: c, onExportLog: onExportLog, onFinish: onFinish),
        };
        // The path counts a step as finished once the next one is showing; Done counts as reached.
        final current = c.step == SetupStep.installing && c.installFinished ? c.step.index + 1 : c.step.index;
        return LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 1000;
            return Stack(
              children: [
                Positioned(
                  left: wide ? Space.xxxl : Space.l,
                  top: box.maxHeight * 0.14,
                  bottom: box.maxHeight * 0.14,
                  width: wide ? 200 : 60,
                  child: Semantics(
                    label: 'Step ${c.step.index + 1} of ${SetupStep.values.length}, ${c.step.label}',
                    child: DottedPath(
                      steps: [for (final s in SetupStep.values) s.label],
                      current: current.clamp(0, SetupStep.values.length - 1),
                      showLabels: wide,
                    ),
                  ),
                ),
                Positioned.fill(
                  left: wide ? 260 : 90,
                  right: wide ? 120 : Space.l,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: Space.xxxl),
                      child: _StepSwitcher(stepKey: c.step, child: card),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _StepSwitcher extends StatelessWidget {
  const _StepSwitcher({required this.stepKey, required this.child});
  final Object stepKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final moves = Motion.moves(context);
    return AnimatedSwitcher(
      duration: Motion.fade(context, Motion.enter),
      reverseDuration: Motion.fade(context, Motion.exit),
      switchInCurve: Motion.curve,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.center, children: [...previous, ?current]),
      transitionBuilder: (child, animation) {
        final entering = child.key == ValueKey(stepKey);
        Widget out = FadeTransition(opacity: animation, child: child);
        if (moves && entering) {
          out = AnimatedBuilder(
            animation: animation,
            builder: (context, c) =>
                Transform.translate(offset: Offset(0, (1 - animation.value) * Motion.enterOffset), child: c),
            child: out,
          );
        }
        return out;
      },
      child: KeyedSubtree(key: ValueKey(stepKey), child: child),
    );
  }
}
