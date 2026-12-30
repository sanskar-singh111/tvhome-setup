// The editor: a glass sidebar (210 px) on the left, the centre with theme picks and the mini TV, and the glass Adjust
// panel (300 px) on the right, all over the theme's wallpaper. The centre has no glass of its own, so the picture
// stays the star; its cards are the darker kind that never stacks glass on glass.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/theme_pack.dart';
import '../setup/setup_controller.dart';
import '../setup/step_card.dart';
import '../platform/reveal.dart';
import '../setup/theme_picks.dart';
import '../setup/undo_dialog.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/form_factor.dart';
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
import 'editor_phone.dart';
import 'mini_tv.dart';
import 'mini_tv_shelf.dart';
import 'monitor_page.dart';
import 'moods_page.dart';
import 'night_page.dart';
import 'screensaver_page.dart';
import 'wallpaper_page.dart';
import 'saved_tv_ui.dart';
import 'tv_theme_ui.dart';
import 'watchlist_page.dart';
import 'weather_page.dart';
import '../ui/profile_knobs.dart';

class EditorScreen extends StatelessWidget {
  const EditorScreen({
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

  /// Each theme's wallpaper as edited: its photo once the TV's picture is made, else its own.
  ImageProvider _shown(ThemePack t) => e.photoImageOf(t) ?? wallpaperOf(t);

  @override
  Widget build(BuildContext context) => SavedTvWatcher(
    e: e,
    child: ValueListenableBuilder(
      valueListenable: e.loadState,
      builder: (context, load, _) => switch (load) {
        TvLoad.opening || TvLoad.reading || TvLoad.failed => EditorBack(
          e: e,
          child: TvThemeLoading(e: e),
        ),
        _ => _editor(context),
      },
    ),
  );

  Widget _editor(BuildContext context) {
    if (FormFactor.of(context).isPhone) {
      return EditorPhone(e: e, wallpaperOf: _shown, onExportLog: onExportLog, onSetUpAnother: onSetUpAnother);
    }
    return EditorBack(
      e: e,
      child: ListenableBuilder(
        listenable: Listenable.merge([e, e.setup, e.art]),
        builder: (context, _) => Padding(
          padding: const EdgeInsets.all(Space.l),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: Sizes.sidebar,
                child: _Sidebar(e: e, onExportLog: onExportLog, onSetUpAnother: onSetUpAnother),
              ),
              const SizedBox(width: Space.xl),
              if (e.monitorOpen)
                Expanded(child: MonitorView(e: e))
              else ...[
                Expanded(
                  child: _Centre(e: e, wallpaperOf: _shown),
                ),
                const SizedBox(width: Space.xl),
                SizedBox(
                  width: Sizes.adjustPanel,
                  child: switch (e.page) {
                    EditorPage.dock => _DockPanel(e: e),
                    EditorPage.wallpaper => _PagePanel(e: e, title: 'Wallpaper', page: WallpaperPage.new),
                    EditorPage.clock => _PagePanel(e: e, title: 'Clock', page: ClockPage.new),
                    EditorPage.fonts => _PagePanel(e: e, title: 'Fonts', page: FontsPage.new),
                    EditorPage.screensaver => _PagePanel(e: e, title: 'Screensaver', page: ScreensaverPage.new),
                    EditorPage.weather => _PagePanel(e: e, title: 'Weather', page: WeatherPage.new),
                    EditorPage.night => _PagePanel(
                      e: e,
                      title: 'Night light',
                      page: NightLightPage.new,
                      everyTheme: true,
                    ),
                    EditorPage.watchlist => _PagePanel(
                      e: e,
                      title: 'Watchlist',
                      page: WatchlistPage.new,
                      everyTheme: true,
                    ),
                    EditorPage.moods => _PagePanel(e: e, title: 'Moods', page: MoodsPage.new, everyTheme: true),
                    EditorPage.theme => _AdjustPanel(e: e),
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.e, required this.onExportLog, required this.onSetUpAnother});
  final EditorController e;
  final VoidCallback onExportLog, onSetUpAnother;

  @override
  Widget build(BuildContext context) {
    final c = e.setup, status = tvStatus(c);
    return Glass(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xl, Space.l, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (c.demo) Text('Looking around', style: Type.heading),
                TvStatusBadge(e: e, lines: 2),
                if (status.act case final act?) TextLink(label: act, onPressed: () => showSavedTvDialog(context, e)),
                // What the TV is doing now: a page of its own, so it sits with the TV's name, not among the theme's pages.
                if (!c.demo) ...[
                  const SizedBox(height: Space.xs),
                  TextLink(
                    label: e.monitorOpen ? 'Close TV Monitor' : 'TV Monitor',
                    onPressed: e.monitorOpen ? e.closeMonitor : e.openMonitor,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Space.m),
          // The pages; on a short window they scroll, so the buttons below always have their room.
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _NavItem(
                    icon: AppIcons.palette,
                    label: 'Theme',
                    selected: !e.monitorOpen && e.page == EditorPage.theme,
                    onTap: () => e.showPage(EditorPage.theme),
                  ),
                  _NavItem(
                    icon: AppIcons.apps,
                    label: 'Dock',
                    selected: !e.monitorOpen && e.page == EditorPage.dock,
                    onTap: () => e.showPage(EditorPage.dock),
                  ),
                  _NavItem(
                    icon: AppIcons.image,
                    label: 'Wallpaper',
                    selected: !e.monitorOpen && e.page == EditorPage.wallpaper,
                    onTap: () => e.showPage(EditorPage.wallpaper),
                  ),
                  _NavItem(
                    icon: AppIcons.clock,
                    label: 'Clock',
                    selected: !e.monitorOpen && e.page == EditorPage.clock,
                    onTap: () => e.showPage(EditorPage.clock),
                  ),
                  _NavItem(
                    icon: AppIcons.font,
                    label: 'Fonts',
                    selected: !e.monitorOpen && e.page == EditorPage.fonts,
                    onTap: () => e.showPage(EditorPage.fonts),
                  ),
                  _NavItem(
                    icon: AppIcons.screensaver,
                    label: 'Screensaver',
                    selected: !e.monitorOpen && e.page == EditorPage.screensaver,
                    onTap: () => e.showPage(EditorPage.screensaver),
                  ),
                  _NavItem(
                    icon: AppIcons.weather,
                    label: 'Weather',
                    selected: !e.monitorOpen && e.page == EditorPage.weather,
                    onTap: () => e.showPage(EditorPage.weather),
                  ),
                  _NavItem(
                    icon: AppIcons.nightLight,
                    label: 'Night light',
                    selected: !e.monitorOpen && e.page == EditorPage.night,
                    onTap: () => e.showPage(EditorPage.night),
                  ),
                  _NavItem(
                    icon: AppIcons.watchlist,
                    label: 'Watchlist',
                    selected: !e.monitorOpen && e.page == EditorPage.watchlist,
                    onTap: () => e.showPage(EditorPage.watchlist),
                  ),
                  _NavItem(
                    icon: AppIcons.moods,
                    label: 'Moods',
                    selected: !e.monitorOpen && e.page == EditorPage.moods,
                    onTap: () => e.showPage(EditorPage.moods),
                  ),
                ],
              ),
            ),
          ),
          if (c.canUpdateLauncher || c.updatingLauncher) ...[
            AppButton.secondary(
              label: 'Update launcher',
              icon: AppIcons.download,
              onPressed: () => showLauncherUpdate(context, c),
              expand: true,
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
          AppButton.secondary(label: 'Export log', icon: AppIcons.download, onPressed: onExportLog, expand: true),
          const SizedBox(height: Space.s),
          AppButton.secondary(
            label: 'Undo everything',
            onPressed: c.canUndo ? () => showUndoDialog(context, c) : null,
            expand: true,
          ),
          const SizedBox(height: Space.s),
          // Your TVs has Set up another TV too, so the two share one place and the pages above keep their room.
          if (!c.demo && !c.saved.isEmpty)
            AppButton.secondary(label: 'Your TVs', onPressed: () => goToYourTvs(context, e), expand: true)
          else
            AppButton.secondary(
              label: c.demo ? 'Find a TV' : 'Set up another TV',
              onPressed: onSetUpAnother,
              expand: true,
            ),
          const SizedBox(height: Space.s),
          Center(
            child: TextLink(label: 'Credits and privacy', onPressed: () => showCredits(context, c.env)),
          ),
        ],
      ),
    );
  }
}

/// A section in the sidebar. One without [onTap] shows at the disabled opacity.
class _NavItem extends StatefulWidget {
  const _NavItem({required this.icon, required this.label, this.selected = false, this.onTap});
  final IconData icon;
  final String label;
  final bool selected;

  /// Null for a section that's still to come.
  final VoidCallback? onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _hover = false, _focused = false;

  @override
  Widget build(BuildContext context) {
    final w = widget, enabled = w.onTap != null;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Sizes.minTap),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 10),
        child: Row(
          children: [
            Icon(w.icon, color: Palette.white, size: 20),
            const SizedBox(width: Space.m),
            Text(w.label, style: w.selected ? Type.label : Type.body),
          ],
        ),
      ),
    );
    final Widget shown;
    if (w.selected) {
      shown = GlassCard(padding: EdgeInsets.zero, radius: Radii.button, selected: true, child: row);
    } else if (!enabled) {
      shown = Opacity(opacity: Palette.disabledOpacity, child: row);
    } else {
      // Hover and keyboard focus show as the card's edge fading in; nothing moves.
      shown = Stack(
        children: [
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: _hover || _focused ? 1 : 0,
              duration: Motion.fade(context, Motion.quick),
              child: GlassCard(padding: EdgeInsets.zero, radius: Radii.button, child: const SizedBox.expand()),
            ),
          ),
          row,
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        button: enabled,
        selected: w.selected,
        enabled: enabled || w.selected,
        label: enabled || w.selected ? w.label : '${w.label}, coming later',
        excludeSemantics: true,
        child: FocusableActionDetector(
          enabled: enabled && !w.selected,
          mouseCursor: enabled && !w.selected ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => w.onTap?.call())},
          child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: w.selected ? null : w.onTap, child: shown),
        ),
      ),
    );
  }
}

