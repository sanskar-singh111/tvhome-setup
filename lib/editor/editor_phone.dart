// The editor on a phone: the TV's status badge and the three-dots button along the top, the mini TV under the title with
// what's on the TV said right under it, then the theme picks, and a glass sheet along the bottom with the editor's nine
// pages. The sheet's header has the theme's name, Put on TV (so it's in reach whether the sheet is open or not) and the
// pages, all named in two rows (no sideways scrolling). Drag the sheet's top (or
// tap a page's name) to open it: it rises to just under the mini TV and its line, so each change shows on the mini TV while the
// controls are in reach. While the keyboard is up (a line above the dock), the sheet ends above it. It moves by
// translation only, settles with the one curve, and a release after a fling may overshoot a touch (the drag-release
// curve). The sheet's glass paints the wallpaper's pre-blurred copy when one is provided (Android), so moving it never
// blurs live.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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
import 'monitor_page.dart';
import 'privacy.dart';
import 'moods_page.dart';
import 'night_page.dart';
import 'saved_tv_ui.dart';
import 'update_ui.dart';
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

  /// The sheet's header: the handle, the theme's name (and whether it's changed) with Put on TV, then the pages' names
  /// in two rows.
  static const _peek = 8 + 3 + 4 + Sizes.minTap + 2 + 2 * Sizes.minTap;

  /// The least room the open sheet gives a page's controls.
  static const _leastControls = 179.0;

  /// Whether the line under the mini TV has its room above the open sheet. On a small phone it hasn't: it fades out as
  /// the sheet comes up rather than sitting half under it.
  bool _lineFits = true;
  SendState _sent = SendState.idle;

  late final Animation<double> _line = ReverseAnimation(_sheet);

  /// The sheet reaches this far below the screen, so its rounded bottom corners never show.
  static const _tail = 40.0;

  EditorController get e => widget.e;

  /// The page above the sheet (mini TV, theme picks, Put on TV), kept while only the page changes: a page switch
  /// then builds the sheet alone, never the mini TV. [_contentRev] counts every other change.
  Widget? _content;
  Object? _contentFor;
  int _contentRev = 0;
  void _bump() => _contentRev++;
  void _editorChanged() {
    if (!e.pageChangeOnly) _contentRev++;
    if (e.send == _sent) return;
    _sent = e.send;
    // Why it didn't reach the TV must be seen.
    if (_sent == SendState.failed && !_lineFits && _sheet.value > 0) _settle(open: false);
  }

  /// The editor asks for 60 Hz at rest and for 120 Hz (the nearest the screen has) while a finger is down and for a
  /// moment after, so scrolling and dragging follow the finger at the screen's full rate. Asking for no rate at all
  /// isn't enough: left to itself, an iQOO Neo 7 keeps an app at 60 Hz.
  ///
  /// While [_moving], the mini TV is also drawn from a still picture of itself when nothing on it changes: drawing it
  /// live is most of what a frame costs here (still_picture.dart).
  int _pointers = 0;
  final _moving = ValueNotifier(false);
  Timer? _calm;

  void _touching() {
    _calm?.cancel();
    if (_moving.value) return;
    _moving.value = true;
    if (Platform.isAndroid) androidPreferRefreshRate(120);
  }

  /// Back to 60 Hz, and the live mini TV, once nothing has moved for a second.
  void _settling() {
    _calm?.cancel();
    if (!_moving.value || _pointers > 0) return;
    _calm = Timer(const Duration(seconds: 1), () {
      if (!mounted || _pointers > 0 || _sheet.isAnimating) return;
      _moving.value = false;
      if (Platform.isAndroid) androidPreferRefreshRate(60);
    });
  }

  @override
  void initState() {
    super.initState();
    e.addListener(_editorChanged);
    e.setup.addListener(_bump);
    e.art.addListener(_bump);
    _sheet.addStatusListener((s) {
      if (s == AnimationStatus.completed || s == AnimationStatus.dismissed) _settling();
    });
    // The editor at 60 Hz on a phone: half the frames of a 120 Hz screen while it moves. Back to the default on leaving.
    if (Platform.isAndroid) androidPreferRefreshRate(60);
    if (touchProfiling) {
      TouchProfile.start();
      _sheet.addListener(() => TouchProfile.mark('sheet', const Duration(milliseconds: 50)));
    } else if (profiling) {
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
    _calm?.cancel();
    e.removeListener(_editorChanged);
    e.setup.removeListener(_bump);
    e.art.removeListener(_bump);
    if (Platform.isAndroid) androidPreferRefreshRate(0);
    _sheet.dispose();
    _moving.dispose();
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
    if (p != e.page) TouchProfile.mark('switch');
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
          title: c.demo ? 'Looking around' : c.tvName,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (c.canUpdateLauncher || c.updatingLauncher) ...[
                AppButton.secondary(
                  label: 'Update the TV\'s launcher',
                  icon: AppIcons.download,
                  expand: true,
                  onPressed: () {
                    close();
                    showLauncherUpdate(this.context, c);
                  },
                ),
                const SizedBox(height: Space.s),
              ],
              if (!c.saved.isEmpty) ...[
                AppButton.secondary(
                  label: 'Your TVs',
                  icon: AppIcons.tv,
                  expand: true,
                  onPressed: () {
                    close();
                    goToYourTvs(this.context, e);
                  },
                ),
                const SizedBox(height: Space.s),
              ],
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
                label: 'TV Monitor',
                icon: AppIcons.monitor,
                expand: true,
                onPressed: () {
                  close();
                  e.openMonitor();
                },
              ),
              const SizedBox(height: Space.s),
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
                onPressed: !c.canUndo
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
                label: 'Check for updates',
                icon: AppIcons.refresh,
                expand: true,
                onPressed: () {
                  close();
                  showUpdateCheck(this.context, c.env);
                },
              ),
              const SizedBox(height: Space.s),
              AppButton.secondary(
                label: 'Credits',
                icon: AppIcons.info,
                expand: true,
                onPressed: () {
                  close();
                  showCredits(this.context, c.env);
                },
              ),
              const SizedBox(height: Space.s),
              AppButton.secondary(
                label: 'Privacy',
                icon: AppIcons.shield,
                expand: true,
                onPressed: () {
                  close();
                  showPrivacy(this.context);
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
    void up() {
      _pointers = math.max(0, _pointers - 1);
      TouchProfile.set('touch', _pointers > 0);
      _settling();
    }

    return Listener(
      onPointerDown: (_) {
        _pointers++;
        TouchProfile.set('touch', true);
        _touching();
      },
      onPointerUp: (_) => up(),
      onPointerCancel: (_) => up(),
      // A list still gliding after the finger left keeps the full rate until it stops.
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n is ScrollUpdateNotification && _moving.value) _calm?.cancel();
          if (n is ScrollEndNotification) _settling();
          return false;
        },
        child: EditorBack(e: e, closeSheet: _closeSheet, child: _build(context)),
      ),
    );
  }

  /// Back closes the sheet first when it's open (or opening).
  bool _closeSheet() {
    final closing = _sheet.isAnimating && _sheet.velocity < 0;
    if (_sheet.value == 0 || closing) return false;
    _settle(open: false);
    return true;
  }

  Widget _contentNow() {
    // What the content shows of the page: the watchlist or the deck on the mini TV, the screensaver, the clock's
    // room, the dock's focus. A page switch that changes none of it keeps the content as it is.
    final shows = (
      _contentRev,
      e.page == EditorPage.watchlist,
      e.page == EditorPage.moods,
      e.miniTvIdle,
      e.miniTvClockLimit,
      e.tvFocus,
      _lineFits,
    );
    if (_content == null || shows != _contentFor) {
      _contentFor = shows;
      _content = RepaintBoundary(
        child: _Content(
          e: e,
          wallpaperOf: widget.wallpaperOf,
          onMore: _more,
          still: _moving,
          line: _lineFits ? null : _line,
        ),
      );
    }
    return _content!;
  }

  Widget _build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([e, e.setup, e.art]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          if (e.monitorOpen) return MonitorView(e: e, phone: true);
          final w = box.maxWidth, h = box.maxHeight;
          const side = Space.l;
          // Android's navigation bar (three buttons, or the gesture handle) sits over the bottom of the screen: the
          // closed sheet shows its header above it, and its glass runs on underneath.
          final inset = MediaQuery.paddingOf(context).bottom;
          final peek = _peek + inset;
          final tvW = w - 2 * side;
          // The open sheet stops under the mini TV and the line under it: the top bar, the title, the TV itself and
          // what's on it stay in view.
          final tvBottom = Space.s + Sizes.minTap + Space.l + 34 + Space.m + miniTvHeight(tvW);
          final lineBottom = tvBottom + Space.m + SendStatus(e: e).heightIn(context, tvW);
          _lineFits = h - lineBottom - Space.l >= peek + _leastControls;
          // With the keyboard up the sheet ends above it (its tail goes under the keyboard), and rises over the mini TV
          // to just under the top row: under the TV only a line or two would be left, and what is typed (a place, a
          // title) brings up results under the field that must be seen above the keyboard.
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          final open = keyboard > 0
              ? math.max(peek + 200, h - (Space.s + Sizes.minTap + Space.s)) - keyboard
              : math.max(peek + _leastControls, h - (_lineFits ? lineBottom : tvBottom) - Space.l);
          return Stack(
            children: [
              Positioned.fill(
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(side, Space.s, side, peek + Space.l),
                  child: _contentNow(),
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
  const _Content({required this.e, required this.wallpaperOf, required this.onMore, required this.still, this.line});
  final EditorController e;
  final ImageProvider Function(ThemePack) wallpaperOf;
  final VoidCallback onMore;
  final ValueListenable<bool> still;

  /// The line under the mini TV's opacity, when the open sheet has no room for it.
  final Animation<double>? line;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: Sizes.minTap,
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TvStatusBadge(e: e),
                ),
              ),
              const SizedBox(width: Space.m),
              AppButton.dots(label: 'More', onPressed: onMore),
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
              icons: e.dockIcons,
              focus: e.tvFocus,
              now: c.env.fixedTime,
              photo: e.miniTvPhoto,
              idle: e.miniTvIdle,
              night: e.miniTvNight,
              saverPhoto: e.miniTvSaverPhoto,
              wakeShown: e.wakeShown,
              use24h: e.use24h,
              clockLimit: e.miniTvClockLimit,
              glass: e.glassPictures,
              clockGlass: e.clockGlassPicture,
              docked: e.dockedCount,
              inputs: e.tvHasInputs,
              still: still,
              preload: [
                for (final t in c.themes)
                  if (t != c.selectedTheme) (config: e.configOf(t), wallpaper: wallpaperOf(t)),
              ],
            ),
          ),
        const SizedBox(height: Space.m),
        if (line case final line?)
          FadeTransition(
            opacity: line,
            child: SendStatus(e: e),
          )
        else
          SendStatus(e: e),
        const SizedBox(height: Space.xl),
        if (profiling && Knobs.noPicks)
          const SizedBox(height: 120)
        else
          ThemePicks(themes: c.themes, selected: c.selectedTheme, onPick: e.chooseTheme, wallpaperOf: wallpaperOf),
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
                    // The theme's name, and Put on TV where the thumb is, above the pages' names.
                    SizedBox(
                      height: Sizes.minTap,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.page == EditorPage.watchlist || e.page == EditorPage.moods
                                  ? 'The same on every theme'
                                  : e.hasOverrides
                                  ? '${e.theme.manifest.name}, changed'
                                  : e.theme.manifest.name,
                              style: Type.bodySmall,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: Space.m),
                          PutOnTv(e: e, short: true),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    // All nine pages in two rows: one tap to any of them. Its own layer, so choosing a page repaints the
                    // names alone, not the page under them.
                    RepaintBoundary(
                      child: _PagePicker(page: e.page, onTap: onTab),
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
                  EditorPage.night => NightLightPage(
                    e: e,
                    width: width - 2 * Space.xl,
                    padding: pad,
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

/// The pages' names, in two rows across the sheet's header: what changes the theme's own look first, then what is the
/// same on every theme or comes and goes (the screensaver, the weather, Night light, the watchlist and the moods). The page showing
/// is underlined.
class _PagePicker extends StatelessWidget {
  const _PagePicker({required this.page, required this.onTap});
  final EditorPage page;
  final ValueChanged<EditorPage> onTap;

  static const rows = [
    [
      ('Adjust', EditorPage.theme),
      ('Dock', EditorPage.dock),
      ('Wallpaper', EditorPage.wallpaper),
      ('Clock', EditorPage.clock),
      ('Fonts', EditorPage.fonts),
    ],
    [
      ('Screensaver', EditorPage.screensaver),
      ('Weather', EditorPage.weather),
      ('Night light', EditorPage.night),
      ('Watchlist', EditorPage.watchlist),
      ('Moods', EditorPage.moods),
    ],
  ];

  /// The least room between two names in a row.
  static const gap = Space.l;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // One size for every name: the label size, or smaller on a narrow phone or with large text, so that the longer
      // row still fits with [gap] between its names. Shrinking each name on its own to fit an equal share left long
      // names ("Screensaver") smaller than short ones.
      final scaler = MediaQuery.textScalerOf(context);
      double width(String label) {
        final t = TextPainter(
          text: TextSpan(text: label, style: Type.label),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        final w = t.width;
        t.dispose();
        return w;
      }

      var fit = 1.0;
      for (final row in rows) {
        final text = row.fold(0.0, (w, l) => w + width(l.$1));
        final room = box.maxWidth - gap * (row.length - 1);
        if (text > room) fit = math.min(fit, room / text * 0.98);
      }
      final style = fit == 1 ? Type.label : Type.label.copyWith(fontSize: Type.label.fontSize! * fit);
      return Semantics(
        container: true,
        label: 'Pages',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rows)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final (label, p) in row)
                    _Tab(label: label, style: style, selected: page == p, onTap: () => onTap(p)),
                ],
              ),
          ],
        ),
      );
    },
  );
}

/// A page's name in the sheet's header: the page showing is underlined. Both are white; the line says which.
class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.style, required this.selected, required this.onTap});
  final String label;
  final TextStyle style;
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
      child: SizedBox(
        height: Sizes.minTap,
        child: IntrinsicWidth(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(label, style: style, maxLines: 1, softWrap: false),
              const SizedBox(height: 5),
              SizedBox(height: 2, child: ColoredBox(color: selected ? Palette.white : const Color(0x00FFFFFF))),
              const SizedBox(height: 7),
            ],
          ),
        ),
      ),
    ),
  );
}
