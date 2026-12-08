// The editor on a phone: the TV's name and a More button along the top, the mini TV under the title, the theme picks
// and Put on TV under it, and a glass sheet along the bottom with two pages, Adjust and Dock. Drag the sheet's top (or
// tap a page's name) to open it: it rises to just under the mini TV, so each change shows on the mini TV while the
// controls are in reach. While the keyboard is up (a line above the dock), the sheet ends above it. It moves by
// translation only, settles with the one curve, and a release after a fling may overshoot a touch (the drag-release
// curve). The sheet's glass paints the wallpaper's pre-blurred copy when one is provided (Android), so moving it never
// blurs live.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/theme_pack.dart';
import '../platform/reveal.dart';
import '../setup/theme_picks.dart';
import '../setup/undo_dialog.dart';
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/motion.dart';
import '../ui/tokens.dart';
import 'clock_page.dart';
import 'credits.dart';
import 'dock_page.dart';
import 'fonts_page.dart';
import 'editor_back.dart';
import 'editor_controller.dart';
import 'editor_screen.dart';
import 'mini_tv.dart';
import 'mini_tv_shelf.dart';
import 'moods_page.dart';
import 'screensaver_page.dart';
import 'wallpaper_page.dart';
import 'watchlist_page.dart';
import 'weather_page.dart';
import '../platform/android.dart';
import '../ui/profile_knobs.dart';

class EditorPhone extends StatefulWidget {
  const EditorPhone({
    super.key,
    required this.e,
    required this.wallpaperOf,
    required this.onExportLog,
    required this.onSetUpAnother,
  });

  final EditorController e;
  final ImageProvider Function(ThemePack) wallpaperOf;
  final VoidCallback onExportLog;
  final VoidCallback onSetUpAnother;

  @override
  State<EditorPhone> createState() => _EditorPhoneState();
}

class _EditorPhoneState extends State<EditorPhone> with SingleTickerProviderStateMixin {
  /// 0 is the sheet down (its header showing), 1 is open.
  late final AnimationController _sheet = AnimationController(vsync: this, duration: Motion.enter);
  final _scroll = ScrollController();

  /// Closed, only the header shows: the controls aren't painted, so nothing of the first row peeks out under Android's
  /// navigation bar. They appear as soon as the sheet moves (no fade: a fading group of controls would be an extra
  /// offscreen pass on every frame of the drag).
  late final Animation<double> _controls = _sheet.drive(CurveTween(curve: const Threshold(0.001)));

  /// The sheet's header: the handle, the theme's name (and whether it's changed), then the pages' names.
  static const _peek = 92.0;

  /// The sheet reaches this far below the screen, so its rounded bottom corners never show.
  static const _tail = 40.0;

  EditorController get e => widget.e;

  @override
  void initState() {
    super.initState();
    // The editor at 60 Hz on a phone: half the frames of a 120 Hz screen while it moves. Back to the default on leaving.
    if (Platform.isAndroid) androidPreferRefreshRate(60);
    if (profiling) {
      Future<void>.delayed(const Duration(seconds: 4), () {
        void every(Duration d, void Function(int) f) {
          var i = 0;
          final t = Timer.periodic(d, (_) => f(i++));
          Knobs.cleanups.add(t.cancel);
        }

        ProfileRun.start('editor', [
          ('full', () {}),
          ('sheet moving', () => every(const Duration(milliseconds: 700), (i) => _settle(open: i.isEven))),
          (
            'switching themes',
            () {
              _settle(open: false);
              every(const Duration(milliseconds: 700), (i) => e.chooseTheme(e.setup.env.themes[i % 2]));
            },
          ),
          ('no mini TV', () => Knobs.noMiniTv = true),
          ('mini TV: no dock', () => Knobs.miniNoDock = true),
          ('mini TV: no glow', () => Knobs.miniNoGlow = true),
          ('mini TV: no focus slab', () => Knobs.miniNoSlab = true),
          ('mini TV: no clock or name', () => Knobs.miniNoText = true),
          ('mini TV: no frame shadow or clip', () => Knobs.miniNoFrame = true),
          ('no theme picks', () => Knobs.noPicks = true),
          ('no Adjust sheet', () => Knobs.noSheet = true),
          ('wallpaper only', () => Knobs.hideUi = true),
          (
            'empty',
            () {
              Knobs.hideUi = true;
              Knobs.noWallpaper = true;
            },
          ),
          ('full again', () {}),
        ]);
      });
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) androidPreferRefreshRate(0);
    _sheet.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _settle({required bool open, double velocity = 0}) {
    // The mini TV must be in view above the open sheet.
    if (open && _scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: Motion.of(context, Motion.enter), curve: Motion.curve);
    }
    final fling = velocity.abs() > 700;
    _sheet.animateTo(
      open ? 1 : 0,
      duration: Motion.of(context, fling ? Motion.enter : Motion.quick),
      curve: fling && Motion.moves(context) ? Motion.dragRelease : Motion.curve,
    );
  }

