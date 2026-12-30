// The live mini TV: the launcher's Home screen for the theme being edited, drawn by the launcher's own rules (see
// home_look.dart for the config keys, home_layout.dart for where things go) and with its font, Outfit, so what's
// shown here is what the TV shows.
//
// It draws in the TV's own units (960 x 540 dp) scaled to fit. Like Night Wave, nothing is redrawn that didn't
// change: the wallpaper is cropped and scaled once into a picture the size of the screen on this computer, the
// glow is one small mask tinted with the app's colour, and the focus glass is one baked slab that only moves. The
// header, the dock and the line above it are separate layers, each repainted only when what it shows changes, so
// an Adjust change repaints one layer at most. Nothing is blurred.
//
// "Calm focus" only shows in motion: when it changes, focus steps to the next app and back with the launcher's own
// springs (critically damped when calm, a swing past the tile when not). Reduced motion skips that.
//
// The clock is drawn as the launcher draws it (clock_look.dart): the small clock at the top left in the font chosen,
// with or without its greeting and date, or the big clock in the middle (BigClock.java), its own layer, which stays
// when Home fades. [MiniTv.idle] shows the screensaver: everything but the wallpaper and the big clock fades as the
// launcher's idle fade does, and the screensaver's layer (its photo, dim and clock) comes up over it. With
// wake_animation, waking brings the dock up from below on the launcher's spring (WakeMotion.java).
//
// The theme's fonts (font_look.dart) take the launcher's places: the clock and AM/PM, the date and the weather's
// reading, the big clock's line, the app names, and the line above the dock, each at the launcher's own size and
// letter spacing in the font chosen (a font of the person's own too, loaded by the editor). The greeting and the top
// bar are never a theme's: they stay Outfit, as on the TV.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../ui/tokens.dart';
import '../core/app_art.dart';
import '../core/glass.dart';
import 'app_art_images.dart';
import 'clock_look.dart';
import 'clock_room.dart';
import 'font_look.dart';
import 'home_layout.dart';
import 'home_look.dart';
import 'mini_apps.dart';
import 'weather_look.dart';
import '../ui/profile_knobs.dart';
import '../ui/still_picture.dart';

/// A photo being cropped: the picture, the part of it the TV shows, and whether it's moving (a finger or the mouse on
/// the crop): while it moves the wallpaper is drawn straight from the photo on each frame instead of being baked.
typedef MiniTvPhoto = ({ui.Image image, Rect src, bool live});

class MiniTv extends StatefulWidget {
  const MiniTv({
    super.key,
    required this.config,
    required this.wallpaper,
    required this.apps,
    this.now,
    this.use24h,
    this.frame = true,
    this.preload = const [],
    this.art = const {},
    this.icons = const DockIcons(),
    this.focus = 0,
    this.photo,
    this.idle = false,
    this.night,
    this.saverPhoto,
    this.wakeShown = 0,
    this.clockLimit = false,
    this.inputs = true,
    this.still,
    this.glass,
    this.clockGlass,
    this.docked,
  });

  /// big_clock_glass's picture as made for this wallpaper: the big clock's digits show it, as on the TV. Null while
  /// it's being made, or without glass digits: the digits are plain.
  final Uint8List? clockGlass;

  /// How many of [apps], from the first, are on the dock's list: the glass dock shows these before Settings and More
  /// apps. Null: as many as the dock has places.
  final int? docked;

  /// The glass dock's pictures (glass_strip and glass_rim) as made for this look and wallpaper: the panel shows the
  /// wallpaper blurred through them, as on the TV. Null while they're being made: the panel is drawn frosted.
  final GlassFiles? glass;

  /// Whether the TV has inputs for the Inputs pill to list (DeviceInfo.hasInputs): without any the launcher hides it.
  final bool inputs;

  /// While this is true (someone is touching the phone editor), the screen is drawn from a still picture of itself
  /// whenever nothing on it is moving (see still_picture.dart). Null: always drawn live.
  final ValueListenable<bool>? still;

  /// The theme's config.json as edited.
  final Map<String, Object?> config;
  final ImageProvider? wallpaper;
  final List<MiniApp> apps;

  /// A fixed time (tests, screenshots); null follows the clock.
  final DateTime? now;

  /// The TV's 24-hour setting; null follows this computer's.
  final bool? use24h;

  /// The slim TV frame around the screen. Off, the screen alone (for comparing with a screenshot).
  final bool frame;

  /// The other looks it may be switched to (each theme as edited): their wallpapers, glow and focus glass are
  /// decoded and baked in the background once this is on screen, so switching draws them straight away.
  final List<({Map<String, Object?> config, ImageProvider? wallpaper})> preload;

  /// The TV's own app pictures by package, already decoded (AppArtImages); an app without one gets its letter tile.
  final Map<String, ui.Image> art;

  /// The glass dock's square icons.
  final DockIcons icons;

  /// The dock tile in focus (0 is the first). A change glides the focus there with the launcher's spring, as the
  /// remote's Left and Right would.
  final int focus;

  /// A photo of the person's own, cropped: shown in place of [wallpaper].
  final MiniTvPhoto? photo;

  /// Home faded into its screensaver, as after idle_fade_minutes.
  final bool idle;

  /// Night light as warm as it gets: the picture with less blue (500 to 900 of 1024), or with the tint a TV without
  /// colour settings gets. Null: the picture as it is.
  final ({int warmth, bool tint})? night;

  /// The screensaver's own photo, cropped, when it shows one.
  final MiniTvPhoto? saverPhoto;

  /// Bumped to wake the screensaver once and let it fade again, to show how Home wakes.
  final int wakeShown;

  /// Marks the room the launcher's top bar keeps, which the big clock stays out of (clock_room.dart): shown while the
  /// big clock's size and place are being changed.
  final bool clockLimit;

  @override
  State<MiniTv> createState() => MiniTvState();
}

class MiniTvState extends State<MiniTv> with TickerProviderStateMixin {
  late HomeLook _look;
  late HomeLayout _layout;
  late ClockLook _clock;
  late SaverLook _saver;
  late FontLook _fonts;

  /// weather_city is set: the mini TV shows [sampleWeather] where the launcher shows the weather.
  bool _weather = false;
  ClockRoom? _room;
  ui.Image? _wallpaper;

  /// Whose picture [_wallpaper] is: while a new one is decoded, still the one before it.
  ImageProvider? _wallpaperFrom;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Timer? _minute;
  late DateTime _now;

