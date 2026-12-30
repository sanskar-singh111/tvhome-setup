// The Wallpaper page: a photo of the person's own in place of the theme's picture, cropped to the TV's shape, and how
// much the wallpaper is dimmed (the launcher's wallpaper_dim) so the clock and the dock stay easy to read.
//
// The crop box shows the whole photo with the TV's 16:9 frame over it: drag the frame to move it; pinch, scroll or
// the Zoom slider to zoom. Every move shows on the mini TV as it happens (drawn straight from the photo while a finger
// or the mouse is on it); once it settles the TV's picture is made (wallpaper_photo.dart). A finger that starts on
// the box always moves the frame, never the page, so the box takes the gesture at once.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform/pick_photo.dart';
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/form_factor.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'editor_controller.dart';
import 'wallpaper_photo.dart';

/// Whether the crop is moved by touch (a phone or tablet) or with a mouse, for the hint.
bool _touch(BuildContext context) => FormFactor.of(context).isPhone || Platform.isAndroid || Platform.isIOS;

/// The picker "Use my own photo" opens; tests put a photo of their own here.
Future<Uint8List?> Function() wallpaperPicker = pickPhoto;

/// Opens the system's picker and the photo chosen in it, for the wallpaper or the screensaver.
Future<void> chooseWallpaperPhoto(EditorController e, {PhotoSlot slot = PhotoSlot.wallpaper}) async {
  final Uint8List? bytes;
  try {
    bytes = await wallpaperPicker();
  } on PickProblem catch (p) {
    e.setup.log.add('${slot.name}: picker: ${p.message}');
    e.showPhotoProblem(p.message, slot: slot);
    return;
  } catch (err) {
    e.setup.log.add('${slot.name}: picker failed: $err');
    e.showPhotoProblem('The photo couldn\'t be opened.', slot: slot);
    return;
  }
  if (bytes == null) return; // cancelled
  await e.usePhoto(bytes, slot: slot);
}

/// The Wallpaper page, scrolling, [width] wide inside [padding]: the panel on a computer, the sheet on a phone.
class WallpaperPage extends StatelessWidget {
  const WallpaperPage({
    super.key,
    required this.e,
    required this.width,
    this.padding = EdgeInsets.zero,
    this.trailing = const [],
    this.bottom = 0,
  });
  final EditorController e;
  final double width;
  final EdgeInsets padding;
  final List<Widget> trailing;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final p = e.photo;
    return SingleChildScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (p == null) ..._ownPicture(context) else ..._photo(context, p),
          if (e.photoProblem case final problem? when e.problemSlot == PhotoSlot.wallpaper) ...[
            const SizedBox(height: Space.m),
            MarkLine(mark: const Mark.problem(), title: problem),
          ],
          const SizedBox(height: Space.xl),
          Semantics(header: true, child: Text('Brightness', style: Type.label)),
          const SizedBox(height: Space.xs),
          ControlRow(
            label: 'Dim the wallpaper',
            detail: 'Darker keeps the clock and the dock easy to read',
            stacked: true,
            control: GlassSlider(
              value: e.wallpaperDim,
              min: 0,
              max: PhotoRules.maxDim,
              step: 5,
              label: 'Dim the wallpaper',
              format: (v) => '$v%',
              width: width - 44 - Space.m,
              onChanged: e.setWallpaperDim,
            ),
          ),
          _BrightClock(e: e),
          ...trailing,
          SizedBox(height: bottom),
        ],
      ),
    );
  }

  List<Widget> _ownPicture(BuildContext context) => [
    Text(switch (e.ownWallpaper) {
      OwnWallpaper.none => 'The theme\'s own picture is on the TV.',
      OwnWallpaper.here => 'Your own photo is on the TV.',
      OwnWallpaper.notHere => 'Your own photo is on the TV. It shows here once the TV is connected.',
    }, style: Type.body),
    const SizedBox(height: Space.m),
    if (e.openingPhoto && e.openingSlot == PhotoSlot.wallpaper)
      const PageBusy('Opening the photo')
    else
      AppButton(
        label: e.ownWallpaper == OwnWallpaper.none ? 'Use my own photo' : 'Choose another photo',
        icon: AppIcons.image,
        expand: true,
        onPressed: () => _choose(),
      ),
    const SizedBox(height: Space.s),
    Text(
      'It\'s cropped to the TV\'s shape and sent as a 1920 x 1080 picture, without its location or camera details.',
      style: Type.bodySmall,
    ),
  ];

  Future<void> _choose() => chooseWallpaperPhoto(e);

  List<Widget> _photo(BuildContext context, ThemePhoto p) => [
    ...photoCropControls(context, e, p, width: width),
    const SizedBox(height: Space.s),
    AppButton.secondary(label: 'Use the theme\'s picture', expand: true, onPressed: e.removePhoto),
  ];
}