  /// A page's name in the sheet's header: opens the sheet on that page, or closes it when it's already showing.
  void _tab(EditorPage p) {
    final open = _sheet.value > 0.5;
    if (e.page == p) {
      _settle(open: !open);
      return;
    }
    e.showPage(p);
    if (!open) _settle(open: true);
  }

  void _more() {
    final c = e.setup;
    showGlassDialog<void>(
      context,
      builder: (context) {
        void close() => Navigator.of(context).pop();
        return GlassDialog(
          title: c.demo ? 'Looking around' : c.profile?.info.displayName ?? 'Your TV',
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canRevealFolders) ...[
                AppButton.secondary(
                  label: 'Backup folder',
                  icon: AppIcons.folder,
                  onPressed: c.demo ? null : () => revealFolder(c.backupFolder),
                  expand: true,
                ),
                const SizedBox(height: Space.s),
              ],
              AppButton.secondary(
                label: 'Export log',
                icon: AppIcons.download,
                expand: true,
                onPressed: () {
                  close();
                  widget.onExportLog();
                },
              ),
              const SizedBox(height: Space.s),
              AppButton.secondary(
                label: 'Undo everything',
                icon: AppIcons.undo,
                expand: true,
                onPressed: c.demo
                    ? null
                    : () {
                        close();
                        showUndoDialog(this.context, c);
                      },
              ),
              const SizedBox(height: Space.s),
              AppButton.secondary(
                label: c.demo ? 'Find a TV' : 'Set up another TV',
                expand: true,
                onPressed: () {
                  close();
                  widget.onSetUpAnother();
                },
              ),
              const SizedBox(height: Space.s),
              AppButton.secondary(
                label: 'Credits',
                icon: AppIcons.info,
                expand: true,
                onPressed: () {
                  close();
                  showCredits(this.context);
                },
              ),
            ],
          ),
          actions: [AppButton(label: 'Close', onPressed: close)],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (profiling && Knobs.hideUi) return const SizedBox.expand();
    return EditorBack(e: e, closeSheet: _closeSheet, child: _build(context));
  }

  /// Back closes the sheet first when it's open (or opening).
  bool _closeSheet() {
    final closing = _sheet.isAnimating && _sheet.velocity < 0;
    if (_sheet.value == 0 || closing) return false;
    _settle(open: false);
    return true;
  }

