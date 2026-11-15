// Buttons in one row when they fit, else stacked full width, each at its natural height. For phones, where "Back" and
// "Make these changes" side by side may not fit: stacked, the first is on top and the last (the main action) at the
// bottom, nearest the thumb.
// Named parameters can't be private, so the fields are set in the initializer list.
// ignore_for_file: prefer_initializing_formals
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

class RowOrStack extends MultiChildRenderObjectWidget {
  const RowOrStack({super.key, required super.children, this.gap = 12, this.stackGap = 8, this.leading = false});

  /// Space between buttons in the row, and between them stacked.
  final double gap, stackGap;

  /// In the row, the first child sits on the far left and the rest on the right (as ButtonRow's leading).
  final bool leading;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderRowOrStack(gap: gap, stackGap: stackGap, leading: leading);

  @override
  void updateRenderObject(BuildContext context, RenderRowOrStack renderObject) => renderObject
    ..gap = gap
    ..stackGap = stackGap
    ..leading = leading;
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

class RenderRowOrStack extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _Slot>, RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  RenderRowOrStack({required double gap, required double stackGap, required bool leading})
    : _gap = gap,
      _stackGap = stackGap,
      _leading = leading;

  double _gap, _stackGap;
  bool _leading;
  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  set stackGap(double v) {
    if (v == _stackGap) return;
    _stackGap = v;
    markNeedsLayout();
  }

  set leading(bool v) {
    if (v == _leading) return;
    _leading = v;
    markNeedsLayout();
  }

  /// Whether the children are stacked after the last layout.
  bool stacked = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  List<RenderBox> get _kids {
    final out = <RenderBox>[];
    var c = firstChild;
    while (c != null) {
      out.add(c);
      c = childAfter(c);
    }
    return out;
  }

  double _rowWidth(List<RenderBox> kids) {
    var w = 0.0;
    for (final k in kids) {
      w += k.getMaxIntrinsicWidth(double.infinity);
    }
    return w + _gap * math.max(0, kids.length - 1);
  }

  @override
  void performLayout() {
    final kids = _kids;
    final maxW = constraints.maxWidth;
    stacked = maxW.isFinite && _rowWidth(kids) > maxW + 0.5;
    if (!stacked) {
      var h = 0.0;
      final widths = <double>[];
      for (final k in kids) {
        k.layout(BoxConstraints(maxWidth: maxW), parentUsesSize: true);
        widths.add(k.size.width);
        h = math.max(h, k.size.height);
      }
      final total = widths.fold(0.0, (a, b) => a + b) + _gap * math.max(0, kids.length - 1);
      final width = maxW.isFinite ? maxW : total;
      // Right-aligned, like a row of dialog buttons; with a leading child, that one on the far left.
      var x = width - total;
      for (final (i, k) in kids.indexed) {
        if (i == 0 && _leading) {
          (k.parentData as _Slot).offset = Offset(0, (h - k.size.height) / 2);
          x = width - (total - widths[0] - (kids.length > 1 ? _gap : 0));
          continue;
        }
        (k.parentData as _Slot).offset = Offset(x, (h - k.size.height) / 2);
        x += k.size.width + _gap;
      }
      size = constraints.constrain(Size(width, h));
      return;
    }
    var y = 0.0;
    for (final (i, k) in kids.indexed) {
      if (i > 0) y += _stackGap;
      k.layout(BoxConstraints.tightFor(width: maxW), parentUsesSize: true);
      (k.parentData as _Slot).offset = Offset(0, y);
      y += k.size.height;
    }
    size = constraints.constrain(Size(maxW, y));
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _kids.fold(0.0, (a, k) => math.max(a, k.getMinIntrinsicWidth(height)));

  @override
  double computeMaxIntrinsicWidth(double height) => _rowWidth(_kids);

  @override
  double computeMinIntrinsicHeight(double width) => computeMaxIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) {
    final kids = _kids;
    if (!width.isFinite || _rowWidth(kids) <= width) {
      return kids.fold(0.0, (a, k) => math.max(a, k.getMaxIntrinsicHeight(double.infinity)));
    }
    return kids.fold(0.0, (a, k) => a + k.getMaxIntrinsicHeight(width)) + _stackGap * math.max(0, kids.length - 1);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final kids = _kids;
    final maxW = constraints.maxWidth;
    if (!maxW.isFinite || _rowWidth(kids) <= maxW + 0.5) {
      final h = kids.fold(0.0, (a, k) => math.max(a, k.getDryLayout(BoxConstraints(maxWidth: maxW)).height));
      return constraints.constrain(Size(maxW.isFinite ? maxW : _rowWidth(kids), h));
    }
    final h =
        kids.fold(0.0, (a, k) => a + k.getDryLayout(BoxConstraints.tightFor(width: maxW)).height) +
        _stackGap * math.max(0, kids.length - 1);
    return constraints.constrain(Size(maxW, h));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}
