// Privacy: what this app keeps, where, and which servers it talks to. The README's Privacy section says the same.
// Checked against the code for 1.0: the only hosts are the TV, TMDB (api.themoviedb.org, api.tmdb.org as its
// fallback, image.tmdb.org for posters, www.themoviedb.org for the sign-in page and its reachability check),
// Open-Meteo's geocoding (geocoding-api.open-meteo.com), and GitHub (api.github.com, only when Check for updates is
// pressed; github.com only ever opens in the browser). Checked again for 1.0.5 and 1.2.0. "Where it streams" picks the country
// out of TMDB's answer on this device, so the country is never sent.
import 'package:flutter/widgets.dart';

import '../ui/buttons.dart';
import '../ui/dialog.dart';
import '../ui/tokens.dart';

abstract final class Privacy {
  static const summary =
      'TV Setup has no account, no ads, no analytics and no tracking. It sends nothing about you '
      'or how you use it.';

  /// Each part: a heading and its lines.
  static const parts = <(String, List<String>)>[
    (
      'Kept on this device',
      [
        'The key that lets this device talk to your TV, your TMDB key and your TMDB sign-in are kept in the system\'s '
            'secret store: the Keychain on a Mac, Credential Manager on Windows, the Android Keystore on a phone. '
            'Never in a file, the log or on the TV.',
        'TV Setup\'s own folder holds how each TV was before setup and a copy of its theme (for Undo everything), '
            'your watchlist and its posters, pictures from your TV\'s theme and its apps, and a log with no addresses, '
            'names or keys.',
        'If you use Night light, that folder also holds the TV\'s own picture colours, so they can be put back exactly.',
        'For each TV you set up, so the next start is quick: its name, model and last address, its apps\' names, the '
            'settings of its theme, and a code that tells it from other TVs. The code is made from the TV\'s serial '
            'number and Android ID; those themselves are never kept, and none of it is shown, logged or sent. Forget '
            'this TV, under Your TVs, removes it.',
      ],
    ),
    (
      'Sent only to your TV',
      [
        'Your own photos and fonts stay in memory, are never saved on this device, and go only to your TV. Photos '
            'go without their location or camera details.',
        'For Night light from sunset to sunrise, the place you chose and roughly where it is, to about a kilometre, so '
            'the TV can work out the times itself.',
      ],
    ),
    (
      'Who TV Setup talks to',
      [
        'Your TV, over your home network.',
        'TMDB, for the watchlist: what you search for, your key, and the posters. Signing in to TMDB happens on its '
            'own website, in your browser.',
        'Open-Meteo, when you look up a place on the Weather page, or choose Sunset to sunrise for Night light: only the '
            'place\'s name.',
        'GitHub, only when you press Check for updates: which version is the latest. Nothing about you or your TV goes '
            'along.',
        'Nothing else. Your TV asks Open-Meteo for the weather itself, for the place you chose.',
      ],
    ),
  ];
}

/// The Privacy dialog. Its text scrolls when the window is short; the Close button stays.
Future<void> showPrivacy(BuildContext context) => showGlassDialog<void>(
  context,
  builder: (context) => GlassDialog(
    title: 'Privacy',
    width: 560,
    body: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: (MediaQuery.sizeOf(context).height - 240).clamp(200, 900)),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(Privacy.summary, style: Type.body),
            for (final (heading, lines) in Privacy.parts) ...[
              const SizedBox(height: Space.l),
              Text(heading, style: Type.label),
              const SizedBox(height: Space.xs),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.xs),
                  child: Text(line, style: Type.bodySmall),
                ),
            ],
          ],
        ),
      ),
    ),
    actions: [AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop())],
  ),
);
