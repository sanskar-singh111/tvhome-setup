// The Fonts page: for this theme, the font of each place the launcher lets a theme change (font_look.dart): the
// clock, the date and weather, the app names, and the line above the dock. Each place offers the free fonts the
// launcher bundles and a font of the person's own; every change shows on the mini TV at once, in the launcher's own
// sizes. This page owns fonts: the Clock page only shows which font the clock has and links here.
//
// "Use my own font" opens the system's picker for one file. What's in it is checked (core/font_file.dart: a single
// TrueType or OpenType font, 32 MB at most, with every letter and digit the launcher draws), never its name; a file that
// fails is refused in words and nothing changes. It's kept in memory and goes only into the theme's fonts/ folder on
// the TV, with Put on TV.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform/pick_font.dart';
import '../platform/pick_photo.dart' show PickProblem;
import '../setup/step_card.dart';
import '../ui/buttons.dart';
import '../ui/controls.dart';
import '../ui/icons.dart';
import '../ui/tokens.dart';
import 'editor_controller.dart';
import 'font_look.dart';
import 'mini_tv.dart' show placeStyle;
import 'wallpaper_page.dart' show PageBusy;

/// The picker "Use my own font" opens; tests put a file of their own here.
Future<Uint8List?> Function() fontPicker = pickFont;

/// Opens the system's picker and checks the file chosen in it as a font for [place].
Future<void> chooseOwnFont(EditorController e, FontPlace place) async {
  final Uint8List? bytes;
  try {
    bytes = await fontPicker();
  } on PickProblem catch (p) {
    e.setup.log.add('fonts: picker: ${p.message}');
    e.showFontProblem(p.message, place);
    return;
  } catch (err) {
    e.setup.log.add('fonts: picker failed: $err');
    e.showFontProblem('The file couldn\'t be opened.', place);
    return;
  }
  if (bytes == null) return; // cancelled
  await e.addOwnFont(bytes, place);
}

/// The Fonts page, scrolling, [width] wide inside [padding]: the panel on a computer, the sheet on a phone.
class FontsPage extends StatelessWidget {
  const FontsPage({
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
    final own = e.ownFonts;
    return SingleChildScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Each part of Home can have its own font, in this theme.', style: Type.body),
          const SizedBox(height: Space.xs),
          Text('Only use fonts you\'re allowed to use.', style: Type.bodySmall),
          for (final place in FontPlace.values) ...[
            const SizedBox(height: Space.xl),
            _PlaceFonts(e: e, place: place, width: width),
          ],
          if (own.isNotEmpty) ...[
            const SizedBox(height: Space.xl),
            Semantics(header: true, child: Text('Your fonts', style: Type.label)),
            const SizedBox(height: Space.xs),
            for (final path in own) _OwnFontRow(e: e, path: path),
          ],
          ...trailing,
          SizedBox(height: bottom),
        ],
      ),
    );
  }
}

/// One place: its name, its words in its font as the TV draws them, the fonts it can have, and Use my own font.
class _PlaceFonts extends StatelessWidget {
  const _PlaceFonts({required this.e, required this.place, required this.width});
  final EditorController e;
  final FontPlace place;
  final double width;