/// A photo being cropped for the TV, in [slot]: the hint, the crop box, Zoom, whether the TV's picture is ready, and
/// Choose another photo. The Wallpaper and Screensaver pages both use it.
List<Widget> photoCropControls(
  BuildContext context,
  EditorController e,
  ThemePhoto p, {
  required double width,
  PhotoSlot slot = PhotoSlot.wallpaper,
}) {
  final zoomPercent = (p.crop.zoom * 100).round();
  final pp = p.prepared;
  return [
    Text(
      _touch(context) ? 'Drag the frame to move it. Pinch to zoom.' : 'Drag the frame to move it. Scroll to zoom.',
      style: Type.bodySmall,
    ),
    const SizedBox(height: Space.s),
    CropBox(e: e, photo: p, width: width, slot: slot),
    const SizedBox(height: Space.s),
    ControlRow(
      label: 'Zoom',
      stacked: true,
      control: GlassSlider(
        value: zoomPercent.clamp(100, (PhotoRules.maxZoom * 100).round()),
        min: 100,
        max: (PhotoRules.maxZoom * 100).round(),
        step: 10,
        label: 'Zoom',
        format: (v) => '$v%',
        width: width - 44 - Space.m,
        onChanged: (v) => e.setCrop(p.crop.zoomedTo(v / 100, p.source.size), slot: slot),
      ),
    ),
    const SizedBox(height: Space.xs),
    if (p.problem != null)
      MarkLine(mark: const Mark.problem(), title: p.problem!)
    else if (!p.ready)
      const PageBusy('Preparing the photo for the TV')
    else ...[
      MarkLine(
        mark: const Mark.done(),
        title: 'Ready for the TV',
        detail: '1920 x 1080, ${_kb(pp!.jpeg.length)}, no location or camera details.',
      ),
      if (pp.soft)
        const MarkLine(
          mark: Mark.info(),
          title: 'This part of the photo is small',
          detail: 'It\'s stretched to fill the TV, so it may look soft. Zoom out or choose a larger photo.',
        ),
    ],
    const SizedBox(height: Space.m),
    if (e.openingPhoto && e.openingSlot == slot)
      const PageBusy('Opening the photo')
    else
      AppButton.secondary(
        label: 'Choose another photo',
        icon: AppIcons.image,
        expand: true,
        onPressed: e.openingPhoto ? null : () => chooseWallpaperPhoto(e, slot: slot),
      ),
  ];
}

String _kb(int bytes) =>
    bytes >= 1024 * 1024 ? '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB' : '${(bytes / 1024).round()} KB';

/// A spinner and what's being done, one line tall.
class PageBusy extends StatelessWidget {
  const PageBusy(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: Sizes.minTap,
    child: Row(
      children: [
        const SizedBox(width: 22, child: Center(child: Spinner())),
        const SizedBox(width: Space.m),
        Expanded(
          child: Semantics(liveRegion: true, child: Text(text, style: Type.body)),
        ),
      ],
    ),
  );
}

