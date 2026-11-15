// A dialog over the page, which is blurred and dimmed behind it. Enters with opacity and a small scale over 260 ms,
// leaves faster with opacity alone.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'form_factor.dart';
import 'glass.dart';
import 'row_or_stack.dart';
import 'motion.dart';
import 'tokens.dart';

Future<T?> showGlassDialog<T>(BuildContext context, {required WidgetBuilder builder, bool dismissible = true}) {
  final reduce = !Motion.moves(context);
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      opaque: false,
      barrierDismissible: dismissible,
      barrierLabel: 'Close',
      barrierColor: const Color(0x00000000),
      transitionDuration: reduce ? const Duration(milliseconds: 130) : Motion.enter,
      reverseTransitionDuration: reduce ? const Duration(milliseconds: 90) : Motion.exit,
      pageBuilder: (context, _, _) => builder(context),
      transitionsBuilder: (context, animation, _, child) {
        final t = CurvedAnimation(parent: animation, curve: Motion.curve, reverseCurve: Curves.easeIn);
        return Stack(
          fit: StackFit.expand,
          children: [
            // The page behind: blurred, then dimmed. Fades as one layer.
            FadeTransition(
              opacity: t,
              child: GestureDetector(
                onTap: dismissible ? () => Navigator.of(context).maybePop() : null,
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: Sizes.dialogBlur, sigmaY: Sizes.dialogBlur),
                  child: const ColoredBox(color: Palette.scrim),
                ),
              ),
            ),
            FadeTransition(
              opacity: t,
              child: ScaleTransition(
                // Leaving uses opacity only, so the dialog doesn't shrink on its way out.
                scale: reduce || animation.status == AnimationStatus.reverse
                    ? const AlwaysStoppedAnimation(1.0)
                    : Tween(begin: Motion.dialogStartScale, end: 1.0).animate(t),
                child: child,
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// The standard dialog body: a glass panel with a title, a message and a row of buttons.
class GlassDialog extends StatelessWidget {
  const GlassDialog({super.key, required this.title, required this.body, required this.actions, this.width = 480});
  final String title;
  final Widget body;
  final List<Widget> actions;
  final double width;

  @override
  Widget build(BuildContext context) {
    final phone = FormFactor.of(context).isPhone;
    return Center(
      child: Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        namesRoute: true,
        label: title,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width),
          child: Padding(
            padding: EdgeInsets.all(phone ? Space.l : Space.xl),
            child: Glass(
              opacity: Palette.glassOpacityMax,
              padding: EdgeInsets.all(phone ? Space.xl : 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Type.heading.copyWith(fontSize: 24)),
                  const SizedBox(height: Space.m),
                  // A phone's screen may be shorter than the message: it scrolls, the buttons stay.
                  if (phone)
                    Flexible(
                      child: SingleChildScrollView(
                        child: DefaultTextStyle(style: Type.body, child: body),
                      ),
                    )
                  else
                    DefaultTextStyle(style: Type.body, child: body),
                  const SizedBox(height: Space.xl),
                  if (phone)
                    RowOrStack(gap: Space.m, stackGap: Space.s, children: actions)
                  else
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        for (var i = 0; i < actions.length; i++) ...[
                          if (i > 0) const SizedBox(width: Space.m),
                          actions[i],
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