  Widget _build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([e, e.setup, e.art]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth, h = box.maxHeight;
          const side = Space.l;
          // Android's navigation bar (three buttons, or the gesture handle) sits over the bottom of the screen: the
          // closed sheet shows its header above it, and its glass runs on underneath.
          final inset = MediaQuery.paddingOf(context).bottom;
          final peek = _peek + inset;
          final tvW = w - 2 * side;
          // The open sheet stops under the mini TV: the top bar, the title and the TV itself stay in view.
          final tvBottom = Space.s + Sizes.minTap + Space.l + 34 + Space.m + tvW * 9 / 16 + 2 * Space.xs;
          // With the keyboard up the sheet ends above it (its tail goes under the keyboard), so a field being typed in
          // can scroll into view.
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          final open = math.max(peek + 200, h - tvBottom - Space.m) - keyboard;
          return Stack(
            children: [
              Positioned.fill(
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(side, Space.s, side, peek + Space.l),
                  child: _Content(e: e, wallpaperOf: widget.wallpaperOf, onMore: _more),
                ),
              ),
              if (!(profiling && Knobs.noSheet))
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: -_tail + keyboard,
                  height: math.max(open, peek) + _tail,
                  child: AnimatedBuilder(
                    animation: _sheet,
                    builder: (context, child) =>
                        Transform.translate(offset: Offset(0, (1 - _sheet.value) * (open - peek)), child: child),
                    child: _Sheet(
                      e: e,
                      width: w,
                      controls: _controls,
                      peek: _peek,
                      tail: _tail,
                      onTab: _tab,
                      onDrag: (dy) => _sheet.value = (_sheet.value - dy / (open - peek)).clamp(0.0, 1.0),
                      onRelease: (v) => _settle(open: v.abs() > 700 ? v < 0 : _sheet.value > 0.5, velocity: v),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Content extends StatelessWidget {
  const _Content({required this.e, required this.wallpaperOf, required this.onMore});
  final EditorController e;
  final ImageProvider Function(ThemePack) wallpaperOf;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    final shadow = Type.bodySmall.copyWith(shadows: editorTextShadow);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: Sizes.minTap,
          child: Row(
            children: [
              Icon(
                c.demo
                    ? AppIcons.info
                    : c.connected
                    ? AppIcons.wifi
                    : AppIcons.warning,
                color: Palette.white,
                size: 18,
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: Text(
                  c.demo
                      ? 'Looking around, no TV connected'
                      : '${c.profile?.info.displayName ?? 'Your TV'}, ${c.connected ? 'connected' : 'not connected'}',
                  style: shadow,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              AppButton.secondary(label: 'More', icon: AppIcons.more, iconOnly: true, onPressed: onMore),
            ],
          ),
        ),
        const SizedBox(height: Space.l),
        Semantics(
          header: true,
          child: SizedBox(
            height: 34,
            child: Text('Home screen', style: Type.titleCompact.copyWith(shadows: editorTextShadow)),
          ),
        ),
        const SizedBox(height: Space.m),
        if (profiling && Knobs.noMiniTv)
          const AspectRatio(aspectRatio: 16 / 9)
        else
          MiniTvWithShelf(
            e: e,
            tv: MiniTv(
              config: e.config,
              wallpaper: wallpaperOf(c.selectedTheme),
              apps: e.apps,
              art: e.art.images,
              focus: e.tvFocus,
              now: c.env.fixedTime,
              photo: e.miniTvPhoto,
              idle: e.miniTvIdle,
              saverPhoto: e.miniTvSaverPhoto,
              wakeShown: e.wakeShown,
              use24h: e.use24h,
              clockLimit: e.miniTvClockLimit,
              preload: [
                for (final t in c.env.themes)
                  if (t != c.selectedTheme) (config: e.configOf(t), wallpaper: wallpaperOf(t)),
              ],
            ),
          ),
        const SizedBox(height: Space.xl),
        if (profiling && Knobs.noPicks)
          const SizedBox(height: 120)
        else
          ThemePicks(themes: c.env.themes, selected: c.selectedTheme, onPick: e.chooseTheme, wallpaperOf: wallpaperOf),
        const SizedBox(height: Space.xl),
        SendStatus(e: e),
        // Without a TV there is nothing to put it on: only the note shows.
        if (!c.demo) ...[const SizedBox(height: Space.m), PutOnTvButton(e: e, expand: true)],
      ],
    );
  }
}

class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.e,
    required this.width,
    required this.controls,
    required this.peek,
    required this.tail,
    required this.onTab,
    required this.onDrag,
    required this.onRelease,
  });
  final EditorController e;
  final double width, peek, tail;
  final Animation<double> controls;
  final ValueChanged<EditorPage> onTab;
  final ValueChanged<double> onDrag;
  final ValueChanged<double> onRelease;

