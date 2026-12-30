// Controls for the Adjust panel: a switch, a slider and a stepper. White on glass, at least 44 px tall, usable from the
// keyboard, and only transform and opacity ever animate. The switch is a rounded rectangle, not a pill.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'buttons.dart';
import 'icons.dart';
import 'motion.dart';
import 'tokens.dart';

/// A labelled row: the label on the left, the control on the right, and an optional line under the label.
class ControlRow extends StatelessWidget {
  const ControlRow({super.key, required this.label, this.detail, required this.control, this.stacked = false});
  final String label;
  final String? detail;
  final Widget control;

  /// The control under the label, full width: for sliders, which need the room.
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    if (stacked) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Type.label),
            if (detail != null) ...[const SizedBox(height: 2), Text(detail!, style: Type.bodySmall)],
            control,
          ],
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Sizes.minTap),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: Type.label),
                  if (detail != null) ...[const SizedBox(height: 2), Text(detail!, style: Type.bodySmall)],
                ],
              ),
            ),
            const SizedBox(width: Space.m),
            control,
          ],
        ),
      ),
    );
  }
}

class GlassSwitch extends StatefulWidget {
  const GlassSwitch({super.key, required this.value, required this.onChanged, required this.label});
  final bool value;
  final ValueChanged<bool>? onChanged;

  /// For screen readers; the visible label is the row's.
  final String label;

  @override
  State<GlassSwitch> createState() => _GlassSwitchState();
}

class _GlassSwitchState extends State<GlassSwitch> {
  bool _focus = false;

  static const w = 44.0, h = 26.0, knob = 20.0;