  /// Which tile has focus, as a position the glass glides along (0 is the first dock app), and each tile's zoom.
  late final AnimationController _glide = AnimationController.unbounded(vsync: this);
  late final AnimationController _zoomIn = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 260), // AppAdapter's zoom in
  );
  int _focus = 0, _from = 0;
  Timer? _back;

  final _bakery = _Bakery();

  /// What was last preloaded for (the size on screen and the looks), so it runs again only when one changes.
  String? _preloadedFor;

  /// How awake Home is: the alpha of everything that fades (1 awake, 0 faded into the screensaver) and where the dock
  /// stands (1 in place, 0 below the screen), as the launcher's idle fade or wake spring moves them.
  final _wake = ValueNotifier<({double alpha, double place})>((alpha: 1, place: 1));
  late final AnimationController _wakeClock = AnimationController(vsync: this)..addListener(_wakeStep);
  ({double alpha, double place}) _wakeFrom = (alpha: 1, place: 1);
  bool _coming = true, _spring = false;
  Timer? _sleepAgain;

  /// The glass pictures, decoded, and the files they were decoded from.
  GlassFiles? _glassFor;
  ({ui.Image strip, ui.Image? rim})? _glass;

  /// The clock's glass picture, decoded, and the bytes it was decoded from.
  Uint8List? _clockGlassFor;
  ui.Image? _clockGlass;

  Future<void> _decodeClockGlass() async {
    final bytes = widget.clockGlass;
    if (identical(bytes, _clockGlassFor)) return;
    _clockGlassFor = bytes;
    if (bytes == null) return; // the last picture stays until the new one is made
    ui.Image? image;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      image = frame.image;
    } catch (_) {
      return;
    }
    if (!mounted || !identical(_clockGlassFor, bytes)) {
      image.dispose();
      return;
    }
    final old = _clockGlass;
    setState(() => _clockGlass = image);
    old?.dispose();
  }

  Future<void> _decodeGlass() async {
    final files = widget.glass;
    if (identical(files, _glassFor)) return;
    _glassFor = files;
    if (files == null) return; // the last pictures stay until the new ones are made
    Future<ui.Image?> decode(Uint8List bytes) async {
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        codec.dispose();
        return frame.image;
      } catch (_) {
        return null;
      }
    }

    final strip = await decode(files.strip), rim = await decode(files.rim);
    if (!mounted || !identical(_glassFor, files) || strip == null) {
      strip?.dispose();
      rim?.dispose();
      return;
    }
    final old = _glass;
    setState(() => _glass = (strip: strip, rim: rim));
    old?.strip.dispose();
    old?.rim?.dispose();
  }

  @override
  void initState() {
    super.initState();
    _decodeGlass();
    _decodeClockGlass();
    _apply();
    _jumpTo(_home);
    _now = widget.now ?? DateTime.now();
    _scheduleMinute();
    if (widget.idle) _wake.value = (alpha: 0, place: _saver.wake ? 0 : 1);
  }

  /// MainActivity.goIdle and unfade: a plain fade (saver fade time going, 250 ms coming back), or with
  /// wake_animation the launcher's spring for the dock and its eased fade for everything (WakeMotion).
  void _wakeTo({required bool awake}) {
    _wakeClock.stop();
    _coming = awake;
    _wakeFrom = _wake.value;
    final moves = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (!moves) {
      _wake.value = (alpha: awake ? 1 : 0, place: awake || !_saver.wake ? 1 : 0);
      return;
    }
    _spring = _saver.wake && _look.animations;
    // WakeMotion.END_S at wake_animation_speed 100; the fade's length from screensaver_fade_ms (1000 by default).
    final ms = _spring ? 700 : (awake ? 250 : _saverFadeMs);
    _wakeClock.duration = Duration(milliseconds: ms);
    _wakeClock.forward(from: 0);
  }

  int get _saverFadeMs => intKey(widget.config, 'screensaver_fade_ms', 1000, 250, 5000);

  void _wakeStep() {
    final t = _wakeClock.value, target = _coming ? 1.0 : 0.0, f = _wakeFrom;
    if (_spring) {
      final seconds = t * 0.7;
      _wake.value = (
        alpha: f.alpha + (target - f.alpha) * _ease(seconds / 0.3),
        place: f.place + (target - f.place) * _springAt(seconds),
      );
    } else {
      _wake.value = (alpha: f.alpha + (target - f.alpha) * t, place: 1);
    }
  }

  /// WakeMotion.spring: a little under critical, about 4 % past rest, within 1 % of it half a second in.
  static double _springAt(double seconds) {
    if (seconds <= 0) return 0;
    const damping = 0.72, frequency = 14.0;
    final decay = damping * frequency, wobble = frequency * math.sqrt(1 - damping * damping);
    return 1 - math.exp(-decay * seconds) * (math.cos(wobble * seconds) + decay / wobble * math.sin(wobble * seconds));
  }

  static double _ease(double a) {
    final x = a.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  /// Where focus rests: the tile asked for, or the first when the dock has no such place.
  int get _home => widget.focus < _layout.columns && widget.focus < widget.apps.length ? widget.focus : 0;

  void _apply() {
    _look = HomeLook.fromConfig(widget.config, inputs: widget.inputs);
    _layout = HomeLayout.of(_look, appCount: widget.apps.length);
    _clock = ClockLook.fromConfig(widget.config);
    _saver = SaverLook.fromConfig(widget.config);
    _fonts = FontLook.fromConfig(widget.config);
    _weather = WeatherLook.fromConfig(widget.config).on;
    _room = widget.clockLimit && _clock.big
        ? ClockRoom.of(widget.config, inputs: widget.inputs, appNames: widget.apps.map((a) => a.name))
        : null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(MiniTv oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = _look;
    _apply();
    _decodeGlass();
    _decodeClockGlass();
    if (oldWidget.wallpaper != widget.wallpaper) _resolve();
    if (widget.now != oldWidget.now) _now = widget.now ?? DateTime.now();
    if (widget.idle != oldWidget.idle) {
      _sleepAgain?.cancel();
      _wakeTo(awake: !widget.idle);
    } else if (widget.wakeShown != oldWidget.wakeShown && widget.idle) {
      // Wake once to show how Home comes back, then fade into the screensaver again.
      _sleepAgain?.cancel();
      _wakeTo(awake: true);
      _sleepAgain = Timer(const Duration(milliseconds: 1600), () {
        if (mounted && widget.idle) _wakeTo(awake: false);
      });
    }
    if (_focus != _home && _back?.isActive != true) {
      // The tile asked for moved, or the dock changed under it.
      if (widget.focus != oldWidget.focus && _canMove) {
        _moveTo(_home);
      } else {
        _jumpTo(_home);
      }
    }
    if (before.focusOvershoot != _look.focusOvershoot || before.advancedEffects != _look.advancedEffects) _showFocus();
  }

  void _resolve() {
    final provider = widget.wallpaper;
    if (provider == null) {
      _stream?.removeListener(_listener!);
      _stream = null;
      if (_wallpaper != null) setState(() => _wallpaper = null);
      return;
    }
    final stream = provider.resolve(createLocalImageConfiguration(context));
    if (stream.key == _stream?.key) return;
    _stream?.removeListener(_listener!);
    _listener = ImageStreamListener((info, _) {
      if (!mounted) return;
      setState(() {
        _wallpaper = info.image;
        _wallpaperFrom = provider;
      });
    });
    _stream = stream..addListener(_listener!);
  }

  void _scheduleMinute() {
    _minute?.cancel();
    if (widget.now != null) return;
    final now = DateTime.now();
    _minute = Timer(Duration(seconds: 60 - now.second, milliseconds: -now.millisecond), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _scheduleMinute();
    });
  }

  /// Steps focus to the next dock app and back, with the launcher's spring and zoom for the current setting.
  bool get _canMove => !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) && _look.animations;

  void _showFocus() {
    _back?.cancel();
    if (!_canMove || _layout.columns < 2 || widget.apps.length < 2) return;
    final home = _home;
    _moveTo(home + 1 < math.min(_layout.columns, widget.apps.length) ? home + 1 : home - 1);
    _back = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) _moveTo(_home);
    });
  }

  void _jumpTo(int i) {
    _glide.value = i.toDouble();
    _zoomIn.value = 1;
    _focus = _from = i;
  }

  void _moveTo(int i) {
    setState(() {
      _from = _focus;
      _focus = i;
    });
    // MainActivity: SpringAnimation on the glass, stiffness and damping by focus_overshoot and advanced_effects.
    final calm = !_look.focusOvershoot;
    final stiffness = calm ? (_look.advancedEffects ? 520.0 : 440.0) : (_look.advancedEffects ? 320.0 : 260.0);
    final ratio = calm ? 1.0 : (_look.advancedEffects ? 0.76 : 0.58);
    final spring = SpringDescription.withDampingRatio(mass: 1, stiffness: stiffness, ratio: ratio);
    _glide.animateWith(SpringSimulation(spring, _glide.value, i.toDouble(), _glide.velocity));
    _zoomIn.forward(from: 0);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener!);
    _minute?.cancel();
    _back?.cancel();
    _glide.dispose();
    _zoomIn.dispose();
    _sleepAgain?.cancel();
    _wakeClock.dispose();
    _wake.dispose();
    _bakery.dispose();
    _glass?.strip.dispose();
    _glass?.rim?.dispose();
    _clockGlass?.dispose();
    super.dispose();
  }

  void _schedulePreload(Size size, double scale, double dpr) {
    final looks = [(config: widget.config, wallpaper: widget.wallpaper), ...widget.preload];
    final key =
        '${size.width}:$dpr:${widget.apps.length}:${Object.hashAll([for (final l in widget.apps) l.glowColor])}:'
        '${jsonEncode([for (final l in looks) '${l.wallpaper.hashCode}${jsonEncode(l.config)}'])}';
    if (key == _preloadedFor) return;
    _preloadedFor = key;
    // After this frame, never inside it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _preloadAll(key, looks, size, scale, dpr));
  }

  /// Decodes each look's wallpaper (off the UI thread) and bakes its wallpaper, glow and focus glass in every app's
  /// colour, one picture at a time with a frame between, stopping if the size or the looks change meanwhile.
  Future<void> _preloadAll(
    String key,
    List<({Map<String, Object?> config, ImageProvider? wallpaper})> looks,
    Size size,
    double scale,
    double dpr,
  ) async {
    bool stale() => !mounted || _preloadedFor != key;
    Future<void> breathe() => Future<void>.delayed(const Duration(milliseconds: 16));
    final w = (size.width * dpr).round(), h = (size.height * dpr).round();
    for (final l in looks) {
      if (stale()) return;
      final look = HomeLook.fromConfig(l.config);
      final provider = l.wallpaper;
      final img = provider == null || !look.wallpaper ? null : await _decode(provider);
      if (stale()) {
        img?.dispose();
        return;
      }
      final v = _WallpaperPainter.variant(provider, img != null, look.background, dim: look.wallpaperDim);
      await _bakery.bake('wall', '$w:$h', v, w, h, (c) {
        _WallpaperPainter.drawInto(c, img, look.background, Size(w.toDouble(), h.toDouble()), dim: look.wallpaperDim);
      }, keep: _keepWalls);
      img?.dispose();
      await breathe();
      if (stale()) return;
      if (look.ambientGlow) {
        await _bakery.bake('glow', '', _GlowPainter.variant(look), _GlowPainter.w.toInt(), _GlowPainter.h.toInt(), (c) {
          _GlowPainter.drawMask(c, look);
        }, keep: _keepWalls);
        await breathe();
      }
      final layout = HomeLayout.of(look, appCount: widget.apps.length);
      if (layout.cards.isEmpty || look.glass.plainFocus) continue;
      final g = _GlassPainter.geometry(look, layout, scale, dpr);
      final accents = look.appGlow ? {for (final a in widget.apps) a.glowColor} : const <Color>{};
      for (final accent in <Color?>[null, ...accents]) {
        if (stale()) return;
        await _bakery.bake('glass', g.key, '${accent?.toARGB32() ?? 0}', g.px, g.py, (c) {
          c.scale(scale * dpr);
          _GlassPainter.paintGlass(c, Size(g.w, g.h), g.radius, accent);
        }, keep: _keepGlass);
        await breathe();
      }
    }
  }

  /// The decoded picture, through the image cache like any other image (decoding runs off the UI thread).
  Future<ui.Image?> _decode(ImageProvider provider) {
    final done = Completer<ui.Image?>();
    final stream = provider.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        if (!done.isCompleted) done.complete(info.image);
      },
      onError: (_, _) {
        stream.removeListener(listener);
        if (!done.isCompleted) done.complete(null);
      },
    );
    stream.addListener(listener);
    return done.future;
  }

  bool get _use24h => widget.use24h ?? MediaQuery.maybeAlwaysUse24HourFormatOf(context) ?? false;

  /// Screensaver.draws: the faded Home shows a layer of its own only with something in it.
  bool get _saverDraws =>
      _saver.dim > 0 || _saver.showsClock || (_saver.mode == 'slideshow' && widget.saverPhoto != null);

  MiniApp? _app(int i) => i < widget.apps.length ? widget.apps[i] : null;

  @override
  Widget build(BuildContext context) {
    final look = _look, layout = _layout;
    final focused = _app(_focus);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final glowColor = focused?.glowColor ?? const Color(0xFF444444);
    final screen = LayoutBuilder(
      builder: (context, box) {
        final scale = box.maxWidth / HomeLayout.screen.width;
        _schedulePreload(Size(box.maxWidth, box.maxWidth * 9 / 16), scale, dpr);
        Widget layer(CustomPainter p) => StillBoundary(
          child: CustomPaint(size: Size(box.maxWidth, box.maxWidth * 9 / 16), painter: p),
        );
        // What the idle fade takes away (everything but the wallpaper and the big clock), the dock sliding with
        // wake_animation from below the screen (WakeMotion's distance: from the dock's top, 40 dp past the bottom).
        final slide = HomeLayout.screen.height - (layout.cards.isEmpty ? 0 : layout.cards.first.top - 14) + 40;
        Widget fades(Widget child, {bool slides = false}) => ValueListenableBuilder(
          valueListenable: _wake,
          child: child,
          builder: (context, v, child) {
            if (v.alpha <= 0) return const SizedBox.shrink();
            Widget c = child!;
            if (slides && v.place != 1)
              c = Transform.translate(offset: Offset(0, (1 - v.place) * slide * scale), child: c);
            return v.alpha >= 1 ? c : Opacity(opacity: v.alpha, child: c);
          },
        );
        final text = !(profiling && Knobs.miniNoText);
        final clipped = ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              layer(
                _WallpaperPainter(
                  _bakery,
                  widget.photo?.image ?? _wallpaper,
                  widget.photo?.image ?? widget.wallpaper,
                  widget.photo?.image ?? _wallpaperFrom,
                  look.wallpaper,
                  look.background,
                  dpr,
                  src: widget.photo?.src,
                  dim: look.wallpaperDim,
                  live: widget.photo?.live ?? false,
                ),
              ),
              if (text && _clock.big)
                layer(
                  _BigClockPainter(
                    _clock,
                    _now,
                    _use24h,
                    scale,
                    weather: _weather,
                    line: _fonts[FontPlace.line],
                    glass: ClockGlass.wanted(widget.config) ? _clockGlass : null,
                    shine: look.glass.shine,
                  ),
                ),
              if (look.ambientGlow && !(profiling && Knobs.miniNoGlow))
                fades(layer(_GlowPainter(_bakery, look, glowColor, dpr))),
              if (text)
                fades(
                  layer(
                    _HeaderPainter(look, _clock, _now, _use24h, scale, weather: _weather, line: _fonts[FontPlace.line]),
                  ),
                ),
              if (text)
                fades(
                  layer(
                    _HeroPainter(
                      look,
                      layout,
                      focused,
                      scale,
                      widget.apps.isNotEmpty ? widget.apps.first : null,
                      _fonts[FontPlace.taglines],
                    ),
                  ),
                ),
              if (look.glass.panel)
                fades(layer(_PanelPainter(look.glass, _glass?.strip, _glass?.rim, scale)), slides: true),
              if (!(profiling && Knobs.miniNoDock))
                fades(
                  layer(
                    _DockPainter(
                      look,
                      layout,
                      widget.apps,
                      widget.docked,
                      widget.art,
                      widget.icons,
                      _focus,
                      _from,
                      _zoomIn,
                      scale,
                      _fonts[FontPlace.labels],
                    ),
                  ),
                  slides: true,
                ),
              if (widget.apps.isNotEmpty && !look.glass.plainFocus && !(profiling && Knobs.miniNoSlab))
                fades(
                  layer(_GlassPainter(_bakery, look, layout, _glide, glowColor, look.appGlow, scale, dpr)),
                  slides: true,
                ),
              // The screensaver's layer, over everything once Home has faded (MainActivity.showSaver).
              ValueListenableBuilder(
                valueListenable: _wake,
                child: layer(
                  _SaverPainter(
                    _saver,
                    _clock,
                    widget.saverPhoto,
                    _now,
                    _use24h,
                    scale,
                    weather: _weather && _saver.mode == WeatherKeys.saverMode,
                  ),
                ),
                builder: (context, v, child) => v.alpha >= 1 || !_saverDraws
                    ? const SizedBox.shrink()
                    : Opacity(opacity: 1 - v.alpha, child: child),
              ),
              if (_room case final room?) layer(_ClockLimitPainter(room.keepOut, room.heroOut, scale)),
            ],
          ),
        );
        final still = widget.still;
        return _NightWarmth(
          night: widget.night,
          child: still == null ? clipped : StillPicture(use: still, child: clipped),
        );
      },
    );
    final labelled = Semantics(
      image: true,
      label: widget.idle
          ? 'Preview of your TV\'s screensaver: ${switch (_saver.shows) {
              SaverShows.clock => 'a big clock',
              SaverShows.wallpaper => 'the wallpaper',
              SaverShows.photo => 'your photo',
            }}'
          : 'Preview of your TV\'s Home screen with ${focused?.name ?? 'no apps'} in focus',
      child: ExcludeSemantics(
        child: AspectRatio(aspectRatio: 16 / 9, child: screen),
      ),
    );
    if (!widget.frame || (profiling && Knobs.miniNoFrame)) return labelled;
    return miniTvFramed(labelled);
  }
}