  @override
  Widget build(BuildContext context) {
    final look = e.fontLook;
    final shown = look.shown(place);
    final fallback = FontKeys.fallback(place, big: look.big).font;
    final choices = [
      for (final f in TvFont.freeFor(place)) PlaceFont(f),
      // Roboto Flex narrower or bolder, with its axes: for the clock, which is drawn large.
      if (place == FontPlace.clock) shown.flexAxes ? shown : PlaceFont.flexTall,
      for (final path in e.ownFonts) shown.file == path ? shown : OwnFonts.pick(path),
      if (shown.font == TvFont.theme) shown else ?e.themeFontIn(place),
    ];
    final busy = e.openingFont && e.fontPlace == place;
    final cardWidth = (width - Space.s) / 2;
    final weight = shown.font == TvFont.own ? OwnFonts.infoOf(shown.file!)?.weight : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text(place.title, style: Type.label)),
        const SizedBox(height: 2),
        Text(place.detail, style: Type.bodySmall),
        const SizedBox(height: Space.s),
        _Sample(e: e, place: place, font: shown),
        const SizedBox(height: Space.s),
        Wrap(
          spacing: Space.s,
          runSpacing: Space.s,
          children: [
            for (final f in choices)
              SizedBox(
                width: cardWidth,
                child: _FontCard(
                  place: place,
                  font: f,
                  detail: f.font == fallback ? 'Default' : null,
                  selected: _same(f, shown),
                  onTap: () => e.setPlaceFont(place, f),
                ),
              ),
          ],
        ),
        if (shown.flexAxes) ...[
          ControlRow(
            label: 'Width',
            detail: 'Narrower digits stand taller',
            stacked: true,
            control: GlassSlider(
              value: (shown.axes['wdth'] ?? 100).round(),
              min: RobotoFlexAxes.widthMin,
              max: RobotoFlexAxes.widthMax,
              step: 1,
              label: '${place.title} width',
              format: (v) => '$v',
              width: width - 44 - Space.m,
              onChanged: (v) => e.setFlexAxes(place, width: v.toDouble()),
            ),
          ),
          ControlRow(
            label: 'Weight',
            detail: 'Thinner or bolder',
            stacked: true,
            control: GlassSlider(
              value: (shown.axes['wght'] ?? 400).round(),
              min: RobotoFlexAxes.weightMin,
              max: RobotoFlexAxes.weightMax,
              step: 10,
              label: '${place.title} weight',
              format: (v) => '$v',
              width: width - 44 - Space.m,
              onChanged: (v) => e.setFlexAxes(place, weight: v.toDouble()),
            ),
          ),
        ],
        if (weight != null)
          ControlRow(
            label: 'Weight',
            detail: 'Thinner or bolder, as this font allows',
            stacked: true,
            control: GlassSlider(
              value: (shown.axes['wght'] ?? weight.standard).round(),
              min: weight.min.round(),
              max: weight.max.round(),
              step: 50,
              label: '${place.title} weight',
              format: (v) => '$v',
              width: width - 44 - Space.m,
              onChanged: (v) => e.setOwnWeight(place, v.toDouble()),
            ),
          ),
        const SizedBox(height: Space.s),
        if (busy)
          const PageBusy('Checking the font')
        else
          AppButton.secondary(
            label: 'Use my own font',
            icon: AppIcons.plus,
            expand: true,
            onPressed: e.openingFont ? null : () => chooseOwnFont(e, place),
          ),
        if (e.fontProblem case final problem? when e.fontPlace == place) ...[
          const SizedBox(height: Space.s),
          MarkLine(mark: const Mark.problem(), title: problem),
        ],
      ],
    );
  }

  /// The same font, whatever its weight (Roboto Flex and Roboto Flex Tall are two).
  static bool _same(PlaceFont a, PlaceFont b) => a.font == b.font && a.file == b.file && a.flexAxes == b.flexAxes;
}

/// The place's own words in its font, white on the dark the TV shows them on, following every change.
class _Sample extends StatelessWidget {
  const _Sample({required this.e, required this.place, required this.font});
  final EditorController e;
  final FontPlace place;
  final PlaceFont font;

  String get _words {
    final apps = e.apps;
    return switch (place) {
      FontPlace.clock => '10:08',
      FontPlace.line => 'Tuesday 8 December',
      FontPlace.labels => apps.isEmpty ? 'YouTube  Photos  Music' : apps.take(3).map((a) => a.name).join('  '),
      FontPlace.taglines => apps.isEmpty ? 'Say hello' : apps.first.name,
    };
  }

  @override
  Widget build(BuildContext context) {
    final size = place == FontPlace.clock ? 40.0 : 20.0;
    return ExcludeSemantics(
      child: Container(
        height: place == FontPlace.clock ? 64 : 48,
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(color: const Color(0x8C05070D), borderRadius: BorderRadius.circular(Radii.card - 4)),
        child: Text(
          _words,
          style: placeStyle(font, place, size, Palette.white),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
        ),
      ),
    );
  }
}

/// A font, shown in itself: a few letters (the time on the clock) in it, and its name.
class _FontCard extends StatelessWidget {
  const _FontCard({required this.place, required this.font, required this.selected, required this.onTap, this.detail});
  final FontPlace place;
  final PlaceFont font;
  final bool selected;
  final VoidCallback? onTap;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final title = font.title;
    final line =
        detail ??
        (font.flexAxes
            ? 'Roboto Flex'
            : font.font == TvFont.own
            ? 'Yours'
            : font.font == TvFont.theme
            ? font.font.detail
            : null);
    return ChoiceCard(
      selected: selected,
      onTap: onTap,
      semanticLabel: line == null ? title : '$title, $line',
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              font.font == TvFont.theme && !font.drawnTheme ? '--' : (place == FontPlace.clock ? '10:08' : 'Aa'),
              style: placeStyle(font, place, 24, Palette.white),
              maxLines: 1,
            ),
            const SizedBox(height: 2),
            Text(title, style: Type.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(line ?? ' ', style: Type.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

/// A font of the person's own in this theme: its name, size, where it's used, and Remove.
class _OwnFontRow extends StatelessWidget {
  const _OwnFontRow({required this.e, required this.path});
  final EditorController e;
  final String path;

  @override
  Widget build(BuildContext context) {
    final info = OwnFonts.infoOf(path);
    final used = [
      for (final p in FontPlace.values)
        if (e.fontLook[p]?.file == path) p.title,
    ];
    final size = info == null ? '' : '${(info.bytes / 1024).round()} KB';
    return ControlRow(
      label: info == null || info.family.isEmpty ? 'My own font' : info.family,
      detail: used.isEmpty ? '$size, not used, so it isn\'t sent' : '$size, for ${used.join(', ')}',
      control: TextLink(label: 'Remove', onPressed: () => e.removeOwnFont(path)),
    );
  }
}
