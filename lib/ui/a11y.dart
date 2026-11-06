// Reduced motion and reduced transparency, as the OS reports them.
//
// Flutter gives us reduced motion as MediaQuery.disableAnimations, but has nothing for reduced transparency. On macOS
// the runner answers on the 'tvsetup/a11y' channel (NSWorkspace) and tells us when it changes; on Windows it's the
// "Transparency effects" switch, read from the registry.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class A11yPrefs {
  const A11yPrefs({this.reduceMotion = false, this.reduceTransparency = false});
  final bool reduceMotion;
  final bool reduceTransparency;

  @override
  bool operator ==(Object other) =>
      other is A11yPrefs && other.reduceMotion == reduceMotion && other.reduceTransparency == reduceTransparency;
  @override
  int get hashCode => Object.hash(reduceMotion, reduceTransparency);
}

class A11y extends InheritedWidget {
  const A11y({super.key, required this.prefs, required super.child});
  final A11yPrefs prefs;

  static A11yPrefs of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<A11y>()?.prefs ?? const A11yPrefs();

  @override
  bool updateShouldNotify(A11y oldWidget) => prefs != oldWidget.prefs;
}

/// Puts the OS's choices above the app. [pinned] fixes them, for tests and screenshots.
class A11yScope extends StatefulWidget {
  const A11yScope({super.key, required this.child, this.pinned});
  final Widget child;
  final A11yPrefs? pinned;

  @override
  State<A11yScope> createState() => _A11yScopeState();
}

class _A11yScopeState extends State<A11yScope> {
  static const _channel = MethodChannel('tvsetup/a11y');
  bool _osReduceMotion = false;
  bool _osReduceTransparency = false;

  @override
  void initState() {
    super.initState();
    if (widget.pinned == null) unawaited(_read());
  }

  Future<void> _read() async {
    try {
      if (Platform.isMacOS) {
        _channel.setMethodCallHandler((call) async {
          if (call.method == 'changed') _apply(call.arguments);
        });
        _apply(await _channel.invokeMethod<Object?>('read'));
      } else if (Platform.isWindows) {
        // EnableTransparency is 0 when Settings > Personalization > Colours > Transparency effects is off.
        final r = await Process.run('reg', [
          'query',
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize',
          '/v',
          'EnableTransparency',
        ]);
        final off = RegExp(r'EnableTransparency\s+REG_DWORD\s+0x0+\b').hasMatch('${r.stdout}');
        if (mounted) setState(() => _osReduceTransparency = off);
      }
    } catch (_) {
      // No answer means the defaults: full glass and motion.
    }
  }

  void _apply(Object? args) {
    if (args is! Map || !mounted) return;
    setState(() {
      _osReduceMotion = args['reduceMotion'] == true;
      _osReduceTransparency = args['reduceTransparency'] == true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final prefs =
        widget.pinned ??
        A11yPrefs(
          reduceMotion: _osReduceMotion || (MediaQuery.maybeDisableAnimationsOf(context) ?? false),
          reduceTransparency: _osReduceTransparency,
        );
    return A11y(prefs: prefs, child: widget.child);
  }
}