/// Night light over the mini TV's screen, roughly: the blue gain as a factor on blue light (so on the coded value, its
/// 2.2nd root); the tint is the launcher's own (NightOverlay: its colour, and 12 to 39 % of it).
class _NightWarmth extends StatelessWidget {
  const _NightWarmth({required this.night, required this.child});
  final ({int warmth, bool tint})? night;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final n = night;
    if (n == null) return child;
    final filter = n.tint
        ? ColorFilter.mode(
            const Color(0xFF401F00).withValues(alpha: 0.12 + 0.27 * (900 - n.warmth) / 400),
            BlendMode.srcATop,
          )
        : ColorFilter.mode(
            Color.from(alpha: 1, red: 1, green: 1, blue: math.pow(n.warmth / 1024, 1 / 2.2).toDouble()),
            BlendMode.modulate,
          );
    return ColorFiltered(colorFilter: filter, child: child);
  }
}

/// The frame's thickness on every side.
const miniTvFrame = 7.0;

/// How tall the framed mini TV is at [width].
double miniTvHeight(double width) => (width - 2 * miniTvFrame) * 9 / 16 + 2 * miniTvFrame;

/// The mini TV's frame: near black, like the TV's bezel, with the same 1 px edge as glass.
Widget miniTvFramed(Widget screen) => DecoratedBox(
  decoration: BoxDecoration(
    color: const Color(0xFF05070D),
    borderRadius: BorderRadius.circular(Radii.card + 2),
    border: Border.all(color: Palette.glassBorder),
    boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 12))],
  ),
  child: Padding(
    padding: const EdgeInsets.all(miniTvFrame),
    child: ClipRRect(borderRadius: BorderRadius.circular(Radii.card - 4), child: screen),
  ),
);

// ---- baked layers ------------------------------------------------------------------------------------------------

/// How often each layer was painted and how many pictures were baked, counted in debug builds only, so a test can
/// check that an Adjust change repaints just its own layer.
@visibleForTesting
final miniTvPaints = <String, int>{};

void _counted(String layer) {
  assert(() {
    miniTvPaints[layer] = (miniTvPaints[layer] ?? 0) + 1;
    return true;
  }());
}

/// Pictures drawn once and reused until what they show or their size on screen changes. Nothing is baked inside a
/// frame: a layer whose picture isn't ready draws itself directly for those few frames and asks for it here; the
/// picture is rasterized off the UI thread (Picture.toImage), and the layers repaint once it lands. Each kind keeps
/// one size; within it, up to [keep] variants (each theme's wallpaper, the glass in each app's colour) stay.
class _Bakery extends ChangeNotifier {
  final _images = <String, ui.Image>{};
  final _pending = <String>{};
  bool _gone = false;

  ui.Image? lookup(String kind, String size, String variant) => _images['$kind|$size|$variant'];

  Future<void> bake(
    String kind,
    String size,
    String variant,
    int w,
    int h,
    void Function(Canvas c) draw, {
    int keep = 1,
  }) async {
    final key = '$kind|$size|$variant';
    if (_gone || _images.containsKey(key) || !_pending.add(key)) return;
    _counted('bake $kind');
    final rec = ui.PictureRecorder();
    draw(Canvas(rec));
    final pic = rec.endRecording();
    final ui.Image image;
    try {
      image = await pic.toImage(math.max(1, w), math.max(1, h));
    } finally {
      pic.dispose();
      _pending.remove(key);
    }
    if (_gone) {
      image.dispose();
      return;
    }
    // Another size: everything of this kind goes. The same size: the oldest variants go, keeping [keep] in all.
    for (final k in _images.keys.where((k) => k.startsWith('$kind|') && !k.startsWith('$kind|$size|')).toList()) {
      _images.remove(k)!.dispose();
    }
    final same = _images.keys.where((k) => k.startsWith('$kind|$size|')).toList();
    for (final k in same.take(math.max(0, same.length - keep + 1))) {
      _images.remove(k)!.dispose();
    }
    _images[key] = image;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    for (final i in _images.values) {
      i.dispose();
    }
    _images.clear();
    super.dispose();
  }
}

/// How many variants of each kind stay baked: a few themes' wallpapers, the glass in a dozen colours.
const _keepWalls = 4, _keepGlass = 16;

/// background_color, then the wallpaper as the launcher shows it: centre-cropped to fill the screen (or the part of a
/// photo being cropped), with wallpaper_dim's black over it.
class _WallpaperPainter extends CustomPainter {
  _WallpaperPainter(
    this.bakery,
    this.image,
    this.source,
    this.imageFrom,
    this.on,
    this.background,
    this.dpr, {
    this.src,
    this.dim = 0,
    this.live = false,
  }) : super(repaint: bakery);
  final _Bakery bakery;
  final ui.Image? image;

  /// The picture to show (its provider), so a theme's bake is found again after a switch.
  final Object? source;

  /// Which picture [image] is. For the frames until [source] is decoded that's still the one before it, which must
  /// never be baked as [source]: it would stay in its place.
  final Object? imageFrom;
  final bool on;
  final Color background;
  final double dpr;

  /// The part of [image] shown; null is the launcher's centre crop.
  final Rect? src;

  /// wallpaper_dim, in percent.
  final int dim;

  /// Drawn straight from the picture on every frame, never baked: a crop that's moving.
  final bool live;

  static String variant(Object? source, bool shown, Color background, {Rect? src, int dim = 0}) =>
      '${shown ? source.hashCode : 'none'}:${background.toARGB32()}:$dim'
      '${src == null ? '' : ':${src.left.round()},${src.top.round()},${src.width.round()}'}';