/// The warning when the picture is very bright behind the clock, with the least dim that fixes it.
class _BrightClock extends StatelessWidget {
  const _BrightClock({required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    final samples = e.clockSamples;
    if (samples == null || samples.isEmpty) return const SizedBox.shrink();
    final dim = e.wallpaperDim;
    if (!ClockTone.tooBright(samples, dim)) return const SizedBox.shrink();
    final enough = ClockTone.enoughDim(samples);
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MarkLine(
            mark: const Mark.problem(),
            title: 'Very bright behind the clock',
            detail: enough == null
                ? 'The clock may be hard to read even dimmed. Move the frame so a darker part sits at the top left.'
                : 'Dim it to $enough% or more so the clock stays easy to read, or move the frame.',
          ),
          if (enough != null) ...[
            const SizedBox(height: Space.s),
            AppButton.secondary(label: 'Dim to $enough%', expand: true, onPressed: () => e.setWallpaperDim(enough)),
          ],
        ],
      ),
    );
  }
}

/// The whole photo with the TV's 16:9 frame over it; what's outside the frame is darkened.
class CropBox extends StatefulWidget {
  const CropBox({
    super.key,
    required this.e,
    required this.photo,
    required this.width,
    this.slot = PhotoSlot.wallpaper,
  });
  final EditorController e;
  final ThemePhoto photo;
  final double width;

  /// Which photo the box crops: the wallpaper's or the screensaver's.
  final PhotoSlot slot;

  @override
  State<CropBox> createState() => _CropBoxState();
}

class _CropBoxState extends State<CropBox> {
  PhotoCrop? _startCrop;
  double _startZoom = 1;
  Offset? _last;
  bool _focused = false;

  ThemePhoto get p => widget.photo;
  ui.Size get photo => p.source.size;

  /// How the photo fits in the box: the box is as wide as the page and at most as tall as it is wide.
  ({double k, Size box}) get _fit {
    final maxH = widget.width;
    final k = math.min(widget.width / photo.width, maxH / photo.height);
    return (k: k, box: Size(photo.width * k, photo.height * k));
  }

  void _set(PhotoCrop c, {bool moving = false}) => widget.e.setCrop(c, moving: moving, slot: widget.slot);

  void _start(ScaleStartDetails d) {
    _startCrop = p.crop;
    _startZoom = p.crop.zoom;
    _last = d.localFocalPoint;
  }

  void _update(ScaleUpdateDetails d) {
    final k = _fit.k;
    final last = _last ?? d.localFocalPoint;
    _last = d.localFocalPoint;
    var c = p.crop.movedBy((d.localFocalPoint - last) / k, photo);
    if (d.pointerCount > 1 && d.scale != 1) {
      // Spreading the fingers makes the frame smaller: zooms in, about the point between them.
      c = c.zoomedTo(_startZoom * d.scale, photo, keep: d.localFocalPoint / k);
    }
    _set(c, moving: true);
  }

  void _end(ScaleEndDetails d) {
    _set(p.crop);
    if (_startCrop != p.crop) widget.e.setup.log.mark('${widget.slot.name}: crop ${p.crop}');
    _startCrop = null;
    _last = null;
  }

