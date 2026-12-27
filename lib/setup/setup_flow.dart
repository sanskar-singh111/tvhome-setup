// The setup screen: one centred glass card per step over the wallpaper, and the dotted path on the left climbing as
// steps finish. A new card fades in and settles up 12 px (260 ms); the old one only fades out, faster (170 ms).
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/theme_pack.dart';
import '../ui/form_factor.dart';
import '../ui/motion.dart';
import '../ui/dotted_path.dart';
import '../ui/tokens.dart';
import 'setup_controller.dart';
import 'step_bar.dart';
import 'steps/allow_on_tv.dart';
import 'steps/done.dart';
import 'steps/find_tv.dart';
import 'steps/installing.dart';
import 'steps/model_check.dart';
import 'steps/review_changes.dart';
import 'steps/your_tvs.dart';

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
        final phone = FormFactor.of(context).isPhone;
        // Choosing among saved TVs isn't a step of setup: the same card, without the path beside it.
        if (c.picking) {
          return Padding(
            padding: phone
                ? const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m)
                : const EdgeInsets.symmetric(vertical: Space.xl, horizontal: Space.l),
            child: Center(
              child: _StepSwitcher(
                stepKey: 'your-tvs',
                fill: phone,
                child: YourTvs(c: c),
              ),
            ),
          );
        }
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
        // A phone: the step bar across the top and the card filling the rest of the screen.
        if (phone) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StepBar(
                  steps: [for (final s in SetupStep.values) s.label],
                  current: current.clamp(0, SetupStep.values.length - 1),
                ),
                const SizedBox(height: Space.m),
                Expanded(
                  child: _StepSwitcher(stepKey: c.step, fill: true, child: card),
                ),
              ],
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth, h = box.maxHeight;
            // The card is centred in the window. The path lives in the space to its left, a fixed gap away, and
            // grows and shrinks with the window.
            final k = math.min(w / 1440, h / 900).clamp(0.8, 1.2);
            final cardW = math.min(Sizes.stepCard, w - 2 * Space.l);
            final gap = 40 * k;
            final room = (w - cardW) / 2 - gap - Space.l;
            final pathW = math.min(240 * k, room);
            final pathH = (h * 0.62).clamp(320.0, 640.0);
            final labels = pathW >= 150 * k;
            return Stack(
              children: [
                if (pathW >= 44)
                  Positioned(
                    left: (w - cardW) / 2 - gap - pathW,
                    top: (h - pathH) / 2,
                    width: pathW,
                    height: pathH,
                    child: Semantics(
                      label: 'Step ${c.step.index + 1} of ${SetupStep.values.length}, ${c.step.label}',
                      child: DottedPath(
                        steps: [for (final s in SetupStep.values) s.label],
                        current: current.clamp(0, SetupStep.values.length - 1),
                        showLabels: labels,
                        scale: k,
                      ),
                    ),
                  ),
                // The card gets the window's height less a margin; StepCard scrolls its own content inside that, so
                // its buttons never leave the screen.
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: h < 760 ? Space.xl : Space.xxxl, horizontal: Space.l),
                    child: Center(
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
  const _StepSwitcher({required this.stepKey, required this.child, this.fill = false});
  final Object stepKey;
  final Widget child;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final moves = Motion.moves(context);
    return AnimatedSwitcher(
      duration: Motion.fade(context, Motion.enter),
      reverseDuration: Motion.fade(context, Motion.exit),
      switchInCurve: Motion.curve,
      switchOutCurve: Curves.easeIn,
      // On a phone the card fills the space; in the wide layout it keeps its own size, centred.
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        fit: fill ? StackFit.expand : StackFit.loose,
        children: [...previous, ?current],
      ),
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