/// Text straight on the wallpaper gets a soft shadow, so it reads on any picture.
/// The editor's text over the wallpaper: a soft shadow on the desktop; on a phone a sharp one a pixel down, because a
/// blurred text shadow is a blur pass on every frame (measured at about 2 ms on a Mali phone).
List<Shadow> get editorTextShadow => profiling && Knobs.noShadows
    ? const []
    : Platform.isAndroid || Platform.isIOS
    ? _sharpShadow
    : _softShadow;
const _softShadow = [Shadow(color: Color(0x99000000), blurRadius: 12)];
const _sharpShadow = [Shadow(color: Color(0x99000000), offset: Offset(0, 1))];

/// Where the edited theme stands against the TV, with a spinner while it's being sent.
class SendStatus extends StatelessWidget {
  const SendStatus({super.key, required this.e});
  final EditorController e;

  /// The TV isn't read yet: what shows is from the last time.
  String _saved(SetupController c) {
    if (e.refreshFailed) return 'Your TV\'s theme couldn\'t be read just now. Put on TV reads it again first.';
    if (c.connected && c.tvChanges.isEmpty) return 'Checking what your TV shows now.';
    if (e.unsent) return 'These changes can go on the TV once it\'s connected.';
    return e.missingOwn
        ? 'What your TV showed last time. Your own photos and fonts come back once it\'s connected.'
        : 'What your TV showed last time.';
  }

