// Motion rules: only transform and opacity, one curve, UI animations under 300 ms, exits faster than enters, no bounce
// except a drag release, and nothing that moves when the OS asks for reduced motion.
import 'package:flutter/widgets.dart';

import 'a11y.dart';

abstract final class Motion {
  /// cubic-bezier(0.23, 1, 0.32, 1): a quick start that settles softly.
  static const curve = Cubic(0.23, 1, 0.32, 1);

  /// The only springy motion allowed, for letting go of something dragged.
  static const dragRelease = Curves.easeOutBack;

  static const press = Duration(milliseconds: 140);
  static const pressScale = 0.97;

  static const enter = Duration(milliseconds: 260);
  static const exit = Duration(milliseconds: 170);
  static const quick = Duration(milliseconds: 160);

  /// How far a step card travels while it fades in. Small, so it reads as settling rather than sliding.
  static const enterOffset = 12.0;
  static const dialogStartScale = 0.96;

  /// The wallpaper crossfade when the theme changes. Opacity only, and the one animation allowed past 300 ms.
  static const themeCrossfade = Duration(milliseconds: 420);

  /// Every UI duration goes through here: zero when the OS asks for reduced motion.
  static Duration of(BuildContext context, Duration d) => A11y.of(context).reduceMotion ? Duration.zero : d;

  /// Opacity fades stay under reduced motion (they don't move anything), but shorter.
  static Duration fade(BuildContext context, Duration d) =>
      A11y.of(context).reduceMotion ? Duration(milliseconds: (d.inMilliseconds * 0.5).round()) : d;

  /// Whether transforms (scale, slide) may run at all.
  static bool moves(BuildContext context) => !A11y.of(context).reduceMotion;
}