  static void drawInto(Canvas c, ui.Image? img, Color background, Size s, {Rect? src, int dim = 0, bool fast = false}) {
    c.drawRect(Offset.zero & s, Paint()..color = background);
    if (img == null) return;
    final from = src ?? centerCrop(img.width.toDouble(), img.height.toDouble(), s.width / s.height);
    c.drawImageRect(
      img,
      from,
      Offset.zero & s,
      Paint()..filterQuality = fast ? FilterQuality.medium : FilterQuality.high,
    );
    // The launcher draws the dim into the decoded picture: black at dim percent, over the wallpaper only.
    if (dim > 0) c.drawRect(Offset.zero & s, Paint()..color = Color.fromARGB((dim * 255 / 100).round(), 0, 0, 0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    _counted('wallpaper');
    final w = (size.width * dpr).round(), h = (size.height * dpr).round();
    final img = on ? image : null;
    if (live) {
      _counted('wallpaper live');
      drawInto(canvas, img, background, size, src: src, dim: dim, fast: true);
      return;
    }
    final v = variant(source, img != null, background, src: src, dim: dim);
    final baked = bakery.lookup('wall', '$w:$h', v);
    if (baked != null) {
      canvas.drawImageRect(baked, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Offset.zero & size, Paint());
      return;
    }
    _counted('wallpaper unbaked');
    drawInto(canvas, img, background, size, src: src, dim: dim);
    if (img != null && imageFrom != source) return; // the picture before: [source] is still being decoded
    bakery.bake('wall', '$w:$h', v, w, h, (c) {
      drawInto(c, img, background, Size(w.toDouble(), h.toDouble()), src: src, dim: dim);
    }, keep: _keepWalls);
  }

  /// ImageView.ScaleType.CENTER_CROP: the middle of the picture at the screen's shape.
  static Rect centerCrop(double iw, double ih, double aspect) {
    if (iw / ih > aspect) {
      final cw = ih * aspect;
      return Rect.fromLTWH((iw - cw) / 2, 0, cw, ih);
    }
    final ch = iw / aspect;
    return Rect.fromLTWH(0, (ih - ch) / 2, iw, ch);
  }

  @override
  bool shouldRepaint(_WallpaperPainter o) =>
      o.image != image ||
      o.source != source ||
      o.imageFrom != imageFrom ||
      o.on != on ||
      o.background != background ||
      o.dpr != dpr ||
      o.src != src ||
      o.dim != dim ||
      o.live != live;
}

/// ambient_glow, glow_style radial (MainActivity.setAmbient): a 480 x 270 white mask stretched over the screen and
/// tinted with the focused app's colour.
class _GlowPainter extends CustomPainter {
  _GlowPainter(this.bakery, this.look, this.color, this.dpr) : super(repaint: bakery);
  final _Bakery bakery;
  final HomeLook look;
  final Color color;
  final double dpr;

  static const w = 480.0, h = 270.0;

  static String variant(HomeLook look) => '${look.glowFactor}:${look.glowSize}';

  /// The white mask, 480 x 270 as the launcher paints it.
  static void drawMask(Canvas c, HomeLook look) {
    final f = look.glowFactor, s = look.glowSize / 100;
    Color a(int alpha) => Color.fromARGB(math.min(255, (alpha * math.max(0, f)).round()), 255, 255, 255);
    c.drawRect(
      const Rect.fromLTWH(0, 0, w, h),
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(w * 0.32, h * 0.42),
          w * 0.62 * s,
          [a(0x5C), a(0x26), a(0x00)],
          [0, 0.45, 1],
        ),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    _counted('glow');
    final tint = ColorFilter.mode(color.withAlpha(255), BlendMode.srcIn);
    final mask = bakery.lookup('glow', '', variant(look));
    if (mask == null) {
      _counted('glow unbaked');
      canvas.saveLayer(Offset.zero & size, Paint()..colorFilter = tint);
      canvas.scale(size.width / w, size.height / h);
      drawMask(canvas, look);
      canvas.restore();
      bakery.bake('glow', '', variant(look), w.toInt(), h.toInt(), (c) => drawMask(c, look), keep: _keepWalls);
      return;
    }
    canvas.drawImageRect(
      mask,
      const Rect.fromLTWH(0, 0, w, h),
      Offset.zero & size,
      Paint()
        ..filterQuality = FilterQuality.low
        ..colorFilter = tint,
    );
  }

  @override
  bool shouldRepaint(_GlowPainter o) =>
      o.color != color || o.look.glowFactor != look.glowFactor || o.look.glowSize != look.glowSize;
}

/// The focus glass (GlassView): a soft white fill, a bright sheen over the top 45 %, a crisp rim and an outer glow in
/// thin rings, white or (app_glow) in the app's colour. Baked once per size and colour; gliding only moves it.
class _GlassPainter extends CustomPainter {
  _GlassPainter(this.bakery, this.look, this.layout, this.glide, this.accent, this.coloured, this.scale, this.dpr)
    : super(repaint: Listenable.merge([glide, bakery]));
  final _Bakery bakery;
  final HomeLook look;
  final HomeLayout layout;
  final Animation<double> glide;
  final Color accent;
  final bool coloured;
  final double scale, dpr;

  @override
  void paint(Canvas canvas, Size size) {
    _counted('glass');
    if (layout.cards.isEmpty) return;
    final g = geometry(look, layout, scale, dpr);
    final v = '${coloured ? accent.toARGB32() : 0}';
    final slab = bakery.lookup('glass', g.key, v);
    if (slab == null) {
      _counted('glass unbaked');
      bakery.bake('glass', g.key, v, g.px, g.py, (c) {
        c.scale(scale * dpr);
        paintGlass(c, Size(g.w, g.h), g.radius, coloured ? accent : null);
      }, keep: _keepGlass);
    }
    final w = g.w, h = g.h, px = g.px, py = g.py;
    // Between two dock tiles, along the glide.
    final t = glide.value;
    final i = t.floor().clamp(0, layout.columns - 1), j = (i + 1).clamp(0, layout.columns - 1);
    final a = layout.cards[i].center, b = layout.cards[math.min(j, layout.cards.length - 1)].center;
    final c = Offset.lerp(a, b, t - i)!;
    final dst = Rect.fromCenter(center: c * scale, width: w * scale, height: h * scale);
    if (slab == null) {
      canvas.save();
      canvas.translate(dst.left, dst.top);
      canvas.scale(scale);
      paintGlass(canvas, Size(w, h), g.radius, coloured ? accent : null);
      canvas.restore();
      return;
    }
    canvas.drawImageRect(
      slab,
      Rect.fromLTWH(0, 0, px.toDouble(), py.toDouble()),
      dst,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  /// The slab's size in dp (the zoomed tile plus 6 dp of glow all round), its corners, and its size in pixels.
  static ({double w, double h, double radius, int px, int py, String key}) geometry(
    HomeLook look,
    HomeLayout layout,
    double scale,
    double dpr,
  ) {
    final card = layout.cards.first;
    final z = look.focusScale;
    const pad = 6.0;
    final w = card.width * z + 2 * pad, h = card.height * z + 2 * pad;
    final radius = layout.cardRadius * z;
    final px = (w * scale * dpr).ceil(), py = (h * scale * dpr).ceil();
    return (w: w, h: h, radius: radius, px: px, py: py, key: '$px:$py:$radius');
  }

  /// GlassView.onDraw, in dp, for a view of [s] (the slab inset by 6 dp of glow).
  static void paintGlass(Canvas c, Size s, double radius, Color? accent) {
    const inset = 6.0;
    final r = Rect.fromLTRB(inset, inset, s.width - inset, s.height - inset);
    final rgb = accent == null ? 0xFFFFFF : accent.toARGB32() & 0xFFFFFF;
    final glowAlpha = accent == null ? 0x30 : 0x70;
    const rings = 12;
    const step = inset / rings;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = step + 0.25; // 0.5 px at density 2
    for (var i = 0; i < rings; i++) {
      final o = step * (i + 0.5);
      final t = 1 - i / rings;
      ring.color = Color(((glowAlpha * t).round() << 24) | rgb);
      c.drawRRect(RRect.fromRectAndRadius(r.inflate(o), Radius.circular(radius + o)), ring);
    }
    final rr = RRect.fromRectAndRadius(r, Radius.circular(radius));
    c.drawRRect(
      rr,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, s.height), const [Color(0x3DFFFFFF), Color(0x12FFFFFF)]),
    );
    c.save();
    c.clipRect(Rect.fromLTRB(r.left, r.top, r.right, r.top + r.height * 0.45));
    c.drawRRect(
      rr,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, s.height * 0.45), const [
          Color(0x66FFFFFF),
          Color(0x00FFFFFF),
        ]),
    );
    c.restore();
    final rim = accent == null
        ? const Color(0xCCFFFFFF)
        : Color(
            0xE6000000 |
                ((((rgb >> 16) & 0xFF) + 510) ~/ 3) << 16 |
                ((((rgb >> 8) & 0xFF) + 510) ~/ 3) << 8 |
                (((rgb & 0xFF) + 510) ~/ 3),
          );
    c.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = rim,
    );
  }

  @override
  bool shouldRepaint(_GlassPainter o) =>
      o.look.focusScale != look.focusScale ||
      o.layout.cards.isEmpty != layout.cards.isEmpty ||
      (layout.cards.isNotEmpty && o.layout.cards.first != layout.cards.first) ||
      o.layout.cards.length != layout.cards.length ||
      o.accent != accent ||
      o.coloured != coloured ||
      o.scale != scale ||
      o.dpr != dpr;
}

// ---- text -------------------------------------------------------------------------------------------------------

/// Outfit as the launcher sets it: a weight on the variable font, letter spacing in em.
TextStyle outfit(double size, double weight, Color color, {double em = 0}) => TextStyle(
  fontFamily: 'Outfit',
  fontSize: size,
  fontVariations: [FontVariation('wght', weight)],
  letterSpacing: em * size,
  color: color,
  height: 1.26, // Outfit's own line: ascent 1.0 + descent 0.26 em
  leadingDistribution: TextLeadingDistribution.proportional,
);

TextPainter _text(String s, TextStyle style, {double? maxWidth, TextAlign align = TextAlign.left}) => TextPainter(
  text: TextSpan(text: s, style: style),
  textDirection: TextDirection.ltr,
  textAlign: align,
  maxLines: 1,
  ellipsis: '…',
)..layout(maxWidth: maxWidth ?? double.infinity);

/// Paints [t] with its baseline at [baselineY].
void _atBaseline(Canvas c, TextPainter t, double x, double baselineY) {
  final b = t.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  t.paint(c, Offset(x, baselineY - b));
}

/// A theme font as the TV sets it in [place] ([PlaceFont.family] and its weight), falling back to Roboto Flex for what
/// it doesn't have (AM and PM in the clock digits), as Android falls back to its own sans.
TextStyle placeStyle(PlaceFont f, FontPlace place, double size, Color color, {double em = 0}) => TextStyle(
  fontFamily: f.family,
  fontFamilyFallback: const ['RobotoFlex'],
  fontSize: size,
  fontVariations: f.variationsIn(place),
  letterSpacing: em * size,
  color: color,
);

/// The clock's font as the TV sets it.
TextStyle clockStyle(PlaceFont f, double size, Color color, {double em = 0}) =>
    placeStyle(f, FontPlace.clock, size, color, em: em);

/// The time as TextClock shows it: h:mm or HH:mm.
String clockText(DateTime now, bool use24h) {
  final mm = now.minute.toString().padLeft(2, '0');
  if (use24h) return '${now.hour.toString().padLeft(2, '0')}:$mm';
  return '${now.hour % 12 == 0 ? 12 : now.hour % 12}:$mm';
}

/// big_clock (BigClock.java): the date line, then the time under it, large, in the middle. The digits are
/// big_clock_size percent of the screen's height whatever the font (the text size is that over the font's digit
/// share), their top at big_clock_top percent, big_clock_opacity solid; the line starts 6.3 % of the height above
/// them. Its soft shadow is left out, as every blur is here.
///
/// With big_clock_glass the digits are glass (GlassDigits.onDraw): the picture, which covers the screen, at 85 %
/// inside them, white over it as milky as big_clock_opacity says, and with glass_shine a soft light and a thin bright
/// edge on the far side of each stroke from the top left, and a soft dark one along its bottom: each the digits less
/// the digits moved a little.
class _BigClockPainter extends CustomPainter {
  _BigClockPainter(
    this.clock,
    this.now,
    this.use24h,
    this.scale, {
    required this.weather,
    this.line,
    this.glass,
    this.shine = 0,
  });
  final ClockLook clock;

  /// big_clock_glass's picture, decoded; null for plain digits.
  final ui.Image? glass;
  final int shine;

  /// fonts.line: the date line's font in place of Inter.
  final PlaceFont? line;
  final DateTime now;
  final bool use24h;
  final double scale;

  /// The line goes on after the date: the icon (19 dp, 12 dp after the date, 6 dp before its text) and
  /// "24° Partly cloudy".
  final bool weather;

  @override
  void paint(Canvas canvas, Size size) {
    _counted('big clock');
    canvas.scale(scale);
    const h = 540.0, w = 960.0;
    final f = clock.font;
    final textSize = h * clock.size / 100 / f.digitShare;
    final colour = Color.fromARGB((255 * clock.opacity / 100).round(), 255, 255, 255);
    final digits = _text(clockText(now, use24h), clockStyle(f, textSize, colour));
    final baseline = h * (clock.top + clock.size) / 100;
    final g = glass;
    if (g == null) {
      _atBaseline(canvas, digits, (w - digits.width) / 2, baseline);
    } else {
      _glassDigits(
        canvas,
        g,
        clockText(now, use24h),
        clockStyle(f, textSize, colour),
        (w - digits.width) / 2,
        baseline,
      );
    }
    final date = '${_weekdays[now.weekday - 1]} ${now.day} ${_months[now.month - 1]}';
    const lineColour = Color(0xF2FFFFFF);
    final lf = this.line;
    final lineStyle = lf == null
        ? const TextStyle(fontFamily: 'Inter', fontSize: 17, color: lineColour)
        : placeStyle(lf, FontPlace.line, 17, lineColour);
    final line = _text(date, lineStyle);
    final y = h * (clock.top / 100 - 0.063);
    if (!weather) {
      line.paint(canvas, Offset((w - line.width) / 2, y));
      return;
    }
    final s = sampleWeather;
    final reading = _text(bigClockWeatherLine(s.celsius, weatherCondition(s.code)), lineStyle);
    final total = line.width + 12 + 19 + 6 + reading.width;
    var x = (w - total) / 2;
    line.paint(canvas, Offset(x, y));
    x += line.width + 12;
    paintWeatherIcon(
      canvas,
      Rect.fromLTWH(x, y + (line.height - 19) / 2, 19, 19),
      weatherKindFor(s.code, day: s.day),
      color: const Color(0xFFFFFFFF),
    );
    reading.paint(canvas, Offset(x + 19 + 6, y));
  }

