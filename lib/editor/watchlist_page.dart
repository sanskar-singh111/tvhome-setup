// The Watchlist page: Keep watching (Android TV's own row, no key needed), the person's TMDB key, and the watchlist
// itself: TMDB search, add, remove, reorder (drag with a mouse, touch and hold on a phone, or the arrow buttons), and
// each title's app and moods, and on a Mac (macOS 14 or newer) its character cut out of its pictures, to stand on the
// TV instead of its poster. Every change shows on the mini TV, which shows the watchlist's page of the launcher
// while this page is open. TMDB's notice and logo end the page (credits.dart).
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';

import '../core/cut_out.dart';
import '../core/tmdb.dart';
import '../core/watchlist.dart';
import '../core/watchlist_tv.dart';
import '../platform/cut_out.dart';
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/field.dart';
import '../ui/form_factor.dart';
import '../ui/glass.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'credits.dart';
import 'dock_page.dart' show dockDragNeedsHold;
import 'editor_controller.dart';
import 'watchlist_state.dart';

class WatchlistPage extends StatefulWidget {
  const WatchlistPage({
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
  State<WatchlistPage> createState() => _WatchlistPageState();
}

class _WatchlistPageState extends State<WatchlistPage> {
  late final _query = TextEditingController(text: widget.e.watch.query);
  final _heading = TextEditingController();

  @override
  void initState() {
    super.initState();
    _heading.text = widget.e.watch.setting<String>(WatchlistKeys.heading, '');
  }

  @override
  void dispose() {
    _query.dispose();
    _heading.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.e.watch;
    final hold = dockDragNeedsHold(context);
    final on = w.setting<bool>(WatchlistKeys.watchlist, false);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: widget.padding,
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ControlRow(
                      label: 'Keep watching',
                      detail: 'A row above the dock of what your apps list in Android TV\'s Watch Next. No key needed',
                      control: GlassSwitch(
                        value: w.setting<bool>(WatchlistKeys.keepWatching, false),
                        label: 'Keep watching',
                        onChanged: (v) => w.set(WatchlistKeys.keepWatching, v ? true : null),
                      ),
                    ),
                    const SizedBox(height: Space.xl),
                    TmdbKeySection(w: w, width: widget.width),
                    if (w.hasKey) ...[const SizedBox(height: Space.xl), TmdbImportSection(w: w)],
                    if (w.on) ...[
                      const SizedBox(height: Space.xl),
                      if (w.data.aside.isNotEmpty) ...[_Aside(w: w), const SizedBox(height: Space.xl)],
                      ControlRow(
                        label: 'Watchlist',
                        detail: 'Your titles, a screen under your apps: Down from the bottom row of apps goes to them',
                        control: GlassSwitch(
                          value: on,
                          label: 'Watchlist',
                          onChanged: (v) => w.set(WatchlistKeys.watchlist, v ? true : null),
                        ),
                      ),
                      if (on && w.titles.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text(
                            'Add a title below: the TV shows the watchlist once it has one.',
                            style: Type.bodySmall,
                          ),
                        ),
                      if (w.hasKey) ...[
                        const SizedBox(height: Space.l),
                        Semantics(header: true, child: Text('Add a title', style: Type.label)),
                        const SizedBox(height: Space.s),
                        GlassField(
                          controller: _query,
                          hint: 'A film or show, like Dune',
                          semanticLabel: 'Search TMDB for a title',
                          width: widget.width,
                          onChanged: w.search,
                          onSubmitted: (q) => w.search(q, pause: Duration.zero),
                        ),
                        if (w.searching)
                          const MarkLine(mark: Mark.waiting(), title: 'Looking it up on TMDB')
                        else if (w.searchProblem case final p?)
                          MarkLine(mark: const Mark.problem(), title: p),
                        for (final t in w.results)
                          Padding(
                            padding: const EdgeInsets.only(top: Space.s),
                            child: _Result(t: t, added: w.contains(t.key), onAdd: () => w.add(t)),
                          ),
                      ],
                      const SizedBox(height: Space.xl),
                      Semantics(header: true, child: Text('Your watchlist', style: Type.label)),
                      const SizedBox(height: Space.xs),
                      Text(
                        w.titles.isEmpty
                            ? 'Nothing yet.'
                            : '${w.titles.length} ${w.titles.length == 1 ? 'title' : 'titles'}'
                                  '${w.data.tv == null ? ', ${WatchlistKeys.perPage} to a page on the TV' : ''}. ${hold ? 'Touch and hold a title, then drag it' : 'Drag a title'} '
                                  'to move it.',
                        style: Type.bodySmall,
                      ),
                      if (w.canCutOut == false) ...[
                        const SizedBox(height: Space.xs),
                        Text('Cut-outs can be made in TV Setup on a Mac (macOS 14 or newer).', style: Type.bodySmall),
                      ],
                      const SizedBox(height: Space.s),
                    ],
                  ],
                ),
              ),
              if (w.on)
                SliverReorderableList(
                  itemCount: w.titles.length,
                  onReorderItem: w.move,
                  itemBuilder: (context, i) {
                    final t = w.titles[i];
                    return Padding(
                      key: ValueKey(t.key),
                      padding: const EdgeInsets.only(bottom: Space.xs),
                      child: _TitleRow(
                        w: w,
                        t: t,
                        index: i,
                        picked: w.picked == t.key,
                        handle: !hold,
                        onTap: () => w.pick(w.picked == t.key ? null : t.key),
                        // Only the title's own line drags it: the sliders under it drag too.
                        drag: (line) => hold
                            ? ReorderableDelayedDragStartListener(index: i, child: line)
                            : ReorderableDragStartListener(index: i, child: line),
                      ),
                    );
                  },
                ),
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (w.on) ...[
                      if (w.failed.isNotEmpty) ...[
                        const SizedBox(height: Space.s),
                        MarkLine(
                          mark: const Mark.problem(),
                          title: 'Some posters couldn\'t be fetched, so those titles aren\'t sent yet.',
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: AppButton.secondary(label: 'Try again', onPressed: w.retryPictures),
                        ),
                      ],
                      const SizedBox(height: Space.l),
                      Semantics(header: true, child: Text('Words above it', style: Type.label)),
                      const SizedBox(height: Space.s),
                      GlassField(
                        controller: _heading,
                        hint: 'None, or like My list',
                        semanticLabel: 'The small heading over the watchlist',
                        width: widget.width,
                        onChanged: (v) => w.set(WatchlistKeys.heading, v.trim()),
                      ),
                      const SizedBox(height: Space.l),
                      ControlRow(
                        label: 'Remove on the TV',
                        detail:
                            'Hold OK on a title to take it off; it comes off here the next time this app reads the TV',
                        control: GlassSwitch(
                          value: w.setting<bool>(WatchlistKeys.remove, false),
                          label: 'Remove on the TV',
                          onChanged: (v) => w.set(WatchlistKeys.remove, v ? true : null),
                        ),
                      ),
                      if (w.setting<bool>(WatchlistKeys.remove, false)) ...[
                        const SizedBox(height: Space.s),
                        ControlRow(
                          label: 'Hold for',
                          detail: '${w.setting<int>(WatchlistKeys.removeHold, 5)} seconds',
                          control: GlassStepper(
                            value: w.setting<int>(WatchlistKeys.removeHold, 5),
                            min: 1,
                            max: 30,
                            label: 'Seconds to hold OK',
                            onChanged: (v) => w.set(WatchlistKeys.removeHold, v == 5 ? null : v),
                          ),
                        ),
                      ],
                      const SizedBox(height: Space.s),
                      if (w.hasKey)
                        Text(
                          'OK on the TV opens the title\'s app at a search for it. Searching sends only what you type '
                          'to TMDB, from this device; your key never goes to the TV.',
                          style: Type.bodySmall,
                        ),
                    ],
                    const SizedBox(height: Space.xl),
                    TmdbNotice(justWatch: w.on),
                    ...widget.trailing,
                    SizedBox(height: widget.bottom),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Import my TMDB watchlist: TMDB's own sign-in in the browser, then the person's watchlist read and added to the
/// list here. Signed in, it offers Import again and Sign out of TMDB.
class TmdbImportSection extends StatefulWidget {
  const TmdbImportSection({super.key, required this.w});
  final WatchlistState w;

