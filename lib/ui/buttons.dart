// Buttons: primary is solid white with dark text, secondary is a white 38% outline, danger is #B3261E (only Undo
// everything's confirm). At least 44 px tall, radius 12, never a pill; the three-dots button is a 44 px circle of glass. Press scales to 0.97 over 140 ms; hover and press
// show as an overlay fading in, so nothing but opacity and scale ever animates.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'icons.dart';
import 'form_factor.dart';
import 'glass.dart';
import 'motion.dart';
import 'row_or_stack.dart';
import 'tokens.dart';

enum ButtonKind { primary, secondary, danger, dots }

class AppButton extends StatefulWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = ButtonKind.primary,
    this.icon,
    this.expand = false,
    this.autofocus = false,
    this.iconOnly = false,
  });

  const AppButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = false,
    this.autofocus = false,
    this.iconOnly = false,
  }) : kind = ButtonKind.secondary;

  const AppButton.danger({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = false,
    this.autofocus = false,
    this.iconOnly = false,
  }) : kind = ButtonKind.danger;

  /// Three white dots on a circle of glass, for what else there is to do here. [label] is what screen readers say.
  const AppButton.dots({super.key, required this.label, required this.onPressed, this.autofocus = false})
    : kind = ButtonKind.dots,
      icon = null,
      expand = false,
      iconOnly = true;

  final String label;

  /// Null shows the button disabled.
  final VoidCallback? onPressed;
  final ButtonKind kind;

  /// A line icon from [AppIcons]; drawn in the label's colour.
  final IconData? icon;
  final bool expand;
  final bool autofocus;

  /// Shows only [icon], in a 44 px square; [label] is still what screen readers say.
  final bool iconOnly;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _hover = false, _down = false, _focused = false;

  bool get _enabled => widget.onPressed != null;

  void _activate() {
    if (!_enabled) return;
    HapticFeedback.selectionClick();
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final (fill, text, border, overlay) = switch (widget.kind) {
      ButtonKind.primary => (Palette.white, Palette.ink, null, const Color(0x14000000)),
      ButtonKind.secondary => (null, Palette.white, Palette.outline, const Color(0x14FFFFFF)),
      ButtonKind.danger => (Palette.danger, Palette.white, null, const Color(0x1AFFFFFF)),
      ButtonKind.dots => (null, Palette.white, null, const Color(0x1AFFFFFF)),
    };
    final dots = widget.kind == ButtonKind.dots;
    final radius = dots ? Sizes.minTap / 2 : Radii.button;
    final shape = BorderRadius.circular(radius);
    final style = Type.button.copyWith(color: text);

    Widget label = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.icon != null) ...[Icon(widget.icon, size: 18, color: text), const SizedBox(width: Space.s)],
        Flexible(
          child: Text(widget.label, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );

    Widget body = ConstrainedBox(
      constraints: BoxConstraints(minHeight: Sizes.minTap, minWidth: widget.iconOnly ? Sizes.minTap : 96),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: shape,
          border: border == null ? null : Border.all(color: border, width: 1),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: _enabled && (_hover || _down) ? 1 : 0,
                duration: Motion.fade(context, Motion.quick),
                curve: Motion.curve,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: overlay, borderRadius: shape),
                ),
              ),
            ),
            dots
                ? const CustomPaint(size: Size(20, 4), painter: _Dots())
                : widget.iconOnly
                ? Icon(widget.icon, size: 20, color: text)
                : Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12), child: label),
          ],
        ),
      ),
    );

    if (dots) body = GlassChip(radius: radius, border: false, child: body);

    // The focus ring sits outside the button so focusing never moves the layout.
    body = Stack(
      // Passthrough, so an expanded button really fills its width.
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        body,
        Positioned.fill(
          left: -3,
          top: -3,
          right: -3,
          bottom: -3,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _focused ? 1 : 0,
              duration: Motion.fade(context, Motion.quick),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius + 3),
                  border: Border.all(color: Palette.focusRing, width: 2),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    body = AnimatedScale(
      scale: _down && Motion.moves(context) ? Motion.pressScale : 1,
      duration: Motion.press,
      curve: Motion.curve,
      child: AnimatedOpacity(
        opacity: _enabled ? 1 : Palette.disabledOpacity,
        duration: Motion.fade(context, Motion.quick),
        child: body,
      ),
    );

    if (widget.expand) body = SizedBox(width: double.infinity, child: body);

    return Semantics(
      // A node of its own with its own tap, so inside something that can be tapped too (the phone's sheet header) it
      // stays a button to a screen reader.
      container: true,
      button: true,
      enabled: _enabled,
      label: widget.label,
      onTap: _enabled ? _activate : null,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: _enabled,
        autofocus: widget.autofocus,
        mouseCursor: _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _activate())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _enabled ? (_) => setState(() => _down = true) : null,
          onTapCancel: () => setState(() => _down = false),
          onTapUp: _enabled
              ? (_) {
                  setState(() => _down = false);
                  _activate();
                }
              : null,
          child: body,
        ),
      ),
    );
  }
}

/// Three dots, 4 px across, 8 px from centre to centre.
class _Dots extends CustomPainter {
  const _Dots();
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Palette.white;
    for (final x in const [-8.0, 0.0, 8.0]) {
      canvas.drawCircle(size.center(Offset(x, 0)), 2, p);
    }
  }

  @override
  bool shouldRepaint(_Dots old) => false;
}

/// A quieter way on than a button, in white like all text here: a label with an arrow, underlined. At least 44 px tall
/// to hit; hover dims it a little and focus shows the same ring as a button.
class TextLink extends StatefulWidget {
  const TextLink({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  State<TextLink> createState() => _TextLinkState();
}

class _TextLinkState extends State<TextLink> {
  bool _hover = false, _focused = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      link: true,
      label: widget.label,
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Sizes.minTap),
            child: AnimatedOpacity(
              opacity: _hover ? 0.8 : 1,
              duration: Motion.fade(context, Motion.quick),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Radii.button),
                  border: Border.all(color: _focused ? Palette.focusRing : const Color(0x00000000), width: 2),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.s),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          widget.label,
                          style: Type.label.copyWith(
                            decoration: TextDecoration.underline,
                            decorationColor: Palette.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.s),
                      const Icon(AppIcons.arrowRight, color: Palette.white, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row of buttons, right-aligned, primary last (where the eye ends up).
class ButtonRow extends StatelessWidget {
  const ButtonRow({super.key, required this.children, this.leading});
  final List<Widget> children;

  /// Something on the far left, such as a "Back" or "Undo everything" button.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    // On a phone the same row when it fits, else every button full width, the main one at the bottom.
    if (FormFactor.of(context).isPhone) {
      return RowOrStack(leading: leading != null, gap: Space.m, stackGap: Space.s, children: [?leading, ...children]);
    }
    return Row(
      children: [
        ?leading,
        const Spacer(),
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: Space.m), children[i]],
      ],
    );
  }
}