  @override
  Widget build(BuildContext context) {
    final bottom = SizedBox(height: tail + MediaQuery.paddingOf(context).bottom);
    final reset = AppButton.secondary(
      label: 'Reset to the theme',
      onPressed: e.hasOverrides ? e.reset : null,
      expand: true,
    );
    const pad = EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.l);
    // Only the top corners are round; the sheet runs off the bottom of the screen.
    return Glass(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTab(e.page),
            onVerticalDragUpdate: (d) => onDrag(d.delta.dy),
            onVerticalDragEnd: (d) => onRelease(d.velocity.pixelsPerSecond.dy),
            child: SizedBox(
              height: peek,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.xl, Space.s, Space.xl, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The handle: a short straight line, square at the ends.
                    const Center(
                      child: SizedBox(width: 36, height: 3, child: ColoredBox(color: Palette.outline)),
                    ),
                    const SizedBox(height: Space.xs),
                    // The theme's name, always in view above the pages' names, which may scroll.
                    SizedBox(
                      height: 21,
                      child: Text(
                        e.page == EditorPage.watchlist || e.page == EditorPage.moods
                            ? 'The same on every theme'
                            : e.hasOverrides
                            ? '${e.theme.manifest.name}, changed'
                            : e.theme.manifest.name,
                        style: Type.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Six pages don't fit a phone's width: the row scrolls sideways, fading at the right edge while
                    // there's more.
                    ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (r) => const LinearGradient(
                        colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                        stops: [0, 0.88, 1],
                      ).createShader(r),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(right: Space.xl),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final (label, page) in const [
                              ('Adjust', EditorPage.theme),
                              ('Dock', EditorPage.dock),
                              ('Wallpaper', EditorPage.wallpaper),
                              ('Clock', EditorPage.clock),
                              ('Fonts', EditorPage.fonts),
                              ('Screensaver', EditorPage.screensaver),
                              ('Weather', EditorPage.weather),
                              ('Watchlist', EditorPage.watchlist),
                              ('Moods', EditorPage.moods),
                            ]) ...[
                              _Tab(label: label, selected: e.page == page, onTap: () => onTab(page)),
                              const SizedBox(width: Space.l),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            // Its own layer: moving the sheet only moves this, it doesn't redraw the controls.
            child: AnimatedBuilder(
              animation: controls,
              builder: (context, child) => Visibility(
                visible: controls.value > 0,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: child!,
              ),
              child: RepaintBoundary(
                child: switch (e.page) {
                  EditorPage.dock => DockPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    trailing: [
                      const SizedBox(height: Space.xl),
                      reset,
                    ],
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.wallpaper => WallpaperPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    trailing: [
                      const SizedBox(height: Space.xl),
                      reset,
                    ],
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.clock => ClockPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    trailing: [
                      const SizedBox(height: Space.xl),
                      reset,
                    ],
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.fonts => FontsPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    trailing: [
                      const SizedBox(height: Space.xl),
                      reset,
                    ],
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.screensaver => ScreensaverPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    trailing: [
                      const SizedBox(height: Space.xl),
                      reset,
                    ],
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.weather => WeatherPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    trailing: [
                      const SizedBox(height: Space.xl),
                      reset,
                    ],
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.watchlist => WatchlistPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.moods => MoodsPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
                    bottom: tail + MediaQuery.paddingOf(context).bottom,
                  ),
                  EditorPage.theme => SingleChildScrollView(
                    padding: pad,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AdjustList(e: e, width: width - 2 * Space.xl),
                        const SizedBox(height: Space.m),
                        reset,
                        bottom,
                      ],
                    ),
                  ),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A page's name in the sheet's header: the page showing is underlined. Both are white; the line says which.
class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    hint: selected ? 'Opens or closes the $label sheet' : 'Shows $label in the sheet',
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Sizes.minTap),
        child: IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: Space.xs),
              Text(label, style: Type.heading),
              const SizedBox(height: 6),
              SizedBox(height: 2, child: ColoredBox(color: selected ? Palette.white : const Color(0x00FFFFFF))),
              const SizedBox(height: Space.xs),
            ],
          ),
        ),
      ),
    ),
  );
}