  void _glassDigits(Canvas canvas, ui.Image glass, String time, TextStyle style, double x, double baseline) {
    void draw(Paint p, [double dx = 0, double dy = 0]) =>
        _atBaseline(canvas, _text(time, style.copyWith(foreground: p)), x + dx, baseline + dy);
    final screen = Offset.zero & const Size(960, 540);
    // The picture is laid over the whole screen, whatever its size.
    final k = 960 / glass.width;
    final matrix = Float64List.fromList([k, 0, 0, 0, 0, k, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
    draw(
      Paint()
        ..shader = ImageShader(glass, TileMode.clamp, TileMode.clamp, matrix)
        ..color = Color.fromRGBO(0, 0, 0, ClockGlass.fill),
    );
    draw(Paint()..color = Color.fromRGBO(255, 255, 255, ClockGlass.veil(clock.opacity)));
    if (shine == 0) return;
    Paint cut({double soft = 0}) => Paint()
      ..blendMode = BlendMode.dstOut
      ..maskFilter = soft > 0 ? MaskFilter.blur(BlurStyle.normal, _blurSigma(soft)) : null;
    void edge(Color color, double dx, double dy, {double soft = 0}) {
      canvas.saveLayer(screen, Paint());
      draw(Paint()..color = color);
      draw(cut(soft: soft), dx, dy);
      canvas.restore();
    }

    const glow = ClockGlass.glowDp, d = ClockGlass.brightDp;
    edge(Color.fromRGBO(255, 255, 255, ClockGlass.glow(shine)), glow, glow, soft: ClockGlass.glowSoftDp);
    edge(Color.fromRGBO(255, 255, 255, ClockGlass.bright(shine)), d, d);
    edge(Color.fromRGBO(0, 0, 0, ClockGlass.dark(shine)), 0, -ClockGlass.darkDp, soft: ClockGlass.darkSoftDp);
  }

  /// BlurMaskFilter's radius (in dp here, px x 2 on the TV) as a Gaussian's sigma: 0.57735 x radius + 0.5 px.
  static double _blurSigma(double dp) => (dp * 2 * 0.57735 + 0.5) / 2;

  @override
  bool shouldRepaint(_BigClockPainter o) =>
      o.glass != glass ||
      o.shine != shine ||
      o.clock != clock ||
      o.now.minute != now.minute ||
      o.now.hour != now.hour ||
      o.now.day != now.day ||
      o.use24h != use24h ||
      o.weather != weather ||
      o.line != line ||
      o.scale != scale;
}

/// The rooms the big clock stays out of: the launcher's top bar (ClockRoom.keepOut), a faint wash with a dashed edge
/// along its left and bottom sides (the screen's own edges are the others), and the line above the dock at its widest
/// (ClockRoom.heroOut), dashed all round where it isn't on the screen's edge.
class _ClockLimitPainter extends CustomPainter {
  _ClockLimitPainter(this.keepOut, this.heroOut, this.scale);
  final Rect keepOut;
  final Rect? heroOut;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    _counted('clock limit');
    canvas.scale(scale);
    if (!keepOut.isEmpty) canvas.drawRect(keepOut, Paint()..color = const Color(0x1AFFFFFF));
    final line = Paint()
      ..color = const Color(0xCCFFFFFF)
      ..strokeWidth = 1.5 / scale.clamp(0.25, 4);
    void dashed(Offset a, Offset b) {
      final d = b - a, length = d.distance, dir = d / length;
      for (var t = 0.0; t < length; t += 9) {
        canvas.drawLine(a + dir * t, a + dir * math.min(t + 5, length), line);
      }
    }

    if (!keepOut.isEmpty) {
      dashed(keepOut.topLeft, keepOut.bottomLeft);
      dashed(keepOut.bottomLeft, keepOut.bottomRight);
    }
    final h = heroOut;
    if (h != null) {
      canvas.drawRect(h, Paint()..color = const Color(0x1AFFFFFF));
      if (h.left > 0) dashed(h.topLeft, h.bottomLeft);
      dashed(h.topLeft, h.topRight);
      dashed(h.bottomLeft, h.bottomRight);
      if (h.right < HomeLayout.screen.width) dashed(h.topRight, h.bottomRight);
    }
  }

  @override
  bool shouldRepaint(_ClockLimitPainter o) => o.keepOut != keepOut || o.heroOut != heroOut || o.scale != scale;
}

/// The screensaver's layer (MainActivity.buildSaver): the slideshow's picture, centre-cropped; black at
/// screensaver_dim; and for the clock, the time at 150 sp in the middle, in fonts.clock or Outfit Light.
class _SaverPainter extends CustomPainter {
  _SaverPainter(this.saver, this.clock, this.photo, this.now, this.use24h, this.scale, {required this.weather});
  final SaverLook saver;
  final ClockLook clock;
  final MiniTvPhoto? photo;
  final DateTime now;
  final bool use24h;
  final double scale;

  /// clock_weather with a place: a row under the clock, 8 dp down, of the icon (40 dp) and "24°C" at 36 sp in the
  /// clock's font, 12 dp apart, the clock and the row centred together.
  final bool weather;

  @override
  void paint(Canvas canvas, Size size) {
    _counted('screensaver');
    final p = photo;
    if (saver.mode == 'slideshow' && p != null) {
      canvas.drawImageRect(p.image, p.src, Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
    }
    if (saver.dim > 0)
      canvas.drawRect(Offset.zero & size, Paint()..color = Color.fromARGB((saver.dim * 2.55).round(), 0, 0, 0));
    if (!saver.showsClock) return;
    canvas.scale(scale);
    final t = _text(clockText(now, use24h), clockStyle(clock.saverFont, 150, const Color(0xF2FFFFFF), em: -0.04));
    if (!weather) {
      t.paint(canvas, Offset((960 - t.width) / 2, (540 - t.height) / 2));
      return;
    }
    final s = sampleWeather;
    final reading = _text(celsiusText(s.celsius), clockStyle(clock.saverFont, 36, const Color(0xE6FFFFFF)));
    final rowH = math.max(40.0, reading.height);
    final top = (540 - (t.height + 8 + rowH)) / 2;
    t.paint(canvas, Offset((960 - t.width) / 2, top));
    final rowTop = top + t.height + 8;
    var x = (960 - (40 + 12 + reading.width)) / 2;
    paintWeatherIcon(
      canvas,
      Rect.fromLTWH(x, rowTop + (rowH - 40) / 2, 40, 40),
      weatherKindFor(s.code, day: s.day),
      color: const Color(0xFFFFFFFF),
    );
    x += 40 + 12;
    reading.paint(canvas, Offset(x, rowTop + (rowH - reading.height) / 2));
  }

  @override
  bool shouldRepaint(_SaverPainter o) =>
      o.saver.mode != saver.mode ||
      o.saver.dim != saver.dim ||
      o.clock.saverFont != clock.saverFont ||
      o.photo?.image != photo?.image ||
      o.photo?.src != photo?.src ||
      o.now.minute != now.minute ||
      o.now.hour != now.hour ||
      o.use24h != use24h ||
      o.weather != weather ||
      o.scale != scale;
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The header: greeting, clock, AM/PM, the thin divider and the date on the left (activity_main.xml), the pills on
/// the right. The baselines were measured on tv-preview, since Android's baseline alignment in the clock row isn't
/// worth re-deriving: the clock at 93 dp and the date half a dp lower, AM/PM 6.25 dp above the clock, the greeting
/// at 37.5 dp. Every text edge then lands within a pixel of the launcher's.
class _HeaderPainter extends CustomPainter {
  _HeaderPainter(this.look, this.clock, this.now, this.use24h, this.scale, {required this.weather, this.line});
  final HomeLook look;

  /// fonts.line: the date and the weather's reading.
  final PlaceFont? line;
  final ClockLook clock;
  final DateTime now;
  final bool use24h;
  final double scale;

  /// MainActivity.addWeather: after the time and AM/PM, 22 dp on, a block of the icon (26 dp) and "24°C" (Outfit
  /// Light 24 sp, 8 dp after it), its bottom 6 dp above the clock row's; the divider and date follow it.
  final bool weather;

  /// MainActivity.updateGreeting, English hours.
  static String greeting(int hour) => hour < 5
      ? 'Good night'
      : hour < 12
      ? 'Good morning'
      : hour < 17
      ? 'Good afternoon'
      : hour < 22
      ? 'Good evening'
      : 'Good night';

  @override
  void paint(Canvas canvas, Size size) {
    _counted('header');
    canvas.scale(scale);
    // The big clock takes the small one's place, its greeting and date too (updateClockVisibility).
    final barLeft = _paintPills(canvas);
    if (!clock.big) _paintClock(canvas, barLeft);
  }

  /// The greeting, the clock and AM/PM, the divider and the date; with clock_only the time alone. The clock and AM/PM
  /// take fonts.clock when it's set (useThemeFonts).
  void _paintClock(Canvas canvas, double barLeft) {
    if (!clock.clockOnly) {
      final g = greeting(now.hour) + (look.greetingName.isEmpty ? '' : ', ${look.greetingName}');
      _atBaseline(canvas, _text(g.toUpperCase(), outfit(12, 500, const Color(0x8CFFFFFF), em: 0.22)), 60, 37.5);
    }
    final time = clockText(now, use24h);
    const base = 93.0;
    final f = clock.font;
    final shown = f.font == TvFont.outfit
        ? _text(time, outfit(52, 300, const Color(0xFFFFFFFF), em: -0.04))
        : _text(time, clockStyle(f, 52, const Color(0xFFFFFFFF), em: -0.04));
    _atBaseline(canvas, shown, 56, base);
    var x = 56 + shown.width + 6;
    if (!use24h) {
      final label = now.hour < 12 ? 'AM' : 'PM';
      final ampm = clock.chosenFont == null
          ? _text(label, outfit(15, 500, const Color(0xB3FFFFFF), em: 0.08))
          : _text(label, clockStyle(f, 15, const Color(0xB3FFFFFF), em: 0.08));
      _atBaseline(canvas, ampm, x, base - 6.25);
      x += ampm.width;
    }
    if (weather) {
      // The row's bottom is the header's (HomeLayout.headerBottomPx); the block's is 6 dp above it, and Outfit's line
      // is 1.26 em with its baseline 1 em down.
      const blockBottom = HomeLayout.headerBottomPx / HomeLayout.density - 6, blockH = 24 * 1.26;
      const blockTop = blockBottom - blockH;
      final s = sampleWeather;
      x += 22;
      paintWeatherIcon(
        canvas,
        Rect.fromLTWH(x, blockTop + (blockH - 26) / 2, 26, 26),
        weatherKindFor(s.code, day: s.day),
        color: const Color(0xFFFFFFFF),
      );
      x += 26 + 8;
      const readingColour = Color(0xE6FFFFFF);
      final l = line;
      final reading = _text(
        celsiusText(s.celsius),
        l == null ? outfit(24, 300, readingColour) : placeStyle(l, FontPlace.line, 24, readingColour),
      );
      _atBaseline(canvas, reading, x, blockTop + 24);
      x += reading.width;
    }
    if (clock.clockOnly) return;
    x += 16;
    canvas.drawRect(Rect.fromLTWH(x, 72.5, 1, 26), Paint()..color = const Color(0x33FFFFFF));
    x += 1 + 16;
    // date_format "EEEE  d MMMM": Android's resource compiler folds the two spaces into one.
    final date = '${_weekdays[now.weekday - 1]} ${now.day} ${_months[now.month - 1]}'.toUpperCase();
    // The left block ends 16 dp before the top bar (toStartOf topButtons): a date that doesn't fit ends in "…".
    final dateMax = math.max(0.0, barLeft - 16 - x);
    _atBaseline(
      canvas,
      _text(date, switch (line) {
        final l? => placeStyle(l, FontPlace.line, 14, const Color(0xA6FFFFFF), em: 0.14),
        null => outfit(14, 400, const Color(0xA6FFFFFF), em: 0.14),
      }, maxWidth: dateMax),
      x,
      base + 0.5,
    );
  }

  /// Draws the top bar and gives its left edge.
  double _paintPills(Canvas canvas) {
    // top_buttons false: the launcher hides the whole bar (its buttons are GONE), so the date may run to the padding.
    if (!look.topButtons) return HomeLayout.screen.width - 56;
    // The pills, right to left from the right padding: Settings, [reorder], Wi-Fi, Inputs.
    final pills = <(String?, String)>[
      if (look.showInputsPill) (look.iconOnlyButtons ? null : 'Inputs', LauncherIcons.input),
      if (look.showNetworkPill) (look.iconOnlyButtons ? null : 'Wi-Fi', LauncherIcons.wifi),
      if (look.reorderButton) (null, LauncherIcons.swapVert),
      (look.iconOnlyButtons ? null : 'Settings', LauncherIcons.settings),
    ];
    var right = HomeLayout.screen.width - 56;
    final bottom = HomeLayout.pillsBottom;
    for (final (label, icon) in pills.reversed) {
      final t = label == null ? null : _text(label, outfit(15, 500, const Color(0xFFFFFFFF), em: 0.01));
      final w = t == null ? 42.0 : 16 + 22 + 9 + t.width + 20;
      final r = Rect.fromLTWH(right - w, bottom - 42, w, 42);
      paintPill(canvas, r);
      final iconLeft = t == null ? r.left + 10 : r.left + 16;
      LauncherIcons.paint(canvas, icon, Rect.fromLTWH(iconLeft, r.top + 10, 22, 22), const Color(0xFFFFFFFF));
      if (t != null) t.paint(canvas, Offset(iconLeft + 22 + 9, r.top + (42 - t.height) / 2 - 0.5));
      right = r.left - 10;
    }
    return right + 10;
  }

  /// pill_bg.xml, unfocused: white 18 % fading to 8 % downwards, a 1 dp edge, 21 dp corners.
  static void paintPill(Canvas c, Rect r) {
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(21));
    c.drawRRect(
      rr,
      Paint()..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, const [Color(0x2EFFFFFF), Color(0x14FFFFFF)]),
    );
    c.drawRRect(
      rr.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x38FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_HeaderPainter o) =>
      o.now.minute != now.minute ||
      o.now.hour != now.hour ||
      o.now.day != now.day ||
      o.use24h != use24h ||
      o.scale != scale ||
      o.clock != clock ||
      o.look.greetingName != look.greetingName ||
      o.look.showInputsPill != look.showInputsPill ||
      o.look.showNetworkPill != look.showNetworkPill ||
      o.look.reorderButton != look.reorderButton ||
      o.look.iconOnlyButtons != look.iconOnlyButtons ||
      o.look.topButtons != look.topButtons ||
      o.weather != weather ||
      o.line != line;
}

/// The line above the dock (showHero): the focused dock app's name in 48 sp light (dock_title), or its tagline in
/// 30 sp (dock_taglines), 40 dp above the dock's tiles.
class _HeroPainter extends CustomPainter {
  _HeroPainter(this.look, this.layout, this.focused, this.scale, this.first, this.font);
  final HomeLook look;

