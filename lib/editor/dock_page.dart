// The Dock page: the dock's apps in order (drag to move them on a computer, touch and hold then drag on a phone), the
// picked app's glow colour and the lines above the dock, and the TV's other apps to add. Every change is a change to
// the theme's config.json (dock_apps, app_colors, dock_taglines; editor_controller.dart), so it shows on the mini TV at
// once and reaches the TV with Put on TV.
//
// Ported from TV Studio's Dock apps page, less what this app can't do yet (logos, names): the list with its order,
// "Take it from the picture" for the glow, and a line per return to Home.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/app_art.dart';
import '../core/glass.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/field.dart';
import '../ui/form_factor.dart';
import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import 'app_colour.dart';
import 'editor_controller.dart';
import 'home_look.dart';
import 'mini_apps.dart';

/// Ready-made glow colours: the big apps' own and a few calm ones, all bright enough to glow on a dark wallpaper.
const glowSwatches = [
  Color(0xFFE50914),
  Color(0xFFFF6A13),
  Color(0xFFF5B400),
  Color(0xFF1DB954),
  Color(0xFF00A8A8),
  Color(0xFF1A98FF),
  Color(0xFF3D5AFE),
  Color(0xFFB5D334),
  Color(0xFFE91E63),
  Color(0xFFFFFFFF),
];

/// Whether moving an app starts with touch and hold (phones and tablets) or straight away (a mouse).
bool dockDragNeedsHold(BuildContext context) => FormFactor.of(context).isPhone || Platform.isAndroid || Platform.isIOS;