  @override
  Widget build(BuildContext context) {
    final on = widget.value, enabled = widget.onChanged != null;
    void toggle() => widget.onChanged?.call(!on);
    return Semantics(
      toggled: on,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => toggle())},
        child: GestureDetector(
          onTap: enabled ? toggle : null,
          child: SizedBox(
            width: Sizes.minTap + 8,
            height: Sizes.minTap,
            child: Center(
              child: Opacity(
                opacity: enabled ? 1 : Palette.disabledOpacity,
                child: Container(
                  width: w,
                  height: h,
                  decoration: BoxDecoration(
                    // Off is a white 20% track, so the switch reads as a control on any background.
                    color: Palette.switchTrack,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _focus
                          ? Palette.white
                          : on
                          ? Palette.switchOn
                          : Palette.outline,
                      width: _focus ? 2 : 1,
                    ),
                  ),
                  child: Stack(
                    children: [
                      // The "on" fill fades in; the knob slides. Nothing else changes.
                      Positioned.fill(
                        child: AnimatedOpacity(
                          opacity: on ? 1 : 0,
                          duration: Motion.fade(context, Motion.quick),
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: Palette.switchOn, borderRadius: BorderRadius.circular(7)),
                          ),
                        ),
                      ),
                      AnimatedSlide(
                        offset: Offset(on ? (w - knob - 6) / knob : 0, 0),
                        duration: Motion.of(context, Motion.press),
                        curve: Motion.curve,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Container(
                            width: knob,
                            height: knob,
                            decoration: BoxDecoration(color: Palette.white, borderRadius: BorderRadius.circular(6)),
                          ),
                        ),
                      ),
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

/// A whole-number slider, with the value shown beside it. Arrow keys step by [step].
class GlassSlider extends StatefulWidget {
  const GlassSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.label,
    this.step = 5,
    this.format,
    this.width = 132,
    this.valueWidth = 44,
    this.allowedMin,
    this.allowedMax,
  });
  final int value, min, max, step;
  final ValueChanged<int>? onChanged;
  final String label;
  final String Function(int)? format;

  /// Where the thumb may go, when that is less than [min] to [max]: the track past it is drawn faint, with a mark at
  /// the limit, and the thumb stops there.
  final int? allowedMin, allowedMax;

  /// The track's width; the value is shown to its right.
  final double width;

  /// The room the value gets.
  final double valueWidth;

  @override
  State<GlassSlider> createState() => _GlassSliderState();
}

class _GlassSliderState extends State<GlassSlider> {
  bool _focus = false;
  double get width => widget.width;

  int get _lo => math.max(widget.min, widget.allowedMin ?? widget.min);
  int get _hi => math.max(_lo, math.min(widget.max, widget.allowedMax ?? widget.max));

  void _set(int v) => widget.onChanged?.call(v.clamp(_lo, _hi));

  void _fromDx(double dx) {
    final t = (dx / width).clamp(0.0, 1.0);
    final raw = widget.min + t * (widget.max - widget.min);
    _set((raw / widget.step).round() * widget.step);
  }

  @override
  Widget build(BuildContext context) {
    final t = (widget.value - widget.min) / (widget.max - widget.min);
    final text = widget.format?.call(widget.value) ?? '${widget.value}';
    // Where a value sits along the track, at the thumb's centre.
    double at(int v) => 10 + (v - widget.min) / (widget.max - widget.min) * (width - 20);
    return Semantics(
      slider: true,
      label: widget.label,
      value: text,
      increasedValue: widget.format?.call((widget.value + widget.step).clamp(_lo, _hi)),
      decreasedValue: widget.format?.call((widget.value - widget.step).clamp(_lo, _hi)),
      onIncrease: () => _set(widget.value + widget.step),
      onDecrease: () => _set(widget.value - widget.step),
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: widget.onChanged != null,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowRight): _Step(1),
          SingleActivator(LogicalKeyboardKey.arrowUp): _Step(1),
          SingleActivator(LogicalKeyboardKey.arrowLeft): _Step(-1),
          SingleActivator(LogicalKeyboardKey.arrowDown): _Step(-1),
        },
        actions: {_Step: CallbackAction<_Step>(onInvoke: (s) => _set(widget.value + s.by * widget.step))},
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTapDown: (d) => _fromDx(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => _fromDx(d.localPosition.dx),
              child: SizedBox(
                width: width,
                height: Sizes.minTap,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    if (_lo == widget.min && _hi == widget.max)
                      Container(
                        height: 4,
                        decoration: BoxDecoration(color: Palette.outline, borderRadius: BorderRadius.circular(2)),
                      )
                    else ...[
                      // The whole range, faint; the part the thumb may use as usual, a mark at each limit.
                      Container(height: 2, color: const Color(0x29FFFFFF)),
                      Positioned(
                        left: at(_lo),
                        width: at(_hi) - at(_lo),
                        child: Container(
                          height: 4,
                          decoration: BoxDecoration(color: Palette.outline, borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                      for (final (limit, edge) in [(_lo, widget.min), (_hi, widget.max)])
                        if (limit != edge)
                          Positioned(
                            left: at(limit) - 1,
                            child: const SizedBox(width: 2, height: 14, child: ColoredBox(color: Palette.white)),
                          ),
                    ],
                    FractionallySizedBox(
                      widthFactor: t,
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(color: Palette.white, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    Positioned(
                      left: t * (width - 20),
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: Palette.white,
                          borderRadius: BorderRadius.circular(6),
                          border: _focus ? Border.all(color: Palette.ink, width: 2) : null,
                          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 1))],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: Space.m),
            SizedBox(
              width: widget.valueWidth,
              child: Text(text, style: Type.label, textAlign: TextAlign.right),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends Intent {
  const _Step(this.by);
  final int by;
}

/// Minus, the value, plus. For small whole numbers such as tiles per row.
class GlassStepper extends StatelessWidget {
  const GlassStepper({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.label,
  });
  final int value, min, max;
  final ValueChanged<int>? onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      value: '$value',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Square(
            icon: AppIcons.minus,
            label: 'Fewer',
            onPressed: onChanged == null || value <= min ? null : () => onChanged!(value - 1),
          ),
          SizedBox(
            width: 36,
            child: Text('$value', style: Type.heading, textAlign: TextAlign.center),
          ),
          _Square(
            icon: AppIcons.plus,
            label: 'More',
            onPressed: onChanged == null || value >= max ? null : () => onChanged!(value + 1),
          ),
        ],
      ),
    );
  }
}

class _Square extends StatelessWidget {
  const _Square({required this.icon, required this.label, required this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: Sizes.minTap,
    child: AppButton.secondary(label: label, icon: icon, iconOnly: true, onPressed: onPressed),
  );
}