  /// fonts.taglines: the line's font in place of Outfit Light.
  final PlaceFont? font;
  final HomeLayout layout;
  final MiniApp? focused, first;
  final double scale;

  String get label {
    final app = focused;
    if (app == null || !look.dockRow) return '';
    final lines = look.dockTaglines[app.package];
    if (lines != null) return lines.first;
    return look.dockTitle ? app.name : '';
  }

  @override
  void paint(Canvas canvas, Size size) {
    _counted('hero');
    final s = label;
    if (s.isEmpty || layout.cards.isEmpty) return;
    canvas.scale(scale);
    final tagline = look.dockTaglines.isNotEmpty;
    final size0 = tagline ? 30.0 : 48.0;
    final em = tagline ? 0.0 : -0.02;
    final f = font;
    final t = _text(
      s,
      f == null
          ? outfit(size0, 300, const Color(0xFFFFFFFF), em: em)
          : placeStyle(f, FontPlace.taglines, size0, const Color(0xFFFFFFFF), em: em),
    );
    final top = layout.heroTop(size0 * 1.26);
    final x = !tagline
        ? layout.heroLeft
        : look.taglineCentered
        ? (HomeLayout.screen.width - t.width) / 2
        : layout.cards.first.left;
    t.paint(canvas, Offset(x, top + (size0 * 1.26 - t.height) / 2));
  }

  @override
  bool shouldRepaint(_HeroPainter o) =>
      o.label != label ||
      o.scale != scale ||
      o.layout.cards.firstOrNull != layout.cards.firstOrNull ||
      o.look.taglineCentered != look.taglineCentered ||
      o.look.dockTaglines.isEmpty != look.dockTaglines.isEmpty ||
      o.font != font;
}

/// The dock's band (DockDecoration) and every tile (item_app.xml): a dark card with the app's icon and name, or its
/// banner; the focused one zoomed (AppAdapter's focus listener), names under the tiles with always_show_names.
/// The TV's own pictures are drawn when there are some ([art]), each app's initial in its colour otherwise. They're
/// drawn straight from the decoded pictures: no decode, bake or text layout for them inside a frame.
class _DockPainter extends CustomPainter {
  _DockPainter(
    this.look,
    this.layout,
    this.apps,
    this.docked,
    this.art,
    this.icons,
    this.focus,
    this.from,
    this.zoom,
    this.scale,
    this.labels,
  ) : super(repaint: zoom);

  /// The glass dock's apps before Settings and More apps (MiniTv.docked).
  final int? docked;

  /// fonts.labels: the names under the tiles and on letter tiles, in place of Outfit.
  final PlaceFont? labels;
  final HomeLook look;
  final HomeLayout layout;
  final List<MiniApp> apps;
  final Map<String, ui.Image> art;
  final DockIcons icons;
  final int focus, from;
  final Animation<double> zoom;
  final double scale;

  /// The zoom's curve: a swing past 1.10 (OvershootInterpolator 1.6) normally, a plain ease with calm focus.
  double _grow(double t) {
    if (look.focusOvershoot) {
      const k = 1.6;
      final u = t - 1;
      return u * u * ((k + 1) * u + k) + 1;
    }
    return 1 - math.pow(1 - t, 3).toDouble(); // DecelerateInterpolator(1.5)
  }

  @override
  void paint(Canvas canvas, Size size) {
    _counted('dock');
    canvas.scale(scale);
    if (look.glass.iconDock) {
      _paintIcons(canvas);
      return;
    }
    canvas.clipRect(Rect.fromLTRB(0, layout.gridTop, HomeLayout.screen.width, HomeLayout.screen.height));
    final band = look.glass.plainFocus ? null : layout.band;
    if (band != null) {
      final rr = RRect.fromRectAndRadius(band, Radius.circular(layout.bandRadius));
      final fill = Paint();
      if (look.dockGlass) {
        fill.shader = ui.Gradient.linear(band.topCenter, band.bottomCenter, const [
          Color(0x24FFFFFF),
          Color(0x0DFFFFFF),
        ]);
      } else {
        fill.color = Color(((look.dockOpacity * 2.55).round() << 24) | 0x141416);
      }
      canvas.drawRRect(rr, fill);
      canvas.drawRRect(
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = look.dockGlass ? const Color(0x38FFFFFF) : const Color(0x1FFFFFFF),
      );
    }
    final z = look.focusScale;
    final t = zoom.value;
    for (var i = 0; i < layout.cards.length; i++) {
      final app = i < apps.length ? apps[i] : null;
      if (app == null) continue; // a free dock slot keeps its place but shows nothing
      final s = i == focus
          ? 1 + (z - 1) * _grow(t)
          : i == from && from != focus
          ? 1 + (z - 1) * (1 - t)
          : 1.0;
      _tile(canvas, layout.cards[i], app, s);
      final nameAlpha = i == focus ? 1.0 : (look.alwaysShowNames ? 0.75 : 0.0);
      final shown = !look.dockRow || i >= layout.columns || look.alwaysShowNames;
      if (shown && nameAlpha > 0 && i < layout.names.length) {
        final r = layout.names[i].translate(0, i == focus ? 4 : -6);
        final n = _text(
          app.name,
          switch (labels) {
            final l? => placeStyle(l, FontPlace.labels, 14, Color.fromRGBO(255, 255, 255, 0.95 * nameAlpha), em: 0.02),
            null => outfit(14, 500, Color.fromRGBO(255, 255, 255, 0.95 * nameAlpha), em: 0.02),
          },
          maxWidth: r.width,
          align: TextAlign.center,
        );
        n.paint(canvas, Offset(r.left + (r.width - n.width) / 2, r.top + (r.height - n.height) / 2));
      }
    }
  }