/// The Dock page, scrolling, [width] wide inside [padding]: the panel on a computer, the sheet on a phone. [trailing]
/// goes after it inside the padding, [bottom] is room after everything.
///
/// A change to one app rebuilds that app's row and nothing else of the list: each row, the picked app's detail and
/// each app to add is kept and handed back as the very same widget while what it shows hasn't changed, so a
/// keystroke in a line or a new colour doesn't rebuild the whole page.
class DockPage extends StatefulWidget {
  const DockPage({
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
  State<DockPage> createState() => _DockPageState();
}

class _DockPageState extends State<DockPage> {
  final _kept = <String, (Object?, Widget)>{};

  /// The widget made last time for [id] while [key] is the same; else a new one from [make].
  Widget _keep(String id, Object? key, Widget Function() make) {
    final hit = _kept[id];
    if (hit != null && hit.$1 == key) return hit.$2;
    final w = make();
    _kept[id] = (key, w);
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.e;
    final entries = e.dockEntries;
    final hold = dockDragNeedsHold(context);
    final picked = e.picked;
    final pickedEntry = entries.where((d) => d.app.package == picked).firstOrNull;
    final places = e.dockPlaces;
    final onTv = entries.where((d) => d.onTv).length;
    final others = e.notInDock;
    final themeId = e.theme.manifest.id;
    final glassDock = e.glassLook.iconDock;
    final docked = e.dockedCount;

    Widget row(int i) {
      final d = entries[i], a = d.app, p = a.package;
      final glow = e.glowOf(p), art = e.art.images[p];
      final last = i == entries.length - 1;
      // The row itself is kept while what it shows is the same, wherever it moved to; only the thin wrapper that
      // knows its index is new.
      final shown = _keep(
        'row/$p',
        (i + 1, a.name, a.color, glow, art, d.onTv, d.inDock, p == picked, hold, i == 0, last, glassDock),
        () => DockRow(
          entry: d,
          glassDock: glassDock,
          place: i + 1,
          selected: p == picked,
          glow: glow,
          art: art,
          handle: !hold,
          onTap: () => e.pick(p),
          onMove: (by) {
            final at = e.dock.indexOf(p);
            e.moveInDock(at, at + by);
          },
          canMoveLeft: i > 0,
          canMoveRight: !last,
        ),
      );
      return Padding(
        key: ValueKey(p),
        padding: const EdgeInsets.only(bottom: Space.xs),
        child: hold
            ? ReorderableDelayedDragStartListener(index: i, child: shown)
            : ReorderableDragStartListener(index: i, child: shown),
      );
    }

    Widget? detail;
    if (pickedEntry != null) {
      final a = pickedEntry.app, p = a.package, look = HomeLook.fromConfig(e.config);
      final index = entries.indexOf(pickedEntry);
      detail = Padding(
        padding: const EdgeInsets.only(top: Space.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _keep(
              'glow',
              (themeId, p, a.name, e.chosenGlows[p], e.autoGlowOf(p), look.appGlow || look.ambientGlow),
              () => _GlowSection(
                key: ValueKey('glow/$p'),
                e: e,
                app: a,
                chosen: e.chosenGlows[p],
                auto: e.autoGlowOf(p),
                glowShows: look.appGlow || look.ambientGlow,
              ),
            ),
            const SizedBox(height: Space.xl),
            // Kept while typing: the section follows its own fields, and the controller for changes made elsewhere.
            _keep('lines', (themeId, p, a.name), () => _LinesSection(key: ValueKey('lines/$themeId/$p'), e: e, app: a)),
            const SizedBox(height: Space.xl),
            _keep('moves', (
              p,
              a.name,
              index,
              entries.length,
            ), () => _Moves(e: e, app: a, index: index, count: entries.length)),
          ],
        ),
      );
    }

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: widget.padding,
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: _keep('glass', (
                  themeId,
                  e.glassLook.pictureKey(dim: 0),
                  e.glassLook.transparency,
                  e.glassLook.shine,
                  e.glassLook.sweep,
                ), () => GlassDockSection(e: e)),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Text(
                    hold ? 'Touch and hold an app, then drag it to move it.' : 'Drag an app to move it.',
                    style: Type.bodySmall,
                  ),
                ),
              ),
              SliverReorderableList(
                itemCount: entries.length,
                onReorderItem: e.moveInDock,
                proxyDecorator: _lifted,
                itemBuilder: (context, i) => row(i),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: Space.xs),
                  child: Text(
                    glassDock
                        ? _glassNote(places, docked)
                        : entries.isEmpty
                        ? 'The dock is empty: its $places places take the TV\'s apps by name.'
                        : onTv < places
                        ? 'The other ${places - onTv == 1 ? 'place takes' : '${places - onTv} places take'} the TV\'s '
                              'other apps by name.'
                        : 'The dock has $places places, one for each app in a row '
                              '(Apps per row, ${FormFactor.of(context).isPhone ? 'under Adjust' : 'on the Theme page'}).',
                    style: Type.bodySmall,
                  ),
                ),
              ),
              if (detail != null) SliverToBoxAdapter(child: detail),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: Space.xl, bottom: Space.s),
                  child: Semantics(header: true, child: Text('Add to the dock', style: Type.label)),
                ),
              ),
              if (others.isEmpty)
                SliverToBoxAdapter(child: Text('Every app on the TV is in the dock.', style: Type.bodySmall))
              else
                SliverList.builder(
                  itemCount: others.length,
                  itemBuilder: (context, i) {
                    final a = others[i], art = e.art.images[a.package];
                    return _keep(
                      'add/${a.package}',
                      (a.name, a.color, art),
                      () => Padding(
                        padding: const EdgeInsets.only(bottom: Space.xs),
                        child: _AddRow(app: a, art: art, onAdd: () => e.addToDock(a.package)),
                      ),
                    );
                  },
                ),
              ...[for (final w in widget.trailing) SliverToBoxAdapter(child: w)],
            ],
          ),
        ),
        SliverToBoxAdapter(child: SizedBox(height: widget.bottom)),
      ],
    );
  }

  /// Where the glass dock puts the TV's apps (AppAdapter.addDockActions): the first apps of this list that the TV has,
  /// up to one per place, before Settings and More apps; the row's other places take the TV's next apps, small and
  /// without a tile; every other app is in More apps.
  static String _glassNote(int places, int docked) {
    final before = docked.clamp(0, places);
    final rest = places - before;
    final first = before == 0
        ? 'No app sits before Settings and More apps: add some here.'
        : 'The first ${before == 1 ? 'app' : '$before apps'} on this list sit before Settings and More apps.';
    final row = rest == 0
        ? ''
        : ' The other ${rest == 1 ? 'place in the row shows' : '$rest places in the row show'} the TV\'s next '
              '${rest == 1 ? 'app' : 'apps'} after More apps, small.';
    return '$first$row Every other app is in More apps.';
  }

  /// A row being moved: lifted a touch, with a shadow under it.
  static Widget _lifted(Widget child, int index, Animation<double> animation) => AnimatedBuilder(
    animation: animation,
    builder: (context, child) => Transform.scale(
      scale: Motion.moves(context) ? 1 + 0.03 * Motion.curve.transform(animation.value) : 1,
      child: child,
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.card),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: child,
    ),
  );
}

