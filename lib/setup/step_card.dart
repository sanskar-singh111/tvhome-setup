// Pieces every setup step uses: the centred glass card, a spinner, status marks and a check box.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../ui/form_factor.dart';
import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';

class StepCard extends StatelessWidget {
  const StepCard({super.key, required this.title, this.lead, required this.children, required this.actions});

  final String title;

  /// One or two sentences under the title.
  final String? lead;
  final List<Widget> children;
  final Widget actions;

  /// The title and lead stay at the top and the buttons at the bottom; when the window is too short for everything,
  /// only the step's own content scrolls between them, so Back and the next step are always on screen.
  ///
  /// On a phone the card fills the space it's given (the screen under the step bar), with a smaller title and
  /// padding; the content still scrolls between the title and the buttons.
  @override
  Widget build(BuildContext context) {
    final phone = FormFactor.of(context).isPhone;
    final pad = phone ? 24.0 : 32.0;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: phone ? double.infinity : Sizes.stepCard),
      // The right padding is split: 12 px for the card (4 on a phone), 20 px inside each part, so the scroll area's
      // thumb can sit in the margin beside the content instead of over it.
      child: Glass(
        padding: EdgeInsets.fromLTRB(pad, pad, pad - _ScrollArea.gutter, phone ? 20 : 28),
        child: Column(
          mainAxisSize: phone ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: _ScrollArea.gutter),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(header: true, child: Text(title, style: phone ? Type.titleCompact : Type.title)),
                  if (lead != null) ...[const SizedBox(height: Space.m), Text(lead!, style: Type.body)],
                ],
              ),
            ),
            SizedBox(height: phone ? Space.l : Space.xl),
            Flexible(
              fit: phone ? FlexFit.tight : FlexFit.loose,
              child: _ScrollArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: children,
                ),
              ),
            ),
            SizedBox(height: phone ? Space.l : Space.xl),
            Padding(
              padding: const EdgeInsets.only(right: _ScrollArea.gutter),
              child: actions,
            ),
          ],
        ),
      ),
    );
  }
}

/// Scrolls its child when it doesn't fit: the edge where more is hidden fades (top, bottom or both) and a slim thumb
/// shows in the margin beside it. Nothing fades and no thumb shows when it all fits. Wheel, trackpad, keys and focus
/// scroll it.
class _ScrollArea extends StatefulWidget {
  const _ScrollArea({required this.child});
  final Widget child;

  /// The margin on the right the thumb sits in.
  static const gutter = 20.0;

  @override
  State<_ScrollArea> createState() => _ScrollAreaState();
}

class _ScrollAreaState extends State<_ScrollArea> {
  final _controller = ScrollController();
  bool _above = false, _below = false;

  static const _fade = 28.0;

  bool _update(ScrollMetrics m) {
    final above = m.pixels > m.minScrollExtent + 0.5, below = m.pixels < m.maxScrollExtent - 0.5;
    if (above != _above || below != _below) {
      setState(() {
        _above = above;
        _below = below;
      });
    }
    return false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scroll = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _update(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _update(n.metrics),
        child: RawScrollbar(
          controller: _controller,
          thumbVisibility: _above || _below,
          thickness: 4,
          radius: const Radius.circular(2),
          crossAxisMargin: 8,
          thumbColor: const Color(0x66FFFFFF),
          child: SingleChildScrollView(
            controller: _controller,
            padding: const EdgeInsets.only(right: _ScrollArea.gutter),
            child: widget.child,
          ),
        ),
      ),
    );
    if (!_above && !_below) return scroll;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) {
        final a = _fade / math.max(r.height, 1);
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            _above ? const Color(0x00FFFFFF) : const Color(0xFFFFFFFF),
            const Color(0xFFFFFFFF),
            const Color(0xFFFFFFFF),
            _below ? const Color(0x00FFFFFF) : const Color(0xFFFFFFFF),
          ],
          stops: [0, a, 1 - a, 1],
        ).createShader(r);
      },
      child: scroll,
    );
  }
}