  /// icon_dock (AppAdapter.bindIconTile): the apps that fit, then Settings and More apps on frosted squares; no
  /// names. The tile in focus grows by 1.08 and rises 4 dp with a soft white glow round it (the glow view's
  /// 0x8CFFFFFF, drawn here as rings since nothing here blurs live).
  void _paintIcons(Canvas canvas) {
    final shown = math.min(math.min(docked ?? apps.length, apps.length), look.columns);
    final t = zoom.value;
    const grow = 1.08, lift = 4.0;
    // The app on tile i: the docked apps, Settings and More apps, then the TV's next apps in the rest of the row.
    int? appOn(int i) => i < shown ? i : (i >= shown + 2 && i - 2 < apps.length ? i - 2 : null);
    for (var i = 0; i < layout.cards.length; i++) {
      final a = appOn(i);
      if (i >= shown + 2 && a == null) break;
      final up = a != null && a == focus
          ? _ease(t)
          : a != null && a == from && from != focus
          ? 1 - t
          : 0.0;
      final card = layout.cards[i];
      final s = 1 + (grow - 1) * up;
      final r = Rect.fromCenter(
        center: card.center.translate(0, -lift * up),
        width: card.width * s,
        height: card.height * s,
      );
      final radius = layout.cardRadius * s;
      if (up > 0) _iconGlow(canvas, r, radius, up);
      final rr = RRect.fromRectAndRadius(r, Radius.circular(radius));
      if (i < shown) {
        _iconArt(canvas, rr, apps[i]);
      } else if (a != null) {
        // An app that isn't docked: its icon alone, 42 % of the tile, in the middle (no picture made for it).
        final mark = Rect.fromCenter(center: r.center, width: r.width * 0.42, height: r.width * 0.42);
        final img = art[apps[a].package];
        if (img != null) {
          final k = math.min(mark.width / img.width, mark.height / img.height);
          canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromCenter(center: mark.center, width: img.width * k, height: img.height * k),
            Paint()..filterQuality = FilterQuality.medium,
          );
        } else {
          _icon(canvas, mark, apps[a]);
        }
      } else {
        canvas.drawRRect(
          rr,
          Paint()
            ..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, const [Color(0x42FFFFFF), Color(0x24FFFFFF)]),
        );
        canvas.drawRRect(
          rr.deflate(0.25),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5
            ..color = const Color(0x38FFFFFF),
        );
        final mark = Rect.fromCenter(center: r.center, width: r.width * 0.42, height: r.width * 0.42);
        if (i == shown) {
          LauncherIcons.paint(canvas, LauncherIcons.settings, mark, const Color(0xFFFFFFFF));
        } else {
          // ic_more_dots: three dots of radius 2 at x 5, 12 and 19 of 24, across the middle.
          final u = mark.width / 24, white = Paint()..color = const Color(0xFFFFFFFF);
          for (final x in const [5.0, 12.0, 19.0]) {
            canvas.drawCircle(Offset(mark.left + x * u, mark.center.dy), 2 * u, white);
          }
        }
      }
      if (look.glass.shine > 0) _tileGloss(canvas, rr, look.glass.shine);
    }
  }

  double _ease(double t) => 1 - math.pow(1 - t, 3).toDouble();

  /// DockIcon.gloss, over every tile with glass_shine: white from the top to 56 % down along a slight curve, a faint
  /// shade below it, and a thin light along the top rim.
  static void _tileGloss(Canvas c, RRect rr, int shine) {
    final r = rr.outerRect, k = shine / 100;
    c.save();
    c.clipRRect(rr);
    final curve = Path()
      ..moveTo(r.left, r.top)
      ..lineTo(r.right, r.top)
      ..lineTo(r.right, r.top + r.height * 0.51)
      ..quadraticBezierTo(r.center.dx, r.top + r.height * 0.61, r.left, r.top + r.height * 0.51)
      ..close();
    c.drawPath(
      curve,
      Paint()
        ..shader = ui.Gradient.linear(r.topCenter, Offset(r.center.dx, r.top + r.height * 0.56), [
          Color.fromRGBO(255, 255, 255, 0.34 * k),
          const Color(0x00FFFFFF),
        ]),
    );
    c.drawRect(
      Rect.fromLTRB(r.left, r.top + r.height * 0.56, r.right, r.bottom),
      Paint()
        ..shader = ui.Gradient.linear(Offset(r.center.dx, r.top + r.height * 0.56), r.bottomCenter, [
          const Color(0x00000000),
          Color.fromRGBO(0, 0, 0, 0.16 * k),
        ]),
    );
    c.restore();
    c.drawRRect(
      rr.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(r.topCenter, Offset(r.center.dx, r.top + r.height * 0.3), [
          Color.fromRGBO(255, 255, 255, 0.60 * k),
          const Color(0x00FFFFFF),
        ]),
    );
  }

  /// DockIcon.glow: 0x8CFFFFFF round the tile, blurred by a third of a tile times 0.62 (BlurMaskFilter's radius, a
  /// Gaussian of sigma 0.57735 x radius + 0.5 px), outside the tile only; drawn as thin rings of the blur's falloff.
  static void _iconGlow(Canvas c, Rect r, double radius, double a) {
    final pad = r.width / 3;
    final sigma = (pad * 2 * 0.62 * 0.57735 + 0.5) / 2; // in dp
    const rings = 20;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = pad / rings + 0.25;
    for (var i = 0; i < rings; i++) {
      final o = pad / rings * (i + 0.5);
      // A blurred edge: half the colour at the edge, falling off as the normal distribution's tail.
      final tail = 0.5 * _erfc(o / (sigma * math.sqrt2));
      ring.color = Color.fromRGBO(255, 255, 255, 0.55 * tail * a);
      c.drawRRect(RRect.fromRectAndRadius(r.inflate(o), Radius.circular(radius + o)), ring);
    }
  }

  /// The complementary error function (Abramowitz and Stegun 7.1.26), enough for a glow.
  static double _erfc(double x) {
    final t = 1 / (1 + 0.3275911 * x);
    final y = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
    return y * math.exp(-x * x);
  }

  /// DockIcon.make: the theme's own picture (dock_icons) or the app's icon covering the rounded square; when the icon
  /// is too small to be sharp there, the app's banner across it, whole, on the colour at its corner. Without either,
  /// the app's colour and letter.
  void _iconArt(Canvas c, RRect rr, MiniApp app) {
    final r = rr.outerRect;
    final own = icons.own[app.package], icon = icons.apps[app.package], tile = art[app.package];
    final banner = tile != null && AppArt.isBanner(tile.width, tile.height) ? tile : null;
    // The launcher draws it at the size focus grows it to, on a screen of 2 px to a dp.
    final sharp = icon != null && icon.width >= look.glass.iconSize * 2 * 1.08 * 0.75;
    if (own == null && !sharp && banner != null) {
      c.drawRRect(rr, Paint()..color = icons.corners[app.package] ?? const Color(0xFF1C1C22));
      c.drawImageRect(
        banner,
        Rect.fromLTWH(0, 0, banner.width.toDouble(), banner.height.toDouble()),
        Rect.fromCenter(center: r.center, width: r.width, height: r.width * banner.height / banner.width),
        Paint()..filterQuality = FilterQuality.medium,
      );
      return;
    }
    final img = own ?? icon ?? tile;
    if (img != null) {
      final src = _WallpaperPainter.centerCrop(img.width.toDouble(), img.height.toDouble(), 1);
      final k = r.width / src.width;
      final m = Matrix4.identity()
        ..translateByDouble(r.left, r.top, 0, 1)
        ..scaleByDouble(k, k, 1, 1)
        ..translateByDouble(-src.left, -src.top, 0, 1);
      c.drawRRect(rr, Paint()..color = app.banner ?? const Color(0xFF1C1C1E));
      c.drawRRect(
        rr,
        Paint()
          ..shader = ui.ImageShader(
            img,
            TileMode.clamp,
            TileMode.clamp,
            m.storage,
            filterQuality: FilterQuality.medium,
          ),
      );
      return;
    }
    c.drawRRect(rr, Paint()..color = app.banner ?? app.color);
    if (app.mark == MiniMark.ring && app.banner == null) {
      // tv-preview's stand-in apps: their adaptive icon's white ring, full bleed.
      c.drawCircle(
        r.center,
        r.width * 0.235,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r.width * 0.065
          ..color = const Color(0xFFFFFFFF),
      );
      return;
    }
    final letter = _text(
      app.name.characters.first.toUpperCase(),
      outfit(r.width * 0.42, 600, app.banner == null ? const Color(0xFFFFFFFF) : const Color(0xFF282828)),
    );
    letter.paint(c, r.center - Offset(letter.width / 2, letter.height / 2));
  }

  void _tile(Canvas canvas, Rect card, MiniApp app, double s) {
    canvas.save();
    canvas.translate(card.center.dx, card.center.dy);
    canvas.scale(s);
    canvas.translate(-card.width / 2, -card.height / 2);
    final r = Offset.zero & card.size;
    final rr = RRect.fromRectAndRadius(r, Radius.circular(layout.cardRadius));
    // No rounded clip: on a phone's OpenGL ES each one is a stencil pass, a dozen per frame in the dock. The card's
    // shape is its fill, a banner is drawn through an image shader in that shape, and a plain rectangle clip (cheap,
    // a scissor) keeps a long name inside.
    canvas.clipRect(r);
    final img = art[app.package];
    final banner = app.banner;
    if (img != null && AppArt.isBanner(img.width, img.height)) {
      // The app's banner, centre-cropped over the card (ImageView CENTER_CROP); the card's fill shows only where the
      // banner is see-through.
      canvas.drawRRect(rr, Paint()..color = const Color(0xFF1C1C1E));
      final src = _WallpaperPainter.centerCrop(img.width.toDouble(), img.height.toDouble(), r.width / r.height);
      final k = r.width / src.width;
      final m = Matrix4.identity()
        ..scaleByDouble(k, k, 1, 1)
        ..translateByDouble(-src.left, -src.top, 0, 1);
      canvas.drawRRect(
        rr,
        Paint()
          ..shader = ui.ImageShader(
            img,
            TileMode.clamp,
            TileMode.clamp,
            m.storage,
            filterQuality: FilterQuality.medium,
          ),
      );
    } else if (banner != null) {
      canvas.drawRRect(rr, Paint()..color = banner);
      _bannerMark(canvas, r, app);
    } else {
      canvas.drawRRect(rr, Paint()..color = const Color(0xFF1C1C1E));
      // The icon: 48 dp, centred, then lifted by its 14 dp bottom margin (FrameLayout centres first and subtracts
      // the margin after); the label 8 dp from the bottom, in Outfit's default instance (the launcher sets no weight
      // on it, so the variable font's default, 100, is drawn).
      final icon = Rect.fromLTWH((r.width - 48) / 2, (r.height - 48) / 2 - 14, 48, 48);
      if (img != null) {
        // The app's own icon, fitted into the 48 dp square (ImageView FIT_CENTER).
        final s = math.min(icon.width / img.width, icon.height / img.height);
        final dst = Rect.fromCenter(center: icon.center, width: img.width * s, height: img.height * s);
        canvas.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          dst,
          Paint()..filterQuality = FilterQuality.medium,
        );
      } else {
        _icon(canvas, icon, app);
      }
      final label = _text(
        app.name,
        switch (labels) {
          final l? => placeStyle(l, FontPlace.labels, 13, const Color(0xFFFFFFFF)),
          null => outfit(13, 100, const Color(0xFFFFFFFF)),
        },
        maxWidth: r.width - 20,
        align: TextAlign.center,
      );
      label.paint(canvas, Offset((r.width - label.width) / 2, r.height - 8 - label.height));
    }
    canvas.restore();
  }

  static void _icon(Canvas c, Rect r, MiniApp app) {
    switch (app.mark) {
      case MiniMark.ring:
        // tv-preview's stand-in apps: a square in the app's colour with a white ring.
        c.drawRect(r, Paint()..color = app.color);
        c.drawCircle(
          r.center,
          r.width * 0.245,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = r.width * 0.055
            ..color = const Color(0xFFFFFFFF),
        );
      case MiniMark.initial:
        c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(r.width * 0.23)), Paint()..color = app.color);
        final t = _text(app.name.characters.first.toUpperCase(), outfit(26, 600, const Color(0xFFFFFFFF)));
        t.paint(c, r.center - Offset(t.width / 2, t.height / 2));
    }
  }

  static void _bannerMark(Canvas c, Rect r, MiniApp app) {
    final name = _text(app.name, outfit(r.height * 0.3, 700, const Color(0xFF282828), em: -0.03));
    name.paint(c, Offset((r.width - name.width) / 2, r.center.dy - name.height / 2));
  }

  @override
  bool shouldRepaint(_DockPainter o) =>
      o.focus != focus ||
      o.from != from ||
      o.scale != scale ||
      o.apps != apps ||
      !identical(o.art, art) ||
      o.icons != icons ||
      o.layout.columns != layout.columns ||
      o.layout.cards.length != layout.cards.length ||
      o.layout.band != layout.band ||
      o.look.dockOpacity != look.dockOpacity ||
      o.look.dockGlass != look.dockGlass ||
      o.look.alwaysShowNames != look.alwaysShowNames ||
      o.look.focusScale != look.focusScale ||
      o.look.focusOvershoot != look.focusOvershoot ||
      o.look.dockRow != look.dockRow ||
      o.look.glass.iconDock != look.glass.iconDock ||
      o.look.glass.shine != look.glass.shine ||
      o.docked != docked ||
      o.look.glass.plainFocus != look.glass.plainFocus ||
      o.look.columns != look.columns ||
      o.layout.cards.first != layout.cards.first ||
      o.labels != labels;
}