  String get _text {
    final c = e.setup;
    return switch (e.send) {
      SendState.sending => 'Putting it on the TV',
      SendState.sent => e.sendMessage ?? 'On your TV now.',
      SendState.failed => e.sendMessage ?? 'It didn\'t reach the TV.',
      SendState.idle when c.demo => 'Connect a TV to apply this',
      SendState.idle when c.reconnectNeedsAllow => 'Press Allow on your TV.',
      SendState.idle when c.keepingUnread => 'Your TV keeps its own theme until you replace it.',
      SendState.idle when e.tvLoad == TvLoad.saved => _saved(c),
      SendState.idle => e.unsent ? 'These changes aren\'t on the TV yet.' : 'This is what your TV shows.',
    };
  }

  /// What comes before the words, with its gap: the spinner or the problem mark, both 22 px.
  double get _markWidth => e.send == SendState.sending || e.send == SendState.failed ? 22 + Space.m : 0;

  /// How tall it is in [width]: the phone's sheet stops under it.
  double heightIn(BuildContext context, double width) {
    final t = TextPainter(
      text: TextSpan(text: _text, style: Type.body),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(0, width - _markWidth));
    final h = t.height;
    t.dispose();
    return math.max(h, _markWidth > 0 ? 22 : 0);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (e.send == SendState.sending) ...[
          const SizedBox(width: 22, child: Center(child: Spinner())),
          const SizedBox(width: Space.m),
        ] else if (e.send == SendState.failed) ...[
          const Mark.problem(),
          const SizedBox(width: Space.m),
        ],
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(_text, style: Type.body.copyWith(shadows: editorTextShadow)),
          ),
        ),
      ],
    );
  }
}