/// One app in the dock list: its picture, name and place, its glow colour, and (with a mouse) a handle.
class DockRow extends StatelessWidget {
  const DockRow({
    super.key,
    required this.entry,
    this.glassDock = false,
    required this.place,
    required this.selected,
    required this.glow,
    required this.art,
    required this.handle,
    required this.onTap,
    required this.onMove,
    required this.canMoveLeft,
    required this.canMoveRight,
  });
  final DockEntry entry;

  /// With the glass dock the places are before Settings, and an app after them waits in More apps.
  final bool glassDock;
  final int place;
  final bool selected, handle, canMoveLeft, canMoveRight;
  final Color glow;
  final ui.Image? art;
  final VoidCallback onTap;
  final ValueChanged<int> onMove;

  String get _where => !entry.onTv
      ? 'Not on this TV'
      : entry.inDock
      ? (glassDock ? 'Place $place, before Settings' : 'Place $place')
      : (glassDock ? 'In More apps' : 'After the dock');

  @override
  Widget build(BuildContext context) {
    final a = entry.app;
    final body = GlassCard(
      selected: selected,
      radius: Radii.button,
      padding: const EdgeInsets.fromLTRB(Space.s, Space.s, Space.s, Space.s),
      child: Row(
        children: [
          AppThumb(app: a, art: art),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(a.name, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(_where, style: Type.bodySmall, maxLines: 1),
              ],
            ),
          ),
          const SizedBox(width: Space.s),
          GlowDot(colour: glow),
          if (handle) ...[const SizedBox(width: Space.s), const Icon(AppIcons.drag, color: Palette.white, size: 20)],
        ],
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: '${a.name}, $_where',
      hint: 'Shows its glow colour and lines',
      customSemanticsActions: {
        if (canMoveLeft) const CustomSemanticsAction(label: 'Move left'): () => onMove(-1),
        if (canMoveRight) const CustomSemanticsAction(label: 'Move right'): () => onMove(1),
      },
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => onTap())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Opacity(opacity: entry.onTv ? 1 : Palette.disabledOpacity, child: body),
        ),
      ),
    );
  }
}

class _AddRow extends StatelessWidget {
  const _AddRow({required this.app, required this.art, required this.onAdd});
  final MiniApp app;
  final ui.Image? art;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => GlassCard(
    radius: Radii.button,
    padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.xs, Space.xs),
    child: Row(
      children: [
        AppThumb(app: app, art: art),
        const SizedBox(width: Space.m),
        Expanded(
          child: Text(app.name, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        AppButton.secondary(
          label: 'Add ${app.name} to the dock',
          icon: AppIcons.plus,
          iconOnly: true,
          onPressed: onAdd,
        ),
      ],
    ),
  );
}

/// The app's picture from the TV at a list's size, as the dock shows it: a banner fills the card, an icon sits in the
/// middle of it. Without one (or without a TV), its letter tile.
class AppThumb extends StatelessWidget {
  const AppThumb({super.key, required this.app, required this.art});
  final MiniApp app;
  final ui.Image? art;

  static const size = Size(64, 36);

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.fromSize(
      size: size,
      child: art == null
          ? DecoratedBox(
              decoration: BoxDecoration(color: const Color(0xFF1C1C1E), borderRadius: BorderRadius.circular(6)),
              child: Center(
                child: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: app.color, borderRadius: BorderRadius.circular(5)),
                  child: Text(
                    app.name.characters.first.toUpperCase(),
                    style: Type.label.copyWith(fontSize: 12, height: 1),
                  ),
                ),
              ),
            )
          : CustomPaint(painter: _ThumbPainter(art!)),
    ),
  );
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter(this.img);
  final ui.Image img;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(6));
    canvas.drawRRect(rr, Paint()..color = const Color(0xFF1C1C1E));
    final w = img.width.toDouble(), h = img.height.toDouble();
    if (AppArt.isBanner(img.width, img.height)) {
      // Centre-cropped over the card through an image shader, so no rounded clip is needed.
      final k = (size.width / w > size.height / h) ? size.width / w : size.height / h;
      final m = Matrix4.identity()
        ..translateByDouble((size.width - w * k) / 2, (size.height - h * k) / 2, 0, 1)
        ..scaleByDouble(k, k, 1, 1);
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
    } else {
      final side = size.height - 8;
      final k = (side / w < side / h) ? side / w : side / h;
      final dst = Rect.fromCenter(center: r.center, width: w * k, height: h * k);
      canvas.drawImageRect(img, Rect.fromLTWH(0, 0, w, h), dst, Paint()..filterQuality = FilterQuality.medium);
    }
  }

  @override
  bool shouldRepaint(_ThumbPainter o) => !identical(o.img, img);
}

