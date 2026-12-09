// The apps the mini TV shows. The launcher fills its dock from dock_apps (its own list, in this order) with the apps
// the TV has, then the free slots with the TV's other apps (fill_dock). With launcher 2.8 the mini TV draws each app's
// own picture from the TV (core/app_art.dart); without one, a tile is drawn as the launcher draws an app without a
// banner: its icon (here a square in the app's colour with its initial) and its name. The colour is also what the glow
// takes, as the launcher's would. Names are the TV's own labels where it gave them (core/app_labels.dart), so the
// second row's order by name matches the TV's; otherwise, and in demo mode, the names below.
import 'dart:ui' show Color;

enum MiniMark { initial, ring, play }

class MiniApp {
  const MiniApp(this.package, this.name, this.color, {this.mark = MiniMark.initial, this.banner, this.glow});
  final String package, name;

  /// The letter tile's colour, and the glow's unless [glow] says otherwise.
  final Color color;

  /// The glow's colour when it isn't [color]: the theme's app_colors, else the colour the launcher samples from the
  /// app's picture (app_colour.dart).
  final Color? glow;

  /// What the glow and the focus glass take.
  Color get glowColor => glow ?? color;

  MiniApp withGlow(Color? g) => g == glow ? this : MiniApp(package, name, color, mark: mark, banner: banner, glow: g);
  final MiniMark mark;

  /// A banner tile: the card is this colour all over and shows the mark and the name across it.
  final Color? banner;
}

abstract final class MiniApps {
  /// The launcher's dock_apps (res/values/config.xml), in its order.
  static const dockApps = [
    'com.google.android.youtube.tv',
    'com.netflix.ninja',
    'in.startv.hotstar',
    'com.amazon.amazonvideo.livingroom',
    'app.netmirror.newtv',
  ];

  static const known = <String, (String, Color)>{
    'com.google.android.youtube.tv': ('YouTube', Color(0xFFE62117)),
    'com.netflix.ninja': ('Netflix', Color(0xFFE50914)),
    'in.startv.hotstar': ('JioHotstar', Color(0xFF1F6FE0)),
    'com.amazon.amazonvideo.livingroom': ('Prime Video', Color(0xFF1A98FF)),
    'app.netmirror.newtv': ('NetMirror', Color(0xFFD81F26)),
    'com.spotify.tv.android': ('Spotify', Color(0xFF1DB954)),
    'com.sonyliv': ('Sony LIV', Color(0xFFE8A33D)),
    'com.apple.atve.androidtv.appletv': ('Apple TV', Color(0xFF8E8E93)),
    'com.disney.disneyplus': ('Disney+', Color(0xFF1E5BE6)),
    'com.google.android.youtube.tvmusic': ('YouTube Music', Color(0xFFE62117)),
    'com.google.android.youtube.tvkids': ('YouTube Kids', Color(0xFFE62117)),
    'com.plexapp.android': ('Plex', Color(0xFFE5A00D)),
    'org.xbmc.kodi': ('Kodi', Color(0xFF17B2E7)),
    'tv.twitch.android.app': ('Twitch', Color(0xFF9146FF)),
    'com.zee5.android.tv': ('ZEE5', Color(0xFF8230C6)),
    'com.jio.jioplay.tv': ('JioTV', Color(0xFFD9008D)),
    'com.mxtech.videoplayer.television': ('MX Player', Color(0xFF2196F3)),
    'com.google.android.apps.youtube.creator': ('YouTube Studio', Color(0xFFE62117)),
    'com.mitv.tvhome.mitvplus': ('Mi TV+', Color(0xFFFF6900)),
    'com.android.vending': ('Google Play Store', Color(0xFF01875F)),
    'com.android.tv.settings': ('Settings', Color(0xFF5F6368)),
  };

  /// The apps a TV has in Look around without a TV: the launcher's dock apps, and a few more to add to it.
  static const demoApps = [
    ...dockApps,
    'com.spotify.tv.android',
    'com.disney.disneyplus',
    'com.google.android.youtube.tvmusic',
    'com.plexapp.android',
    'org.xbmc.kodi',
    'com.android.vending',
  ];

  /// What the launcher doesn't show as a tile by default: itself, its family, and hidden_apps (the Live TV app). A
  /// TV's own list (launcher 2.9) can show the family's other launcher.
  static const _self = 'io.github.sanskar_singh111.tvhome';
  static const _never = {_self, 'com.gathin.tvhome', 'com.mediatek.wwtv.tvcenter'};

  /// The TV's apps (its LEANBACK_LAUNCHER entries) in the launcher's order: [dock] (the theme's dock_apps, else the
  /// launcher's own) first in its order, skipping any the TV doesn't have, then the rest by name (AppAdapter.reload,
  /// ignoring case), which also fill the dock's free places (fill_dock). Without a TV (or a TV that didn't say), the
  /// launcher's own dock list stands in. [labels] are the TV's names by package; an app without one keeps the name
  /// here. [glows] are each app's glow colour where it isn't its letter tile's. [fromHome]: the list is the launcher's
  /// own (launcher 2.9, the apps Home shows), taken as it is; otherwise the apps the launcher never shows by default
  /// are left out.
  static List<MiniApp> forTv(
    List<String>? tvApps, {
    List<String> dock = dockApps,
    Map<String, String> labels = const {},
    Map<String, Color> glows = const {},
    bool fromHome = false,
  }) {
    final have = [
      for (final p in (tvApps == null || tvApps.isEmpty ? dockApps : tvApps))
        if (fromHome ? p != _self : !_never.contains(p)) p,
    ];
    final haveSet = have.toSet(), dockSet = dock.toSet();
    MiniApp app(String p) => of(p, label: labels[p]).withGlow(glows[p]);
    final docked = [
      for (final p in dock.toSet())
        if (haveSet.contains(p)) app(p),
    ];
    final rest = [
      for (final p in have)
        if (!dockSet.contains(p)) app(p),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [...docked, ...rest];
  }

  /// A known app by its name and colour; any other by a name made from its package and a calm colour of its own.
  /// [label], the TV's name for it, comes first.
  static MiniApp of(String package, {String? label}) {
    final k = known[package];
    if (k != null) return MiniApp(package, label ?? k.$1, k.$2);
    return MiniApp(package, label ?? nameFrom(package), _palette[package.hashCode.abs() % _palette.length]);
  }

  /// "com.sonyliv" is "Sonyliv", "org.videolan.vlc" is "Videolan": the maker, or the app when that's all there is.
  static String nameFrom(String package) {
    const generic = {'com', 'org', 'net', 'in', 'io', 'tv', 'app', 'apps', 'android', 'google', 'atv', 'androidtv'};
    final parts = package.split('.').where((p) => p.isNotEmpty && !generic.contains(p.toLowerCase())).toList();
    final w = parts.isEmpty ? package : parts.first;
    return w[0].toUpperCase() + w.substring(1);
  }

  static const _palette = [
    Color(0xFF3D7BD9),
    Color(0xFF2E9E8F),
    Color(0xFFC0563A),
    Color(0xFF5F8FA6),
    Color(0xFFC79A2E),
    Color(0xFF4F8F3A),
  ];
}
