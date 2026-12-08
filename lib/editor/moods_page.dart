// The Moods page: the launcher's mood deck under the watchlist (launcher 2.9, MoodDeckView): a card per mood, Down from
// the watchlist; Right or OK spins a reel of the card's posters and opens one at random, or with mood posters opens a
// row of them to browse, with "Surprise me" and "I've watched it". The cards are made from the watchlist: each title
// is in the moods its TMDB genres give (or those chosen on the Watchlist page) and in "Anything at all"; a title with
// no app to open it is left out. Needs a TMDB key and the watchlist, as the launcher needs the watchlist.
import 'package:flutter/widgets.dart';

import '../core/watchlist.dart';
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/field.dart';
import '../ui/tokens.dart';
import 'credits.dart';
import 'editor_controller.dart';

class MoodsPage extends StatefulWidget {
  const MoodsPage({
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
  State<MoodsPage> createState() => _MoodsPageState();
}

class _MoodsPageState extends State<MoodsPage> {
  final _heading = TextEditingController(), _rowHeading = TextEditingController();

  @override
  void initState() {
    super.initState();
    final w = widget.e.watch;
    _heading.text = w.setting<String>(WatchlistKeys.deckHeading, '');
    _rowHeading.text = w.setting<String>(WatchlistKeys.postersHeading, '');
  }

  @override
  void dispose() {
    _heading.dispose();
    _rowHeading.dispose();
    super.dispose();
  }

  void _turn(bool on) {
    final w = widget.e.watch;
    // The first time, the cards get TV Studio's line above them; it can be changed or cleared below.
    if (on && !w.data.settings.containsKey(WatchlistKeys.deckHeading) && _heading.text.isEmpty) {
      _heading.text = Moods.heading;
      w.set(WatchlistKeys.deckHeading, Moods.heading);
    }
    w.set(WatchlistKeys.deck, on ? true : null);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.e, w = e.watch;
    final watchlistOn = w.setting<bool>(WatchlistKeys.watchlist, false);
    final on = w.setting<bool>(WatchlistKeys.deck, false);
    final posters = w.setting<bool>(WatchlistKeys.posters, false);
    final children = <Widget>[];
    if (!w.on || !watchlistOn) {
      children.addAll([
        Text(
          'A card for each mood, under your watchlist: pick a mood and the TV picks a title from your list for you.',
          style: Type.bodySmall,
        ),
        const SizedBox(height: Space.m),
        MarkLine(
          mark: const Mark.info(),
          title: !w.on ? 'Needs a TMDB key, which you add on the Watchlist page.' : 'Needs the watchlist on.',
        ),
        const SizedBox(height: Space.s),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton.secondary(label: 'Go to Watchlist', onPressed: () => e.showPage(EditorPage.watchlist)),
        ),
      ]);
    } else {
      final openable = [
        for (final t in w.titles)
          if (WatchlistKeys.linkOf(t) != null) t,
      ];
      final shown = w.moodsShown;
      children.addAll([
        ControlRow(
          label: 'Mood cards',
          detail: 'Down from the watchlist. OK on a card spins its posters and opens one at random',
          control: GlassSwitch(value: on, label: 'Mood cards', onChanged: _turn),
        ),
        if (on) ...[
          if (openable.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text(
                'None of your titles has an app to open it yet, so there are no cards. Choose its app on the '
                'Watchlist page.',
                style: Type.bodySmall,
              ),
            ),
          const SizedBox(height: Space.l),
          Semantics(header: true, child: Text('Words above the cards', style: Type.label)),
          const SizedBox(height: Space.s),
          GlassField(
            controller: _heading,
            hint: 'None',
            semanticLabel: 'The line above the mood cards',
            width: widget.width,
            onChanged: (v) => w.set(WatchlistKeys.deckHeading, v.trim().isEmpty ? '' : v.trim()),
          ),
          const SizedBox(height: Space.xl),
          Semantics(header: true, child: Text('Cards', style: Type.label)),
          const SizedBox(height: Space.xs),
          Text(
            'A card shows up to ${Moods.perCard} of its titles, in your watchlist\'s order. A card with none is left out.',
            style: Type.bodySmall,
          ),
          const SizedBox(height: Space.s),
          for (final m in Moods.all)
            _MoodRow(
              name: m.name,
              color: _colour(m.color),
              count: [
                for (final t in openable)
                  if (m.name == Moods.anything || t.moodsShown.contains(m.name)) t,
              ].length,
              shown: shown.contains(m.name),
              onChanged: (v) => w.showMood(m.name, v),
            ),
          const SizedBox(height: Space.xl),
          ControlRow(
            label: 'Mood posters',
            detail: 'OK on a card opens a row of its posters to browse instead of spinning',
            control: GlassSwitch(
              value: posters,
              label: 'Mood posters',
              onChanged: (v) => w.set(WatchlistKeys.posters, v ? true : null),
            ),
          ),
          if (posters) ...[
            const SizedBox(height: Space.l),
            Semantics(header: true, child: Text('Words above the row', style: Type.label)),
            const SizedBox(height: Space.s),
            GlassField(
              controller: _rowHeading,
              hint: 'The same as above the cards',
              semanticLabel: 'The line above a mood\'s posters',
              width: widget.width,
              onChanged: (v) => w.set(WatchlistKeys.postersHeading, v.trim()),
            ),
            const SizedBox(height: Space.l),
            ControlRow(
              label: 'Surprise me spins the card',
              detail: w.setting<bool>(WatchlistKeys.surpriseReel, true)
                  ? 'Down on the row goes back to the card, which spins and opens a title'
                  : 'Down on the row spins the row itself and stops on a title',
              control: GlassSwitch(
                value: w.setting<bool>(WatchlistKeys.surpriseReel, true),
                label: 'Surprise me spins the card',
                onChanged: (v) => w.set(WatchlistKeys.surpriseReel, v ? null : false),
              ),
            ),
            const SizedBox(height: Space.l),
            ControlRow(
              label: 'I\'ve watched it',
              detail:
                  'Hold OK on a poster for ${w.setting<int>(WatchlistKeys.removeHold, 5)} seconds to take it off '
                  'every card and the watchlist; the next Put on TV takes it off here too',
              control: GlassSwitch(
                value: w.setting<bool>(WatchlistKeys.watched, false),
                label: 'I\'ve watched it',
                onChanged: (v) => w.set(WatchlistKeys.watched, v ? true : null),
              ),
            ),
          ],
        ],
      ]);
    }
    return SingleChildScrollView(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...children,
          const SizedBox(height: Space.xl),
          const TmdbNotice(),
          ...widget.trailing,
          SizedBox(height: widget.bottom),
        ],
      ),
    );
  }
}

Color _colour(String hex) => Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

/// A mood: its colour, name and how many titles its card has, and whether it has a card.
class _MoodRow extends StatelessWidget {
  const _MoodRow({
    required this.name,
    required this.color,
    required this.count,
    required this.shown,
    required this.onChanged,
  });
  final String name;
  final Color color;
  final int count;
  final bool shown;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final n = count > Moods.perCard ? Moods.perCard : count;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: Type.label),
                Text(
                  n == 0 ? 'No titles yet' : '$n ${n == 1 ? 'title' : 'titles'}${shown ? '' : ', no card'}',
                  style: Type.bodySmall,
                ),
              ],
            ),
          ),
          GlassSwitch(value: shown, label: '$name card', onChanged: onChanged),
        ],
      ),
    );
  }
}