  @override
  State<TmdbImportSection> createState() => _TmdbImportSectionState();
}

class _TmdbImportSectionState extends State<TmdbImportSection> with WidgetsBindingObserver {
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the browser: ask TMDB at once instead of at the next check.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.w.signIn == SignIn.waiting) {
      widget.w.finishSignIn(quiet: true);
    }
  }

  Future<void> _copy() async {
    final page = widget.w.approvePage;
    if (page == null) return;
    await Clipboard.setData(ClipboardData(text: page.toString()));
    if (mounted) setState(() => _copied = true);
  }

  /// What to do when themoviedb.org is blocked on this network, for this device.
  String _blockedAdvice(BuildContext context) {
    final android = defaultTargetPlatform == TargetPlatform.android || FormFactor.of(context).isPhone;
    return android
        ? 'Switch to mobile data for a moment, or turn on Private DNS (Settings, Network, Private DNS, then '
              'dns.google or one.one.one.one), and press Open again.'
        : 'Use your phone\'s hotspot for a moment, or set this computer\'s DNS to 1.1.1.1 or 8.8.8.8, and press Open '
              'again.';
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.w;
    final problem = w.signInProblem;
    final busy = w.signIn == SignIn.starting || w.signIn == SignIn.finishing || w.importing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text('Your TMDB watchlist', style: Type.label)),
        const SizedBox(height: Space.xs),
        if (w.signIn == SignIn.loading)
          const MarkLine(mark: Mark.waiting(), title: 'Reading your TMDB sign-in')
        else if (w.signIn == SignIn.waiting || (w.signIn == SignIn.finishing && w.approvePage != null)) ...[
          const MarkLine(
            mark: Mark.waiting(),
            title: 'Approve this app on themoviedb.org',
            detail:
                'The page is open in your browser. Sign in there if TMDB asks, press Approve, then come back: '
                'this app notices on its own.',
          ),
          if (!w.siteReachable)
            MarkLine(
              mark: const Mark.problem(),
              title: 'themoviedb.org doesn\'t load on this network',
              detail: 'Some Indian ISPs, JioFiber among them, block TMDB\'s website. ${_blockedAdvice(context)}',
            )
          else
            Text(
              'If the page doesn\'t load, your network may block TMDB\'s website (some Indian ISPs, JioFiber among '
              'them, do). ${_blockedAdvice(context)}',
              style: Type.bodySmall,
            ),
          if (problem != null) MarkLine(mark: const Mark.problem(), title: problem),
          const SizedBox(height: Space.s),
          AppButton(
            label: 'I\'ve approved it',
            expand: true,
            onPressed: w.signIn == SignIn.waiting ? w.finishSignIn : null,
          ),
          const SizedBox(height: Space.s),
          Row(
            children: [
              Expanded(
                child: AppButton.secondary(label: 'Open again', expand: true, onPressed: w.openApprovePage),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: AppButton.secondary(
                  label: _copied ? 'Link copied' : 'Copy link',
                  expand: true,
                  onPressed: _copy,
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.s),
          AppButton.secondary(label: 'Cancel', expand: true, onPressed: () => w.cancelSignIn()),
        ] else if (w.signedIn) ...[
          MarkLine(
            mark: const Mark.done(),
            title: 'Signed in to TMDB',
            detail: w.userInMemoryOnly
                ? 'For this session only: this device has no secret store for it.'
                : 'Kept in ${w.secrets?.label} on this device. This app only reads your watchlist.',
          ),
          if (w.importing)
            const MarkLine(mark: Mark.waiting(), title: 'Reading your TMDB watchlist')
          else if (w.imported case final i?)
            MarkLine(mark: const Mark.info(), title: i),
          if (problem != null) MarkLine(mark: const Mark.problem(), title: problem),
          const SizedBox(height: Space.s),
          Row(
            children: [
              Expanded(
                child: AppButton(label: 'Import again', expand: true, onPressed: busy ? null : w.importFromTmdb),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: AppButton.secondary(label: 'Sign out of TMDB', expand: true, onPressed: w.signOut),
              ),
            ],
          ),
        ] else ...[
          Text(
            'Bring in the films and shows on your TMDB watchlist. You approve this app on themoviedb.org in your '
            'browser, so your password never goes through this app. Read only: nothing on TMDB changes. Titles '
            'already here keep their places; new ones go at the end.',
            style: Type.bodySmall,
          ),
          if (!w.keyCanSignIn) ...[
            const SizedBox(height: Space.s),
            Text(
              'Signing in needs your API Read Access Token (the long one under Settings, API), not the API key: use '
              'Change above to paste it.',
              style: Type.bodySmall,
            ),
          ],
          if (problem != null) MarkLine(mark: const Mark.problem(), title: problem),
          const SizedBox(height: Space.s),
          AppButton(
            label: w.signIn == SignIn.starting ? 'Asking TMDB' : 'Import my TMDB watchlist',
            expand: true,
            onPressed: busy || !w.keyCanSignIn ? null : w.importFromTmdb,
          ),
        ],
      ],
    );
  }
}