/// The glass dock's panel (DockGlass.bake): a soft shadow outside it; inside, glass_strip (the wallpaper's bottom,
/// blurred by this app when the theme was made) lined up with the screen at the blur's alpha, glass_rim over it, a cool
/// grey tint for what isn't clear, a highlight along the top, the shine's gloss, and a 1 px edge, bright at the top.
/// Without the pictures yet, the panel is drawn frosted, a light fill in their place.
class _PanelPainter extends CustomPainter {
  _PanelPainter(this.glass, this.strip, this.rim, this.scale);
  final GlassLook glass;
  final ui.Image? strip, rim;
  final double scale;

  static const _tint = 0xB4BCCC;
  static const _edgeMiddle = 0.34, _edgeBottom = 0.24;
  static const _glossMiddle = 0.36, _glossBody = 0.34, _glossEnd = 0.52;

  @override
  void paint(Canvas canvas, Size size) {
    _counted('panel');
    canvas.scale(scale);
    const d = HomeLayout.density;
    final p = glass.panelPx;
    final rect = Rect.fromLTWH(p.left / d, p.top / d, p.width / d, p.height / d);
    final radius = glass.radiusPx / d;
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    // The shadow, 16 dp soft and 6 dp down, outside the panel only: rings stand in for the blur.
    final shadow = GlassLook.shadowAlpha(glass.intensity);
    final under = rect.translate(0, 3);
    const rings = 8, reach = 8.0;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = reach / rings + 0.25;
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(20))
        ..addRRect(rr),
    );
    for (var i = 0; i < rings; i++) {
      final o = reach / rings * (i + 0.5) - 2;
      final k = 1 - (i + 0.5) / rings;
      ring.color = Color.fromRGBO(0, 0, 0, shadow * 0.45 * k);
      canvas.drawRRect(RRect.fromRectAndRadius(under.inflate(o), Radius.circular(radius + o)), ring);
    }
    canvas.restore();
    final blur = GlassLook.blurAlpha(glass.transparency);
    final s = strip;
    if (s != null) {
      final k = HomeLayout.screen.width / s.width;
      final m = Matrix4.identity()
        ..translateByDouble(0, HomeLayout.screen.height - s.height * k, 0, 1)
        ..scaleByDouble(k, k, 1, 1);
      canvas.drawRRect(
        rr,
        Paint()
          ..color = Color.fromRGBO(255, 255, 255, blur)
          ..shader = ui.ImageShader(s, TileMode.clamp, TileMode.clamp, m.storage, filterQuality: FilterQuality.medium),
      );
      final b = rim;
      if (b != null) {
        canvas.drawImageRect(
          b,
          Rect.fromLTWH(0, 0, b.width.toDouble(), b.height.toDouble()),
          rect,
          Paint()
            ..color = Color.fromRGBO(255, 255, 255, blur)
            ..filterQuality = FilterQuality.medium,
        );
      }
    } else {
      canvas.drawRRect(rr, Paint()..color = const Color(0x33DDE2EA));
    }
    canvas.drawRRect(
      rr,
      Paint()..color = Color(((GlassLook.tintAlpha(glass.transparency) * 255).round() << 24) | _tint),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..shader = ui.Gradient.linear(rect.topCenter, Offset(rect.center.dx, rect.top + rect.height * 0.42), [
          Color.fromRGBO(255, 255, 255, GlassLook.highlightAlpha(glass.intensity)),
          const Color(0x00FFFFFF),
        ]),
    );
    if (glass.shine > 0) {
      final g = GlassLook.glossAlpha(glass.shine);
      canvas.drawRRect(
        rr,
        Paint()
          ..shader = ui.Gradient.linear(
            rect.topCenter,
            Offset(rect.center.dx, rect.top + rect.height * _glossEnd),
            [
              Color.fromRGBO(255, 255, 255, g),
              Color.fromRGBO(255, 255, 255, g * _glossMiddle),
              const Color(0x00FFFFFF),
            ],
            const [0, _glossBody / _glossEnd, 1],
          ),
      );
    }
    final e = GlassLook.edgeAlpha(glass.intensity, glass.shine);
    canvas.drawRRect(
      rr.deflate(0.25),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..shader = ui.Gradient.linear(
          rect.topCenter,
          rect.bottomCenter,
          [
            Color.fromRGBO(255, 255, 255, e),
            Color.fromRGBO(255, 255, 255, e * _edgeMiddle),
            Color.fromRGBO(255, 255, 255, e * _edgeBottom),
          ],
          const [0, 0.3, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_PanelPainter o) =>
      o.glass.pictureKey(dim: 0) != glass.pictureKey(dim: 0) ||
      o.glass.transparency != glass.transparency ||
      o.glass.shine != glass.shine ||
      o.strip != strip ||
      o.rim != rim ||
      o.scale != scale;
}

/// The launcher's pill icons (res/drawable, 24 x 24 vector paths), drawn with a minimal path reader.
abstract final class LauncherIcons {
  static const input =
      'M18,7V4c0,-1.1 -0.9,-2 -2,-2H8C6.9,2 6,2.9 6,4v3H5v6l3,6v3h8v-3l3,-6V7H18zM8,4h8v3h-2V5h-1v2h-2V5h-1v2H8V4z';
  static const wifi =
      'M1,9l2,2c4.97,-4.97 13.03,-4.97 18,0l2,-2C16.93,2.93 7.08,2.93 1,9zM9,17l3,3 3,-3c-1.65,-1.66 -4.34,-1.66 -6,0z'
      'M5,13l2,2c2.76,-2.76 7.24,-2.76 10,0l2,-2C15.14,9.14 8.87,9.14 5,13z';
  static const settings =
      'M19.14,12.94c0.04,-0.3 0.06,-0.61 0.06,-0.94c0,-0.32 -0.02,-0.64 -0.07,-0.94l2.03,-1.58c0.18,-0.14 0.23,-0.41 '
      '0.12,-0.61l-1.92,-3.32c-0.12,-0.22 -0.37,-0.29 -0.59,-0.22l-2.39,0.96c-0.5,-0.38 -1.03,-0.7 -1.62,-0.94L14.4,'
      '2.81c-0.04,-0.24 -0.24,-0.41 -0.48,-0.41h-3.84c-0.24,0 -0.43,0.17 -0.47,0.41L9.25,5.35C8.66,5.59 8.12,5.92 '
      '7.63,6.29L5.24,5.33c-0.22,-0.08 -0.47,0 -0.59,0.22L2.74,8.87C2.62,9.08 2.66,9.34 2.86,9.48l2.03,1.58C4.84,'
      '11.36 4.8,11.69 4.8,12s0.02,0.64 0.07,0.94l-2.03,1.58c-0.18,0.14 -0.23,0.41 -0.12,0.61l1.92,3.32c0.12,0.22 '
      '0.37,0.29 0.59,0.22l2.39,-0.96c0.5,0.38 1.03,0.7 1.62,0.94l0.36,2.54c0.05,0.24 0.24,0.41 0.48,0.41h3.84c0.24,'
      '0 0.44,-0.17 0.47,-0.41l0.36,-2.54c0.59,-0.24 1.13,-0.56 1.62,-0.94l2.39,0.96c0.22,0.08 0.47,0 0.59,-0.22l1.92,'
      '-3.32c0.12,-0.22 0.07,-0.47 -0.12,-0.61L19.14,12.94zM12,15.6c-1.98,0 -3.6,-1.62 -3.6,-3.6s1.62,-3.6 3.6,-3.6s'
      '3.6,1.62 3.6,3.6S13.98,15.6 12,15.6z';

  static const swapVert = 'M16,17.01V10h-2v7.01h-3L15,21l4,-3.99h-3zM9,3L5,6.99h3V14h2V6.99h3L9,3z';

  static final _cache = <String, Path>{};

  static void paint(Canvas c, String data, Rect box, Color color) {
    final p = _cache.putIfAbsent(data, () => parse(data));
    c.save();
    c.translate(box.left, box.top);
    c.scale(box.width / 24, box.height / 24);
    c.drawPath(p, Paint()..color = color);
    c.restore();
  }

  /// SVG path data with M L H V C S Z, absolute and relative: what the launcher's icons use.
  static Path parse(String d) {
    final p = Path();
    final tokens = RegExp(r'[MmLlHhVvCcSsZz]|-?\d*\.?\d+(?:[eE][-+]?\d+)?').allMatches(d).map((m) => m[0]!).toList();
    var i = 0, cmd = 'M';
    var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0, cx = 0.0, cy = 0.0;
    double n() => double.parse(tokens[i++]);
    while (i < tokens.length) {
      if (RegExp(r'[A-Za-z]').hasMatch(tokens[i])) cmd = tokens[i++];
      final rel = cmd == cmd.toLowerCase();
      final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
      switch (cmd.toUpperCase()) {
        case 'M':
          x = ox + n();
          y = oy + n();
          p.moveTo(x, y);
          sx = cx = x;
          sy = cy = y;
          cmd = rel ? 'l' : 'L';
        case 'L':
          x = ox + n();
          y = oy + n();
          p.lineTo(x, y);
          cx = x;
          cy = y;
        case 'H':
          x = ox + n();
          p.lineTo(x, y);
          cx = x;
          cy = y;
        case 'V':
          y = (rel ? y : 0.0) + n();
          p.lineTo(x, y);
          cx = x;
          cy = y;
        case 'C':
          final x1 = ox + n(), y1 = oy + n(), x2 = ox + n(), y2 = oy + n();
          x = ox + n();
          y = oy + n();
          p.cubicTo(x1, y1, x2, y2, x, y);
          cx = x2;
          cy = y2;
        case 'S':
          final x1 = 2 * x - cx, y1 = 2 * y - cy;
          final x2 = ox + n(), y2 = oy + n();
          x = ox + n();
          y = oy + n();
          p.cubicTo(x1, y1, x2, y2, x, y);
          cx = x2;
          cy = y2;
        case 'Z':
          p.close();
          x = cx = sx;
          y = cy = sy;
      }
    }
    return p;
  }
}