/// Put on TV, while there is something to put there; a quiet "Up to date" when there isn't. Nothing in demo mode. While
/// the TV itself isn't read yet nothing is claimed: the button is there, disabled.
class PutOnTv extends StatelessWidget {
  const PutOnTv({super.key, required this.e, this.short = false});
  final EditorController e;

  /// In the phone's sheet header, where the long label has no room.
  final bool short;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    if (c.demo) return const SizedBox.shrink();
    final sending = e.send == SendState.sending;
    final same = !e.unsent && !c.keepingUnread && (e.tvLoad == TvLoad.ready || e.tvLoad == TvLoad.none);
    Widget quiet(Widget mark, String text) => SizedBox(
      key: ValueKey(text),
      height: Sizes.minTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          mark,
          const SizedBox(width: Space.s),
          Text(text, style: Type.bodySmall.copyWith(shadows: short ? null : editorTextShadow)),
        ],
      ),
    );
    return AnimatedSwitcher(
      duration: Motion.fade(context, Motion.quick),
      switchInCurve: Motion.curve,
      switchOutCurve: Motion.curve,
      layoutBuilder: (now, before) => Stack(alignment: Alignment.centerRight, children: [...before, ?now]),
      child: sending
          ? quiet(const Spinner(), 'Sending')
          : same
          ? quiet(const Icon(AppIcons.check, color: Palette.white, size: 18), 'Up to date')
          : AppButton(
              key: const ValueKey('put'),
              label: !c.keepingUnread
                  ? 'Put on TV'
                  : short
                  ? 'Replace theme'
                  : 'Replace my theme with this',
              icon: AppIcons.send,
              onPressed: e.unsent && c.connected && e.canPut ? () => putOnTvAsking(context, e) : null,
            ),
    );
  }
}

class _Centre extends StatelessWidget {
  const _Centre({required this.e, required this.wallpaperOf});
  final EditorController e;
  final ImageProvider Function(ThemePack) wallpaperOf;

  static List<Shadow> get _shadow => editorTextShadow;

  @override
  Widget build(BuildContext context) {
    final c = e.setup;
    return LayoutBuilder(
      builder: (context, box) {
        // The mini TV takes what's left after the title, the picks and the bar, at 16:9.
        final tvWidth = (box.maxWidth).clamp(0.0, 880.0);
        return Center(
          child: SingleChildScrollView(
            child: SizedBox(
              width: tvWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    child: Text('Home screen', style: Type.title.copyWith(shadows: _shadow)),
                  ),
                  const SizedBox(height: Space.l),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: ThemePicks(
                      themes: c.themes,
                      selected: c.selectedTheme,
                      onPick: e.chooseTheme,
                      wallpaperOf: wallpaperOf,
                    ),
                  ),
                  const SizedBox(height: Space.xl),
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
                      // The other themes, so switching to one draws it at once.
                      preload: [
                        for (final t in c.themes)
                          if (t != c.selectedTheme) (config: e.configOf(t), wallpaper: wallpaperOf(t)),
                      ],
                    ),
                  ),
                  const SizedBox(height: Space.xl),
                  Row(
                    children: [
                      Expanded(child: SendStatus(e: e)),
                      // Without a TV there is nothing to put it on: only the note shows.
                      if (!c.demo) ...[const SizedBox(width: Space.m), PutOnTv(e: e)],
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AdjustPanel extends StatelessWidget {
  const _AdjustPanel({required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    return Glass(
      padding: const EdgeInsets.fromLTRB(Space.xl, Space.xl, Space.xl, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Adjust', style: Type.heading),
          const SizedBox(height: Space.xs),
          Text(e.theme.manifest.name, style: Type.bodySmall),
          const SizedBox(height: Space.l),
          Expanded(
            // When the list is longer than the panel, it fades out at the bottom instead of being cut.
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [0, 0.9, 1],
              ).createShader(r),
              child: SingleChildScrollView(
                child: AdjustList(e: e, width: Sizes.adjustPanel - 2 * Space.xl),
              ),
            ),
          ),
          const SizedBox(height: Space.m),
          AppButton.secondary(label: 'Reset to the theme', onPressed: e.hasOverrides ? e.reset : null, expand: true),
        ],
      ),
    );
  }
}

/// The Dock page in the right-hand panel: the same list, colour and lines as the phone's sheet.
class _DockPanel extends StatelessWidget {
  const _DockPanel({required this.e});
  final EditorController e;

  @override
  Widget build(BuildContext context) {
    const inner = Sizes.adjustPanel - 2 * Space.xl;
    return Glass(
      padding: const EdgeInsets.fromLTRB(Space.xl, Space.xl, Space.xl, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(header: true, child: Text('Dock', style: Type.heading)),
          const SizedBox(height: Space.xs),
          Text(e.theme.manifest.name, style: Type.bodySmall),
          const SizedBox(height: Space.l),
          Expanded(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [0, 0.94, 1],
              ).createShader(r),
              child: DockPage(e: e, width: inner, bottom: Space.xl),
            ),
          ),
          const SizedBox(height: Space.m),
          AppButton.secondary(label: 'Reset to the theme', onPressed: e.hasOverrides ? e.reset : null, expand: true),
        ],
      ),
    );
  }
}

