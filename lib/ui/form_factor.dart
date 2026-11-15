// Phone or the wide layout. Phones (the Android app on a screen whose short side is under 600 dp) get setup cards
// that fill the screen under a slim step bar, and the editor with the mini TV on top and Adjust as a bottom sheet.
// Tablets and computers get the wide layout: the centred card with the step path beside it, and the three-column
// editor.
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/widgets.dart';

enum FormFactor {
  phone,
  wide;

  bool get isPhone => this == phone;

  /// What a screen of [size] gets on this platform. The desktop always has the wide layout, however small its window.
  static FormFactor forSize(Size size, {TargetPlatform? platform}) {
    final p = platform ?? defaultTargetPlatform;
    final mobile = p == TargetPlatform.android || p == TargetPlatform.iOS;
    return mobile && size.shortestSide < 600 ? phone : wide;
  }

  /// The form factor above [context]; the wide layout when nothing says otherwise.
  static FormFactor of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FormFactorScope>()?.value ?? FormFactor.wide;
}

class FormFactorScope extends InheritedWidget {
  const FormFactorScope({super.key, required this.value, required super.child});
  final FormFactor value;

  @override
  bool updateShouldNotify(FormFactorScope oldWidget) => value != oldWidget.value;
}
