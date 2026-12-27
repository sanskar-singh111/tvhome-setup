// Credits: what this app is built on, and TMDB's attribution as its terms ask (themoviedb.org/about/logos-attribution):
// the notice "This product uses the TMDB API but is not endorsed or certified by TMDB." and TMDB's own logo, the
// "Primary short (blue)" SVG exactly as TMDB serves it (assets/credits/tmdb-blue-short.svg; its SHA-256 is the hash in
// TMDB's own file name), drawn small, under this app's name and less prominent than it. Where a title streams comes
// from JustWatch through TMDB, which is credited too.
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../setup/setup_controller.dart' show SetupEnvironment;
import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/tokens.dart';
import 'privacy.dart';
import 'update_ui.dart';

abstract final class TmdbCredit {
  static const notice = 'This product uses the TMDB API but is not endorsed or certified by TMDB.';
  static const logo = 'assets/credits/tmdb-blue-short.svg';

  /// The logo's shape (its viewBox): 273.42 by 35.52.
  static const logoAspect = 273.42 / 35.52;
}

/// TMDB's logo, drawn as TMDB's own SVG shows it. The file is kept exactly as TMDB serves it; flutter_svg ignores
/// its <style> element, so the one rule there (.cls-1, the gradient fill) is applied to the path when it is read, in
/// memory only, or the logo would draw black.
class TmdbLogo extends StatelessWidget {
  const TmdbLogo({super.key, required this.height});
  final double height;

  static Future<String>? _svg;

  /// The SVG with its class rule written onto the elements that use it.
  static String inlineStyle(String svg) {
    final rule = RegExp(r'\.cls-1\{([^}]*)\}').firstMatch(svg)?[1];
    if (rule == null) return svg;
    final attrs = [
      for (final d in rule.split(';'))
        if (d.contains(':')) '${d.split(':')[0].trim()}="${d.substring(d.indexOf(':') + 1).trim()}"',
    ].join(' ');
    return svg.replaceAll('class="cls-1"', attrs);
  }

  @override
  Widget build(BuildContext context) {
    final w = height * TmdbCredit.logoAspect;
    return SizedBox(
      width: w,
      height: height,
      child: FutureBuilder<String>(
        future: _svg ??= DefaultAssetBundle.of(context).loadString(TmdbCredit.logo).then(inlineStyle),
        builder: (context, s) => s.hasData ? SvgPicture.string(s.data!, width: w, height: height) : const SizedBox(),
      ),
    );
  }
}

/// TMDB's logo and notice, small: 12 px tall, the notice in small text.
class TmdbNotice extends StatelessWidget {
  const TmdbNotice({super.key, this.justWatch = true});
  final bool justWatch;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'TMDB. ${TmdbCredit.notice}${justWatch ? ' Where to watch: JustWatch, through TMDB.' : ''}',
    child: ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const TmdbLogo(height: 12),
          const SizedBox(height: Space.s),
          Text(TmdbCredit.notice, style: Type.bodySmall),
          if (justWatch) ...[
            const SizedBox(height: Space.xs),
            Text('Where a title streams comes from JustWatch, through TMDB.', style: Type.bodySmall),
          ],
        ],
      ),
    ),
  );
}

/// The Credits dialog: this app's name first and largest, with its version, then what it uses, TMDB last and small.
Future<void> showCredits(BuildContext context, SetupEnvironment env) => showGlassDialog<void>(
  context,
  builder: (dialog) => GlassDialog(
    title: 'TV Setup',
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.m,
          children: [
            Text('Version ${env.appVersion}', style: Type.body),
            TextLink(
              label: 'Check for updates',
              onPressed: () {
                Navigator.of(dialog).pop();
                showUpdateCheck(context, env);
              },
            ),
          ],
        ),
        const SizedBox(height: Space.m),
        Text('Credits', style: Type.label),
        const SizedBox(height: Space.s),
        for (final line in const [
          'Launcher and the two themes: CleanYourTV by Gathin, MIT licence.',
          'ADB client: flutter_adb by Pepe Tiebosch, BSD-3-Clause, changed for this app.',
          'Fonts: Inter, Outfit and Roboto Flex, SIL Open Font License 1.1.',
          'Weather places: Open-Meteo.',
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xs),
            child: Text(line, style: Type.bodySmall),
          ),
        const SizedBox(height: Space.l),
        const TmdbNotice(),
      ],
    ),
    actions: [
      AppButton.secondary(
        label: 'Privacy',
        onPressed: () {
          Navigator.of(dialog).pop();
          showPrivacy(context);
        },
      ),
      AppButton(label: 'Close', onPressed: () => Navigator.of(dialog).pop()),
    ],
  ),
);