  void _wheel(PointerSignalEvent ev) {
    if (ev is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(ev, (ev) {
      final s = ev as PointerScrollEvent;
      final z = p.crop.zoom * math.pow(1.0015, -s.scrollDelta.dy);
      _set(p.crop.zoomedTo(z, photo, keep: s.localPosition / _fit.k));
    });
  }

  void _nudge(Offset by) => _set(p.crop.movedBy(by * (p.crop.rectIn(photo).width / 20), photo));
  void _zoomBy(double f) => _set(p.crop.zoomedTo(p.crop.zoom * f, photo));

  @override
  Widget build(BuildContext context) {
    final fit = _fit;
    final frame = p.crop.rectIn(photo);
    final shown = Rect.fromLTWH(frame.left * fit.k, frame.top * fit.k, frame.width * fit.k, frame.height * fit.k);
    final box = CustomPaint(size: fit.box, painter: _CropPainter(p.source.image, shown, _focused));
    return Center(
      child: Semantics(
        label: 'Crop frame on your photo',
        value: '${(p.crop.zoom * 100).round()}% zoom',
        hint: 'Shows which part of the photo the TV gets',
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Move left'): () => _nudge(const Offset(-1, 0)),
          const CustomSemanticsAction(label: 'Move right'): () => _nudge(const Offset(1, 0)),
          const CustomSemanticsAction(label: 'Move up'): () => _nudge(const Offset(0, -1)),
          const CustomSemanticsAction(label: 'Move down'): () => _nudge(const Offset(0, 1)),
          const CustomSemanticsAction(label: 'Zoom in'): () => _zoomBy(1.1),
          const CustomSemanticsAction(label: 'Zoom out'): () => _zoomBy(1 / 1.1),
        },
        excludeSemantics: true,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.move,
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowLeft): _Nudge(Offset(-1, 0)),
            SingleActivator(LogicalKeyboardKey.arrowRight): _Nudge(Offset(1, 0)),
            SingleActivator(LogicalKeyboardKey.arrowUp): _Nudge(Offset(0, -1)),
            SingleActivator(LogicalKeyboardKey.arrowDown): _Nudge(Offset(0, 1)),
            SingleActivator(LogicalKeyboardKey.equal): _Zoom(1.1),
            SingleActivator(LogicalKeyboardKey.add): _Zoom(1.1),
            SingleActivator(LogicalKeyboardKey.minus): _Zoom(1 / 1.1),
          },
          actions: {
            _Nudge: CallbackAction<_Nudge>(onInvoke: (n) => _nudge(n.by)),
            _Zoom: CallbackAction<_Zoom>(onInvoke: (z) => _zoomBy(z.by)),
          },
          child: Listener(
            onPointerSignal: _wheel,
            child: RawGestureDetector(
              gestures: {
                _EagerScale: GestureRecognizerFactoryWithHandlers<_EagerScale>(
                  _EagerScale.new,
                  (r) => r
                    ..onStart = _start
                    ..onUpdate = _update
                    ..onEnd = _end,
                ),
              },
              child: box,
            ),
          ),
        ),
      ),
    );
  }
}

class _Nudge extends Intent {
  const _Nudge(this.by);
  final Offset by;
}

class _Zoom extends Intent {
  const _Zoom(this.by);
  final double by;
}

/// Takes the gesture as soon as a finger lands on the box, so dragging the frame never scrolls the page under it.
class _EagerScale extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.frame, this.focused);
  final ui.Image image;
  final Rect frame;
  final bool focused;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    final r = RRect.fromRectAndRadius(all, const Radius.circular(Radii.button));
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      all,
      Paint()..filterQuality = FilterQuality.medium,
    );
    // Outside the frame: darkened, so the part the TV gets stands out.
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(all), Path()..addRect(frame)),
      Paint()..color = const Color(0x99000000),
    );
    canvas.restore();
    // The frame: a white line, thicker at the corners, and a ring when it has keyboard focus.
    final line = Paint()
      ..color = Palette.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRect(frame.deflate(0.75), line);
    final corner = math.min(18.0, frame.shortestSide / 3);
    final thick = Paint()
      ..color = Palette.white
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    for (final (o, dx, dy) in [
      (frame.topLeft, 1.0, 1.0),
      (frame.topRight, -1.0, 1.0),
      (frame.bottomLeft, 1.0, -1.0),
      (frame.bottomRight, -1.0, -1.0),
    ]) {
      final c = o + Offset(dx * 1.5, dy * 1.5);
      canvas.drawLine(c, c + Offset(dx * corner, 0), thick);
      canvas.drawLine(c, c + Offset(0, dy * corner), thick);
    }
    if (focused) {
      canvas.drawRRect(
        r.deflate(1),
        Paint()
          ..color = Palette.focusRing
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_CropPainter o) => o.image != image || o.frame != frame || o.focused != focused;
}