/// A small turning arc. Under reduced motion it stands still.
class Spinner extends StatefulWidget {
  const Spinner({super.key, this.size = 18});
  final double size;

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.moves(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Working',
    child: RotationTransition(
      turns: _c,
      child: CustomPaint(size: Size.square(widget.size), painter: _ArcPainter()),
    ),
  );
}

class _ArcPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height - 3);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, p..color = const Color(0x40FFFFFF));
    canvas.drawArc(r, -math.pi / 2, math.pi * 0.6, false, p..color = Palette.white);
  }

  @override
  bool shouldRepaint(_ArcPainter oldDelegate) => false;
}

/// A round mark for a line in a list: done, failed, limited, waiting.
class Mark extends StatelessWidget {
  const Mark.done({super.key}) : icon = AppIcons.check, filled = true;
  const Mark.problem({super.key}) : icon = AppIcons.warning, filled = false;
  const Mark.info({super.key}) : icon = AppIcons.info, filled = false;
  const Mark.waiting({super.key}) : icon = null, filled = false;

  final IconData? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    if (icon == null) {
      return Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Palette.pathTodo, width: 1.5),
          ),
        ),
      );
    }
    if (!filled) return Icon(icon, size: 22, color: Palette.white);
    return Container(
      width: 22,
      height: 22,
      decoration: const BoxDecoration(shape: BoxShape.circle, color: Palette.white),
      child: Icon(icon, size: 15, color: Palette.ink),
    );
  }
}

/// A line with a mark, a label and an optional detail under it.
class MarkLine extends StatelessWidget {
  const MarkLine({super.key, required this.mark, required this.title, this.detail});
  final Widget mark;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 22, height: 22, child: Center(child: mark)),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(title, style: Type.label),
                ),
                if (detail != null) ...[const SizedBox(height: 2), Text(detail!, style: Type.bodySmall)],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A check box with its label; the whole row is the target, at least 44 px tall.
class GlassCheck extends StatelessWidget {
  const GlassCheck({super.key, required this.value, required this.onChanged, required this.label});
  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: value,
      label: label,
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => onChanged(!value))},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(!value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Sizes.minTap),
            child: Row(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: value ? Palette.white : const Color(0x00000000),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: value ? Palette.white : Palette.outline, width: 1.5),
                  ),
                  child: AnimatedOpacity(
                    opacity: value ? 1 : 0,
                    duration: Motion.fade(context, Motion.quick),
                    child: const Icon(AppIcons.check, size: 15, color: Palette.ink),
                  ),
                ),
                const SizedBox(width: Space.m),
                Flexible(child: Text(label, style: Type.body)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A selectable card on a glass panel, with hover and press handled the same way as buttons.
class ChoiceCard extends StatefulWidget {
  const ChoiceCard({
    super.key,
    required this.child,
    required this.onTap,
    this.selected = false,
    this.padding = const EdgeInsets.all(Space.l),
    this.semanticLabel,
  });
  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;

  @override
  State<ChoiceCard> createState() => _ChoiceCardState();
}

class _ChoiceCardState extends State<ChoiceCard> {
  bool _down = false, _hover = false, _focus = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call())},
        child: GestureDetector(
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapCancel: () => setState(() => _down = false),
          onTapUp: enabled
              ? (_) {
                  setState(() => _down = false);
                  widget.onTap!();
                }
              : null,
          child: AnimatedScale(
            scale: _down && Motion.moves(context) ? Motion.pressScale : 1,
            duration: Motion.press,
            curve: Motion.curve,
            child: Stack(
              children: [
                GlassCard(selected: widget.selected || _focus, padding: widget.padding, child: widget.child),
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _hover && !widget.selected ? 1 : 0,
                      duration: Motion.fade(context, Motion.quick),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0x0FFFFFFF),
                          borderRadius: BorderRadius.circular(Radii.card),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