/// A small square of a glow colour, with an edge so a dark one still shows.
class GlowDot extends StatelessWidget {
  const GlowDot({super.key, required this.colour, this.side = 14});
  final Color colour;
  final double side;

  @override
  Widget build(BuildContext context) => Container(
    width: side,
    height: side,
    decoration: BoxDecoration(
      color: colour,
      borderRadius: BorderRadius.circular(side / 4),
      border: Border.all(color: Palette.outline),
    ),
  );
}

/// The picked dock app's name and glow colour: from its picture, or one chosen by hand (a swatch or a colour code).
/// The glass dock (core/glass.dart): the apps as rounded icons on a clear glass panel, with Settings and More apps
/// at the end of the row, and how the glass looks. The panel's corners follow the icons' size.
class GlassDockSection extends StatelessWidget {
  const GlassDockSection({super.key, required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    final g = e.glassLook, k = GlassLook.keys;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - 44 - Space.m;
        Widget slider(String label, String detail, int value, int min, int max, ValueChanged<int> on, {int step = 5}) =>
            ControlRow(
              label: label,
              detail: detail,
              stacked: true,
              control: GlassSlider(
                value: value,
                min: min,
                max: max,
                step: step,
                label: 'Glass dock ${label.toLowerCase()}',
                format: (v) => '$v',
                width: width,
                onChanged: on,
              ),
            );
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ControlRow(
                label: 'Glass dock',
                detail: 'Icons on clear glass, with Settings and More apps at the end',
                control: GlassSwitch(value: g.iconDock, label: 'Glass dock', onChanged: e.setGlassDock),
              ),
              if (g.iconDock) ...[
                slider(
                  'Glass',
                  'How much glass is behind the icons. 0 is none',
                  g.intensity,
                  0,
                  100,
                  (v) => e.setGlassNumber(k.intensity, v),
                ),
                if (g.intensity > 0) ...[
                  slider(
                    'Clearness',
                    'Above 100 the wallpaper shows through sharper',
                    e.glassClearness,
                    50,
                    150,
                    e.setGlassClearness,
                  ),
                  slider(
                    'Blur',
                    'How soft the wallpaper is through the glass',
                    g.blur,
                    0,
                    100,
                    (v) => e.setGlassNumber(k.blur, v),
                  ),
                  slider(
                    'Shine',
                    'Light along the top of the glass',
                    g.shine,
                    0,
                    100,
                    (v) => e.setGlassNumber(k.shine, v),
                  ),
                ],
                slider(
                  'Icon size',
                  'The glass\'s corners follow it',
                  g.iconSize,
                  GlassLook.iconSizeMin,
                  GlassLook.iconSizeMax,
                  (v) => e.setGlassNumber(k.iconSize, v),
                  step: 2,
                ),
                ControlRow(
                  label: 'In the middle',
                  detail: 'Off starts the row at the left',
                  control: GlassSwitch(value: g.centered, label: 'Dock in the middle', onChanged: e.setDockCentered),
                ),
                if (g.intensity > 0)
                  ControlRow(
                    label: 'Light sweep',
                    detail: 'A slow light across the glass now and then',
                    control: GlassSwitch(value: g.sweep, label: 'Light sweep', onChanged: e.setGlassSweep),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _GlowSection extends StatefulWidget {
  const _GlowSection({
    super.key,
    required this.e,
    required this.app,
    required this.chosen,
    required this.auto,
    required this.glowShows,
  });
  final EditorController e;
  final MiniApp app;
  final Color? chosen;
  final Color auto;
  final bool glowShows;

  @override
  State<_GlowSection> createState() => _GlowSectionState();
}

class _GlowSectionState extends State<_GlowSection> {
  /// Each swatch, kept while it's picked or not as before: a new colour rebuilds the two that changed.
  final _swatches = <int, (bool, Widget)>{};

  Widget _swatch(Color c) {
    final selected = c.toARGB32() == widget.chosen?.toARGB32();
    final hit = _swatches[c.toARGB32()];
    if (hit != null && hit.$1 == selected) return hit.$2;
    final p = widget.app.package, e = widget.e;
    final w = _Swatch(colour: c, selected: selected, onTap: () => e.setGlow(p, c));
    _swatches[c.toARGB32()] = (selected, w);
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.e, a = widget.app, p = a.package, chosen = widget.chosen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(a.name, style: Type.heading, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(height: Space.l),
        Text('Glow colour', style: Type.label),
        ControlRow(
          label: 'From its picture',
          detail: chosen == null ? AppColour.hex(widget.auto) : null,
          control: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (chosen == null) GlowDot(colour: widget.auto, side: 22),
              GlassSwitch(
                value: chosen == null,
                label: 'Glow colour from its picture',
                onChanged: (v) => e.setGlow(p, v ? null : widget.auto),
              ),
            ],
          ),
        ),
        if (chosen != null) ...[
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [for (final c in glowSwatches) _swatch(c)]),
          const SizedBox(height: Space.s),
          _HexField(key: ValueKey('hex/$p'), colour: chosen, onColour: (c) => e.setGlow(p, c)),
        ],
        if (!widget.glowShows) ...[
          const SizedBox(height: Space.s),
          Text('The glow is off in this theme, so the colour doesn\'t show yet.', style: Type.bodySmall),
          const SizedBox(height: Space.s),
          AppButton.secondary(
            label: 'Turn the glow on',
            expand: true,
            onPressed: () => e.set(adjustments.firstWhere((x) => x.key == 'app_glow'), true),
          ),
        ],
      ],
    );
  }
}

/// Moving the picked app along the dock with buttons (the keyboard's and a screen reader's way), and taking it out.
class _Moves extends StatelessWidget {
  const _Moves({required this.e, required this.app, required this.index, required this.count});
  final EditorController e;
  final MiniApp app;
  final int index, count;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          AppButton.secondary(
            label: 'Move ${app.name} left',
            icon: AppIcons.arrowLeft,
            iconOnly: true,
            onPressed: index > 0 ? () => e.moveInDock(index, index - 1) : null,
          ),
          const SizedBox(width: Space.s),
          AppButton.secondary(
            label: 'Move ${app.name} right',
            icon: AppIcons.arrowRight,
            iconOnly: true,
            onPressed: index < count - 1 ? () => e.moveInDock(index, index + 1) : null,
          ),
          const SizedBox(width: Space.m),
          Expanded(child: Text('Move it along the dock', style: Type.bodySmall)),
        ],
      ),
      const SizedBox(height: Space.s),
      AppButton.secondary(
        label: 'Take it out of the dock',
        expand: true,
        onPressed: () => e.removeFromDock(app.package),
      ),
    ],
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.colour, required this.selected, required this.onTap});
  final Color colour;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: 'Glow colour ${AppColour.hex(colour)}',
    excludeSemantics: true,
    child: FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => onTap())},
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.square(
          dimension: Sizes.minTap,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: selected ? Palette.white : Palette.outline, width: selected ? 2 : 1),
              ),
              padding: const EdgeInsets.all(3),
              child: DecoratedBox(
                decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(6)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The colour as #RRGGBB, applied as soon as what's typed is one.
class _HexField extends StatefulWidget {
  const _HexField({super.key, required this.colour, required this.onColour});
  final Color colour;
  final ValueChanged<Color> onColour;

  @override
  State<_HexField> createState() => _HexFieldState();
}

class _HexFieldState extends State<_HexField> {
  late final _text = TextEditingController(text: AppColour.hex(widget.colour))..addListener(_typed);

  void _typed() {
    final t = _text.text.trim();
    final c = HomeLook.parseColor(t.startsWith('#') ? t : '#$t');
    if (c != null && t.replaceAll('#', '').length == 6 && c.toARGB32() != widget.colour.toARGB32()) {
      widget.onColour(c);
    }
  }

  @override
  void didUpdateWidget(_HexField old) {
    super.didUpdateWidget(old);
    final now = AppColour.hex(widget.colour);
    // A swatch was picked: show it, unless it's what's being typed.
    final typed = HomeLook.parseColor(_text.text.trim().startsWith('#') ? _text.text.trim() : '#${_text.text.trim()}');
    if (typed?.toARGB32() != widget.colour.toARGB32()) _text.text = now;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text('Or a colour code', style: Type.bodySmall),
      const SizedBox(width: Space.m),
      Expanded(
        child: GlassField(
          controller: _text,
          hint: '#E50914',
          semanticLabel: 'Glow colour code',
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
            LengthLimitingTextInputFormatter(7),
          ],
        ),
      ),
    ],
  );
}