/// The key: what it is and where to get one when there is none; else masked, with Check key and Remove.
class TmdbKeySection extends StatefulWidget {
  const TmdbKeySection({super.key, required this.w, required this.width});
  final WatchlistState w;
  final double width;

  @override
  State<TmdbKeySection> createState() => _TmdbKeySectionState();
}

class _TmdbKeySectionState extends State<TmdbKeySection> {
  final _field = TextEditingController();
  String? _problem;
  bool _changing = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final problem = await widget.w.saveKey(_field.text);
    if (!mounted) return;
    setState(() {
      _problem = problem;
      if (problem == null) {
        _field.clear();
        _changing = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.w;
    if (w.keyState == KeyState.loading) return const MarkLine(mark: Mark.waiting(), title: 'Reading your TMDB key');
    final entry = !w.hasKey || _changing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text('TMDB key', style: Type.label)),
        const SizedBox(height: Space.xs),
        if (!w.hasKey) ...[
          Text(
            '${w.on ? 'Your TV\'s titles are here without a key; finding new ones needs a TMDB key.' : 'The watchlist and '
                      'the mood cards are off until you add a TMDB key.'} TMDB (The Movie Database) finds '
            'titles and their posters; a key is the free code that lets this app ask it.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.s),
          Text(
            'To get one: make a free account at themoviedb.org, then open Settings, API, and ask for a key for '
            'personal use. Copy the API key or the API Read Access Token and paste it here.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.m),
        ] else
          _SavedKey(w: w),
        if (entry) ...[
          GlassField(
            controller: _field,
            hint: 'Paste your key',
            semanticLabel: 'TMDB key',
            width: widget.width,
            obscure: true,
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: Space.s),
          if (_problem case final p?) ...[
            MarkLine(mark: const Mark.problem(), title: p),
            const SizedBox(height: Space.s),
          ],
          Row(
            children: [
              if (_changing) ...[
                Expanded(
                  child: AppButton.secondary(
                    label: 'Cancel',
                    expand: true,
                    onPressed: () => setState(() => _changing = false),
                  ),
                ),
                const SizedBox(width: Space.s),
              ],
              Expanded(
                child: AppButton(label: 'Save key', expand: true, onPressed: _save),
              ),
            ],
          ),
          const SizedBox(height: Space.xs),
          Text(
            'Kept in ${w.secrets?.label ?? 'this session only'} on this device, and sent only to TMDB.',
            style: Type.bodySmall,
          ),
        ] else ...[
          const SizedBox(height: Space.s),
          AppButton(label: 'Check key', expand: true, onPressed: w.keyState == KeyState.checking ? null : w.checkKey),
          const SizedBox(height: Space.s),
          Row(
            children: [
              Expanded(
                child: AppButton.secondary(
                  label: 'Change',
                  expand: true,
                  onPressed: () => setState(() => _changing = true),
                ),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: AppButton.secondary(label: 'Remove', expand: true, onPressed: w.removeKey),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _SavedKey extends StatelessWidget {
  const _SavedKey({required this.w});
  final WatchlistState w;

  @override
  Widget build(BuildContext context) {
    final status = switch (w.keyState) {
      KeyState.checking => const MarkLine(mark: Mark.waiting(), title: 'Asking TMDB'),
      KeyState.works => const MarkLine(mark: Mark.done(), title: 'The key works.'),
      _ when w.keyProblem != null => MarkLine(mark: const Mark.problem(), title: w.keyProblem!),
      _ => const SizedBox.shrink(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassCard(
          padding: const EdgeInsets.all(Space.m),
          child: Semantics(
            label: 'Your TMDB ${w.keyKind}, ending ${w.maskedKey!.substring(w.maskedKey!.length - 4)}',
            child: ExcludeSemantics(
              child: Row(
                children: [
                  const Icon(AppIcons.key, color: Palette.white, size: 20),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(w.maskedKey!, style: Type.label),
                        const SizedBox(height: 2),
                        Text(
                          'Your ${w.keyKind}${w.keyInMemoryOnly ? ', for this session only' : ''}',
                          style: Type.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        status,
      ],
    );
  }
}

/// Titles this device had before it took in the TV's list: add them, or let them go.
class _Aside extends StatelessWidget {
  const _Aside({required this.w});
  final WatchlistState w;

  @override
  Widget build(BuildContext context) {
    final n = w.data.aside.length;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$n ${n == 1 ? 'title' : 'titles'} from this device\'s own list', style: Type.label),
          const SizedBox(height: 2),
          Text(
            '${n == 1 ? 'It isn\'t' : 'They aren\'t'} on this TV. Added, ${n == 1 ? 'it goes' : 'they go'} at the end.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.m),
          Row(
            children: [
              Expanded(
                child: AppButton(label: n == 1 ? 'Add it' : 'Add them', expand: true, onPressed: w.addAside),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: AppButton.secondary(label: 'Let go', expand: true, onPressed: w.dropAside),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A search result: title, year and kind, and Add (or that it's on the list).
class _Result extends StatelessWidget {
  const _Result({required this.t, required this.added, required this.onAdd});
  final TmdbTitle t;
  final bool added;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => GlassCard(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.s, Space.s),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.title, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text([t.kind == 'tv' ? 'Show' : 'Film', if (t.year.isNotEmpty) t.year].join(', '), style: Type.bodySmall),
            ],
          ),
        ),
        const SizedBox(width: Space.s),
        added
            ? Padding(
                padding: const EdgeInsets.all(Space.s),
                child: Text('On your list', style: Type.bodySmall),
              )
            : AppButton.secondary(label: 'Add', icon: AppIcons.plus, onPressed: onAdd),
      ],
    ),
  );
}

/// A title on the list: its poster, name, app and moods; picked, its app and moods can be changed.
class _TitleRow extends StatelessWidget {
  const _TitleRow({
    required this.w,
    required this.t,
    required this.index,
    required this.picked,
    required this.handle,
    required this.onTap,
    required this.drag,
  });
  final WatchlistState w;
  final WatchTitle t;
  final int index;
  final bool picked, handle;
  final VoidCallback onTap;

  /// Makes the title's line one that can be dragged to another place.
  final Widget Function(Widget line) drag;

  @override
  Widget build(BuildContext context) {
    final app = w.appNameOf(t);
    final poster = w.pictureOf(t.key);
    final last = index == w.titles.length - 1;
    final status = w.fetching.contains(t.key)
        ? 'Fetching its poster'
        : w.failed.contains(t.key)
        ? 'No poster yet'
        : app == null
        ? 'No app on the TV to open it'
        : 'Opens in $app';
    return Semantics(
      label: '${index + 1}. ${t.tmdb.title}${t.tmdb.year.isEmpty ? '' : ', ${t.tmdb.year}'}. $status',
      selected: picked,
      button: true,
      onTap: onTap,
      customSemanticsActions: {
        if (index > 0) const CustomSemanticsAction(label: 'Move up'): () => w.move(index, index - 1),
        if (!last) const CustomSemanticsAction(label: 'Move down'): () => w.move(index, index + 1),
        const CustomSemanticsAction(label: 'Remove'): () => w.remove(t.key),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: GlassCard(
          selected: picked,
          padding: const EdgeInsets.all(Space.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExcludeSemantics(
                child: drag(
                  ColoredBox(
                    color: const Color(0x00000000),
                    child: Row(
                      children: [
                        if (handle) ...[
                          const Icon(AppIcons.drag, color: Palette.white, size: 18),
                          const SizedBox(width: Space.xs),
                        ],
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SizedBox(
                            width: 32,
                            height: 48,
                            child: poster == null
                                ? const DecoratedBox(decoration: BoxDecoration(color: Color(0x22FFFFFF)))
                                : Image.memory(poster, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 96),
                          ),
                        ),
                        const SizedBox(width: Space.m),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t.tmdb.title, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 2),
                              Text(status, style: Type.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (picked) _TitleDetail(w: w, t: t, index: index),
            ],
          ),
        ),
      ),
    );
  }
}

class _TitleDetail extends StatelessWidget {
  const _TitleDetail({required this.w, required this.t, required this.index});
  final WatchlistState w;
  final WatchTitle t;
  final int index;

  @override
  Widget build(BuildContext context) {
    final onTv = w.appsOnTv?.call();
    final apps = [
      for (final a in StreamingApp.all)
        if (onTv == null || onTv.contains(a.package) || a.package == t.app) a,
    ];
    final moods = w.data.moodsOf(t);
    final theirs = w.data.tv != null && (t.tvKey != null || w.data.tv!.deckTitle(t.key) != null);
    final cards = w.data.tv == null
        ? Moods.pickable
        : [
            for (final c in w.cards)
              if (c.name != Moods.anything) c.name,
          ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.s, Space.m, Space.s, Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Opens in', style: Type.label),
          const SizedBox(height: Space.xs),
          if (apps.isEmpty)
            Text('The TV has none of the streaming apps this app knows.', style: Type.bodySmall)
          else
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                for (final a in apps)
                  _Chip(label: a.name, on: a.package == t.app, onTap: () => w.setApp(t.key, a.package)),
              ],
            ),
          const SizedBox(height: Space.m),
          Text('Moods', style: Type.label),
          const SizedBox(height: Space.xs),
          if (w.data.canHaveMoods(t))
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                for (final m in cards) _Chip(label: m, on: moods.contains(m), onTap: () => w.toggleMood(t.key, m)),
              ],
            ),
          const SizedBox(height: Space.xs),
          Text(
            !w.data.canHaveMoods(t)
                ? 'The TV has a cut-out of this one and no poster, so it can\'t go on a mood card. Remove it and add it '
                      'again to give it a poster.'
                : theirs
                ? 'As your TV has it.'
                : t.moods == null
                ? 'From its genres on TMDB. Every title is also in Anything at all.'
                : 'Chosen here.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.m),
          if (t.moods != null && !theirs) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton.secondary(label: 'Moods from genres', onPressed: () => w.moodsFromGenres(t.key)),
            ),
            const SizedBox(height: Space.s),
          ],
          if (w.canFindCutOut(t)) ...[_CutOutSection(w: w, t: t), const SizedBox(height: Space.m)],
          Row(
            children: [
              AppButton.secondary(
                label: 'Move up',
                icon: AppIcons.chevronUp,
                iconOnly: true,
                onPressed: index > 0 ? () => w.move(index, index - 1) : null,
              ),
              const SizedBox(width: Space.xs),
              AppButton.secondary(
                label: 'Move down',
                icon: AppIcons.chevronDown,
                iconOnly: true,
                onPressed: index < w.titles.length - 1 ? () => w.move(index, index + 1) : null,
              ),
              const Spacer(),
              AppButton.secondary(label: 'Remove', onPressed: () => w.remove(t.key)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Cutting out the title's character: the button, what was found in its pictures to pick from, and the size and place of
/// the one picked. Only on a Mac that can (WatchlistState.canCutOut).
class _CutOutSection extends StatelessWidget {
  const _CutOutSection({required this.w, required this.t});
  final WatchlistState w;
  final WatchTitle t;

  @override
  Widget build(BuildContext context) {
    final search = w.cutting?.key == t.key ? w.cutting : null;
    final cut = t.cutOut, found = search?.found;
    final searching = search != null && found == null && search.problem == null;
    final raw = t.tvKey == null ? null : w.data.tv?.item(t.key);
    final tvHasOne = raw != null && !TvLists.isPoster(raw);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Character', style: Type.label),
        const SizedBox(height: Space.xs),
        if (searching)
          MarkLine(
            mark: const Mark.waiting(),
            title: search.total == 0
                ? 'Fetching its pictures from TMDB'
                : 'Looking for the character, picture ${(search.done + 1).clamp(1, search.total)} of ${search.total}',
          )
        else if (search?.problem case final p?)
          MarkLine(mark: const Mark.problem(), title: p)
        else if (found != null && found.isEmpty)
          MarkLine(
            mark: const Mark.problem(),
            title: w.isCutOut(t)
                ? 'No character found in its pictures, so the cut-out it has stays.'
                : 'No character found in its pictures, so the poster stays.',
          )
        else if (found == null && cut == null)
          Text(
            tvHasOne
                ? 'It has a cut-out from your TV. Cut it out again to pick another, or to move it.'
                : 'Stands on the TV cut out of one of its pictures, instead of its poster.',
            style: Type.bodySmall,
          ),
        if (found != null && found.isNotEmpty) ...[
          Text(
            cut == null ? 'Pick one. The mini TV shows it at once.' : 'Pick another any time.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.s),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final (i, f) in found.indexed)
                _CutOutTile(
                  f: f,
                  label: 'Cut-out ${i + 1} of ${found.length}',
                  on: w.isChosen(t.key, f),
                  onTap: () => w.chooseCutOut(t.key, i),
                ),
            ],
          ),
        ],
        if (cut != null) ...[
          const SizedBox(height: Space.s),
          for (final (label, value, min, max, set) in [
            ('Size', cut.size, CutOut.sizeMin, CutOut.sizeMax, (int v) => w.adjustCutOut(t.key, size: v)),
            ('Left or right', (cut.dx * 100).round(), -40, 40, (int v) => w.adjustCutOut(t.key, dx: v / 100)),
            // Up is more, as it looks; the TV counts down from the top.
            ('Down or up', (-cut.dy * 100).round(), -40, 40, (int v) => w.adjustCutOut(t.key, dy: -v / 100)),
          ])
            ControlRow(
              label: label,
              stacked: true,
              control: LayoutBuilder(
                builder: (context, box) => GlassSlider(
                  value: value.clamp(min, max),
                  min: min,
                  max: max,
                  step: label == 'Size' ? 5 : 1,
                  width: (box.maxWidth - Space.m - 44).clamp(80, 220),
                  label: '$label of the cut-out',
                  format: (v) => '$v%',
                  onChanged: set,
                ),
              ),
            ),
          Text('Or drag it on the mini TV.', style: Type.bodySmall),
        ],
        const SizedBox(height: Space.s),
        if (!w.hasKey)
          Text('Cutting one out needs your TMDB key, above.', style: Type.bodySmall)
        else
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              if (found == null || found.isEmpty)
                AppButton.secondary(
                  label: search?.problem != null
                      ? 'Try again'
                      : w.isCutOut(t)
                      ? 'Cut out again'
                      : 'Cut out the character',
                  onPressed: searching ? null : () => w.findCutOuts(t.key),
                ),
              if (cut?.adjusted ?? false)
                AppButton.secondary(
                  label: 'Reset size and place',
                  onPressed: () => w.adjustCutOut(t.key, dx: 0, dy: 0, size: 100),
                ),
              if (cut != null)
                AppButton.secondary(
                  label: tvHasOne ? 'Back to the TV\'s cut-out' : 'Back to the poster',
                  onPressed: () => w.dropCutOut(t.key),
                ),
            ],
          ),
      ],
    );
  }
}

/// One cut-out to pick, on black as the TV shows it; a white edge on the one picked.
class _CutOutTile extends StatelessWidget {
  const _CutOutTile({required this.f, required this.label, required this.on, required this.onTap});
  final FoundCutOut f;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    label: label,
    excludeSemantics: true,
    child: FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            onTap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Builder(
          builder: (context) => Container(
            width: 84,
            height: 112,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFF000000),
              borderRadius: BorderRadius.circular(Radii.button),
              border: Border.all(
                color: on || Focus.of(context).hasPrimaryFocus ? Palette.white : Palette.cardBorder,
                width: on ? 2 : 1,
              ),
            ),
            child: Image.memory(f.png, fit: BoxFit.contain, gaplessPlayback: true, cacheHeight: 224),
          ),
        ),
      ),
    ),
  );
}

/// A small on/off choice: glass, white edge when on.
class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    label: label,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Sizes.minTap),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: on ? Palette.cardFillSelected : Palette.cardFill,
            borderRadius: BorderRadius.circular(Radii.button),
            border: Border.all(color: on ? Palette.cardBorderSelected : Palette.cardBorder),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (on) ...[const Icon(AppIcons.check, color: Palette.white, size: 16), const SizedBox(width: 6)],
                Text(label, style: on ? Type.label : Type.body),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