/// The Wallpaper page in the right-hand panel: the same page as the phone's sheet.
/// The pages that take [EditorController], a width and some room at the bottom: Wallpaper, Clock and Screensaver.
typedef _Page = Widget Function({
  Key? key,
  required EditorController e,
  required double width,
  EdgeInsets padding,
  List<Widget> trailing,
  double bottom,
});

/// A page in the right-hand panel, under its [title] and the theme's name, with Reset to the theme at the bottom.
class _PagePanel extends StatelessWidget {
  const _PagePanel({required this.e, required this.title, required this.page, this.everyTheme = false});
  final EditorController e;
  final String title;
  final _Page page;

  /// The page is the same on every theme (Night light, the watchlist and moods): no theme to reset to.
  final bool everyTheme;

  @override
  Widget build(BuildContext context) {
    const inner = Sizes.adjustPanel - 2 * Space.xl;
    return Glass(
      padding: const EdgeInsets.fromLTRB(Space.xl, Space.xl, Space.xl, Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(header: true, child: Text(title, style: Type.heading)),
          const SizedBox(height: Space.xs),
          Text(everyTheme ? 'The same on every theme' : e.theme.manifest.name, style: Type.bodySmall),
          const SizedBox(height: Space.l),
          Expanded(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [0, 0.94, 1],
              ).createShader(r),
              child: page(e: e, width: inner, bottom: Space.xl),
            ),
          ),
          if (!everyTheme) ...[
            const SizedBox(height: Space.m),
            AppButton.secondary(label: 'Reset to the theme', onPressed: e.hasOverrides ? e.reset : null, expand: true),
          ],
        ],
      ),
    );
  }
}

/// Every Adjust control for the edited theme, for a column [width] wide.
class AdjustList extends StatelessWidget {
  const AdjustList({super.key, required this.e, required this.width});
  final EditorController e;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final a in adjustments)
          ControlRow(
            label: a.label,
            detail: a.detail,
            stacked: a.kind == AdjustKind.slider,
            control: switch (a.kind) {
              AdjustKind.toggle => GlassSwitch(
                value: e.valueOf(a) as bool,
                label: a.label,
                onChanged: e.canSet(a) ? (v) => e.set(a, v) : null,
              ),
              AdjustKind.slider => GlassSlider(
                value: e.valueOf(a) as int,
                min: a.min,
                max: a.max,
                step: a.step,
                label: a.label,
                format: (v) => '$v${a.unit}',
                // The column's width, less the value beside the track.
                width: width - 44 - Space.m,
                onChanged: (v) => e.set(a, v),
              ),
              AdjustKind.stepper => GlassStepper(
                value: e.valueOf(a) as int,
                min: a.min,
                max: a.max,
                label: a.label,
                onChanged: (v) => e.set(a, v),
              ),
            },
          ),
      ],
    );
  }
}