/// The lines above the dock while this app has focus: one per return to Home, the app's name when there are none.
class _LinesSection extends StatefulWidget {
  const _LinesSection({super.key, required this.e, required this.app});
  final EditorController e;
  final MiniApp app;

  @override
  State<_LinesSection> createState() => _LinesSectionState();
}

class _LinesSectionState extends State<_LinesSection> {
  final _fields = <TextEditingController>[];
  int? _focusNew;

  @override
  void initState() {
    super.initState();
    _sync();
    widget.e.addListener(_changed);
  }

  @override
  void didUpdateWidget(_LinesSection old) {
    super.didUpdateWidget(old);
    if (old.e != widget.e) {
      old.e.removeListener(_changed);
      widget.e.addListener(_changed);
    }
    _sync();
  }

  /// The page keeps this section as it is while typing; a change to the lines made any other way rebuilds it.
  void _changed() {
    final lines = widget.e.linesOf(widget.app.package);
    if (lines.length != _fields.length || [for (final (i, f) in _fields.indexed) f.text != lines[i]].any((x) => x)) {
      setState(_sync);
    }
  }

  /// The fields follow the controller's lines (Reset, or a theme switch and back), and keep what's being typed.
  void _sync() {
    final lines = widget.e.linesOf(widget.app.package);
    final same =
        lines.length == _fields.length &&
        [for (var i = 0; i < lines.length; i++) lines[i] == _fields[i].text].every((x) => x);
    if (same) return;
    // The old fields are still attached until this build lands: let them go after it.
    final old = [..._fields];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final f in old) {
        f.dispose();
      }
    });
    _fields
      ..clear()
      ..addAll([for (final l in lines) TextEditingController(text: l)..addListener(_typed)]);
  }

  void _typed() {
    final lines = [for (final f in _fields) f.text];
    if (lines.join('\n') != widget.e.linesOf(widget.app.package).join('\n')) {
      widget.e.setLines(widget.app.package, lines);
    }
  }

  void _add() {
    _focusNew = _fields.length;
    widget.e.setLines(widget.app.package, [for (final f in _fields) f.text, '']);
  }

  void _remove(int i) {
    widget.e.setLines(widget.app.package, [
      for (final (j, f) in _fields.indexed)
        if (j != i) f.text,
    ]);
  }

  @override
  void dispose() {
    widget.e.removeListener(_changed);
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = _fields.length;
    final focus = _focusNew;
    _focusNew = null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Line above the dock', style: Type.label),
        const SizedBox(height: 2),
        Text(
          n == 0
              ? 'Without one, its name shows there.'
              : n == 1
              ? 'Shows while ${widget.app.name} has focus.'
              : 'Each return to Home shows the next line.',
          style: Type.bodySmall,
        ),
        const SizedBox(height: Space.s),
        for (final (i, f) in _fields.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: Row(
              children: [
                Expanded(
                  child: GlassField(
                    controller: f,
                    hint: 'A short line',
                    autofocus: i == focus,
                    semanticLabel: 'Line ${i + 1} above the dock',
                    inputFormatters: [LengthLimitingTextInputFormatter(80)],
                  ),
                ),
                const SizedBox(width: Space.s),
                AppButton.secondary(
                  label: 'Remove line ${i + 1}',
                  icon: AppIcons.minus,
                  iconOnly: true,
                  onPressed: () => _remove(i),
                ),
              ],
            ),
          ),
        AppButton.secondary(
          label: n == 0 ? 'Add a line' : 'Add another line',
          icon: AppIcons.plus,
          expand: true,
          onPressed: _add,
        ),
      ],
    );
  }
}
