import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tvsetup/ui/still_picture.dart';

class _Dot extends CustomPainter {
  _Dot(this.color) : super(repaint: color);
  final ValueNotifier<Color> color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Offset.zero & size, Paint()..color = color.value);

  @override
  bool shouldRepaint(_Dot old) => old.color != color;
}

void main() {
  late ValueNotifier<bool> use;
  late ValueNotifier<Color> inner;
  setUp(() {
    use = ValueNotifier(false);
    inner = ValueNotifier(const Color(0xFF112233));
  });

  Widget still(Color outer) => Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: SizedBox(
        width: 80,
        height: 45,
        child: StillPicture(
          use: use,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: outer),
              StillBoundary(child: CustomPaint(painter: _Dot(inner))),
            ],
          ),
        ),
      ),
    ),
  );

  RenderStillPicture render(WidgetTester t) => t.renderObject<RenderStillPicture>(find.byType(StillPicture));

  testWidgets('drawn live until in use and still, then from its picture', (t) async {
    await t.pumpWidget(still(const Color(0xFF000000)));
    expect(render(t).debugShowsPicture, isFalse);
    // Taken once it has held still; still live while nobody touches.
    await t.pump(RenderStillPicture.settle + const Duration(milliseconds: 10));
    await t.pump();
    expect(render(t).debugShowsPicture, isFalse);
    use.value = true;
    await t.pump();
    expect(render(t).debugShowsPicture, isTrue);
    use.value = false;
    await t.pump();
    expect(render(t).debugShowsPicture, isFalse);
  });

  testWidgets('a change in it, its own repaint boundaries too, goes back to live', (t) async {
    await t.pumpWidget(still(const Color(0xFF000000)));
    await t.pump(RenderStillPicture.settle + const Duration(milliseconds: 10));
    use.value = true;
    await t.pump();
    expect(render(t).debugShowsPicture, isTrue);

    // A layer of its own (the mini TV's painters) repaints.
    inner.value = const Color(0xFF445566);
    await t.pump();
    expect(render(t).debugShowsPicture, isFalse);
    await t.pump(RenderStillPicture.settle + const Duration(milliseconds: 10));
    await t.pump();
    expect(render(t).debugShowsPicture, isTrue);

    // Something outside a boundary of its own changes.
    await t.pumpWidget(still(const Color(0xFFFFFFFF)));
    expect(render(t).debugShowsPicture, isFalse);
    await t.pump(RenderStillPicture.settle + const Duration(milliseconds: 10));
    await t.pump();
    expect(render(t).debugShowsPicture, isTrue);
  });
}
