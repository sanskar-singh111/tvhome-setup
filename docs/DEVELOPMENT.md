# TV Setup: how it works

Notes for anyone reading or changing the code: how the app talks to the TV, what each editor page writes, how the
Android app is built and measured, and how to test without a real TV. For what the app is and how to install it, see
the [README](../README.md).

## How it talks to the TV

One pure-Dart ADB client on every platform, a patched copy of [flutter_adb](https://pub.dev/packages/flutter_adb) in
`third_party/flutter_adb` (what changed is in its `LOCAL-CHANGES.md`). No `adb` binary is bundled.

- **One connection, kept open.** The TV shows one "Allow USB debugging?" question at a time, so the app makes a single
  attempt and keeps it open for three minutes while the person presses Allow. Back during that wait asks first
  (Stop waiting or Keep waiting), since closing the connection leaves a question on the TV that approves nothing.
- **Nothing while something plays.** Right before every change the app checks what's in front, whether any media
  session is playing or paused, and whether an input or Live TV is showing. If the TV doesn't say, it waits.
- **Backup first, first record wins.** How the TV was is saved on this computer and on the TV
  (`/data/local/tmp/tvsetup-backup.json`) before the first change, and never overwritten by a retry.
- **Home is checked.** The launcher must start on its own before it becomes Home, Home must resolve to it before the
  stock Home is switched off (never removed), and at the end the app presses Home and looks at what opened.
- **Themes are sent as a delta.** Only files whose checksum differs from the TV's copy are sent.
- **config.json goes last.** Every theme write (Put on TV from any page, setup, copying a theme across, Undo) puts
  each other file in place first (fonts, wallpaper, screensaver photo, pictures, `theme_revision`) and `config.json`
  last, and deletes what the new config no longer names only after it (`Installer.writeOrder`). A write cut off part
  way leaves the old config.json, which names only files still there; the launcher never reads a config that points
  at a file not yet written. `test/core_test.dart` checks the order, in batches and through the provider too.
- **It starts from the TV's own theme** ([below](#start-from-this-tv)). Keeping it is the default on every connection;
  starting fresh is chosen for the setup at hand and never remembered. Before a theme of the TV's own is replaced from
  the editor it asks, and nothing is written over a change this device hasn't read.
- **A launcher that was already there keeps its theme.** Its theme files are saved before setup (on the TV and on
  this computer, each checked by MD5) and put back by Undo everything, checked again file by file.
- **The key stays in the OS's secret store.** The ADB key lives in the macOS Keychain, Windows Credential Manager or,
  on Android, encrypted with a key that never leaves Android's Keystore. An older plain key file is moved in, read
  back, then wiped.
- **Changes that must not stop half way run in one command on the TV.** Switching the stock Home off and setting Home
  again (or turning it back on if Home lands elsewhere), the Home key helper's accessibility dance, and Undo's Home
  restore each run as one shell command that ignores hang-up and broken-pipe signals (`uncut` in
  `lib/core/installer.dart`). Checked on tv-preview: a plain command is killed when the connection drops, an uncut one
  finishes.
- **A quiet connection gets a keepalive.** After 10 s with no traffic the link sends one `true`, so a network that
  forgets idle connections can't strand the next step, and a dead link shows up at once.
- **A cut-off setup is offered again.** `unfinished-setup.json` in the support folder says which TV and which step;
  Find TV then offers Connect again (every step is safe to run again) or Forget it.
- **A connection lost before any change is opened again quietly.** On Model check and Review changes (nothing on the
  TV has changed yet) a lost link, or coming back to the app, reconnects with the trusted key and stays on the step;
  Continue and Make these changes wait meanwhile. If it can't, the step stays with the reason and Try again. During
  Make these changes a lost link stops setup as before.
- **A count is whole or not used.** Every folder listing ends with the TV's own file count (`@end N`); one without
  that end, or with fewer checksums than the count, is never taken as the folder. A command whose connection went
  before its answer was complete fails (`LinkDropped`) instead of returning the part that arrived. When the link drops
  while Continue counts what is on the TV, or during the backup, the app reconnects (the key is trusted by then) and
  starts that count, or the backup, again from the beginning, up to three times; then it says so and stays put.
  Continue, Connect and Make these changes each run once at a time, so tapping again while one runs does nothing, and
  going Back stops a count without moving on (`test/link_drop_test.dart`). Found on a real phone: each extra tap on
  Continue used to start a count, and when the link closed each one entered Review changes with a partial count.
- **Model check names the launcher already there.** When the launcher is on the TV, its line says "Already installed,
  version X" (and that setup updates it, when this app carries a newer one) instead of "Can be installed".

## Start from this TV

`lib/core/tv_theme.dart` reads what the TV has, `lib/core/watchlist_tv.dart` keeps its lists, and
`EditorController.loadFromTv` puts both in the editor.

- **Whose theme.** TV Studio's launcher (`com.gathin.tvhome`) when that's Home, else this app's. Review changes says
  what was found in one line and offers **Keep and edit** (the default) or **Start fresh from a theme**. Keeping TV
  Studio's copies its theme into the new launcher in setup, file for file; its own files are only ever read. Titles
  taken off on that launcher are left out of the copy.
- **Reading it.** The MD5 listing, `config.json`, then the files the config's folders hold, 16 to a transfer, each
  checked against its MD5. They're kept in `tv-files/` by MD5, so only what's new is read the next time, except
  wallpapers, screensaver photos and fonts, which may be the person's own and are never saved here; what no theme
  names any more is dropped. While it reads, the editor shows how far it is; when it can't, it offers Try again and
  sends nothing.
- **A look of its own is a theme of its own.** It joins the picks as **Your TV**, with every key and file as they came,
  known here or not. With nothing changed, `config.json` is the same bytes and nothing is sent; one changed setting
  sends that key alone. The glass pictures are the TV's until the look behind them changes. A layered `scene` stands
  as the wallpaper in the mini TV (drawn into one picture, never sent); a photo of the person's own takes its place on
  the TV, and Reset brings it back. A theme that is one of this app's as it ships just selects that theme.
- **The lists stay word for word.** Watchlist items and mood cards are kept as the TV's own JSON (TV Studio's cut-outs,
  glows, effects and deep links too) and laid out again only where something changed: taking a title off closes the gap
  on its page, moving one swaps places, and each figure keeps its size, row and feet. New titles are posters, on a page
  after TV Studio's cut-outs; a page that has posters too is this app's own, so they join it, and a cut-out made there on
  a Mac keeps its size, row and feet. Without a TMDB key the lists can still be moved, removed and switched; finding titles needs one.
- **Two sides.** `WatchlistMerge` compares three lists: what the TV had when this device last read or sent it, what it
  has now, and what's here. Each side's changes stay. A list this device had for no TV, or another one, is put aside
  and offered on the Watchlist page, never mixed in.
- **Never over an unread change.** Put on TV lists the folder first and compares it with what was last read or sent
  (`theme_revision` aside). When it differs nothing is written, and the dialog says what changed: **Reload from the TV**
  keeps the changes made here on top, **Put mine on anyway** replaces it. A title taken off on the TV counts as a
  change.

`test/start_from_tv_test.dart` drives all of it against a fake TV that runs the app's real commands in a local `sh`
(`test/support/sh_tv.dart`), and `tool/emulator_start_from_tv_test.dart` on tv-preview, checking TV Studio's files by
MD5 after every stage.

## Saved TVs

Up to 1.0.4 nothing recorded that a TV had finished setup: only the ADB key, the backup and the picture caches stayed,
and the note of an unfinished setup is deleted at Done. So each launch started at Find TV. "Always allow" lives on the
TV and only saved the prompt.

- **The record** (`lib/core/saved_tvs.dart`, `saved-tvs.json` in the support folder): name, model, last address, what
  Model check last saw, app names, and the theme's config and file MD5s; its files are in `tv-files/`. Never the person's
  own photos and fonts, nor a scene picture drawn with one of them in it. Written when setup reaches Done; Undo everything
  and Forget this TV remove it.
- **Identity** (`TvIdentity`): an HMAC-SHA256 of the serial number and Android ID under a random key kept on this device
  (`tv-id-key`). Null when neither number tells the TV from others, or the answer isn't whole; such a TV isn't
  remembered. Never logged. Backups are filed under it since 1.0.5; one filed under the model (1.0.4 and earlier) is used
  only when the launcher is already on the TV, since two TVs of a model share that name.
- **Launch** (`SetupController.openAtLaunch`): one saved TV opens the editor, several open Your TVs, none or a cut-off
  setup opens Find TV. `EditorController.openFromSaved` shows the kept theme (`TvLoad.saved`); Put on TV waits until the
  TV was read (`_refresh`), because the kept theme may lack files, and edits made meanwhile stay on top.
- **Connecting** (`connectSaved`): the last address first, then every TV with debugging on that a scan finds. Each is
  asked who it is, and the link is used only on a match. These probes set `TvLink.mayAsk` to false: the public key is
  never sent, so a TV that doesn't trust this device shows nothing. Only when no TV matches and the last address has a TV
  that doesn't trust this device is Allow asked for there, and the identity is checked again after it.
- **Changes** (`TvChange`): another firmware fingerprint, another launcher version, or Home gone from the launcher send
  the person through Model check and Review changes; until then Put on TV refuses.
- **Update the TV's launcher** (`Installer.updateLauncher`): offered when the bundled launcher is newer. Playback check,
  backup (the first record always stays), install, start check, and the theme's MD5s before and after. Undo everything goes
  back to before setup; there is no way back to the older launcher alone. A launcher newer than the bundled one is never
  replaced.
- **Check for updates** (`lib/core/update_check.dart`): one request to `api.github.com` per press. The page's address is
  made from the version, never taken from the answer, and only this repository's release pages open (`mayOpen`, and the
  same rule in `TvSetupPlugin.kt` and `MainFlutterWindow.swift`).

A photo of the person's own isn't kept here, so the editor first shows the theme without it. The mini TV bakes its
wallpaper once per picture, and never bakes the picture before it under the new one's name (`_WallpaperPainter.imageFrom`):
until 1.1.0 it did, and the photo stayed black. `test/own_photo_reopen_test.dart` measures the mini TV after a reopen on a
fake TV, `tool/emulator_own_photo_test.dart` on tv-preview.

Measured on 2026-12-27 against tv-preview with `tool/emulator_launch_test.dart` (the wizard with no scan and no taps, so
its real time was longer). The TV's files are listed many to one `md5sum` since 1.0.5 (`Installer.sumsCommand`), which
alone takes the wizard's way from 3.2 to 1.8 s:

| | Editor shown | TV read, Put on TV ready |
|---|---|---|
| Through the wizard, 1.0.4 | 3.2 to 3.3 s | 3.2 to 3.3 s |
| Saved TV | 0.22 to 0.24 s | 0.32 to 0.34 s |
| Saved TV, the real app on the phone emulator (profile build) | 1.3 to 2.2 s | 1.9 to 2.6 s, once 3.7 s |

`test/saved_tvs_test.dart` drives it on fake TVs on a fake network (`ShNetwork`), `test/saved_tv_screens_test.dart` the
screens. The phone emulator passes mDNS on to the home network: before opening the app there, block everything but this
Mac (`su 0 iptables -I OUTPUT 1 -o lo -j ACCEPT; iptables -I OUTPUT 2 -d 10.0.2.2 -j ACCEPT; iptables -I OUTPUT 3 -j
DROP`). A profile build is a separate app (`.profile`).

## Look

Setup runs over "Night Wave", drawn in code (`lib/ui/night_wave.dart`): a navy base, three waves with light only along
their edges, and a 30 s loop that only moves and fades cached layers. It stops when the window isn't focused, with
reduced motion and under dialogs. Glass in setup paints a pre-blurred copy of it instead of blurring live. The app logs
frame times every 30 s (build and raster, average, 95th percentile, worst, and frames over 8 ms) to the exported log.

## The mini TV

The editor shows the Home screen the theme will make, drawn by the launcher's own rules: its config keys and defaults
(`lib/editor/home_look.dart`), its layout in whole pixels on a 1080p TV (`home_layout.dart`, ported from
`activity_main.xml`, `item_app.xml`, `AppAdapter`, `DockDecoration` and `MainActivity`), its font, Outfit, and the
TV's own apps in the launcher's order (its LEANBACK_LAUNCHER list). Like Night Wave it never blurs and never redraws
what didn't change: the wallpaper is cropped once into a screen-sized picture, the glow is one tinted mask, the focus
glass one baked slab that only moves, and each Adjust change repaints only its own layer. Turning Calm focus on or
off shows the difference: focus steps to the next app and back with the launcher's springs.

Look around without a TV, on the Find TV screen, opens the editor with no connection: themes, Adjust and the mini TV
(with the launcher's own dock apps) all work, while Put on TV, Undo everything and the backup folder stay off, with
the note "Connect a TV to apply this."

`test/mini_tv_match_test.dart` sets the mini TV against screenshots of the real launcher on tv-preview
(`test/launcher_shots/`) for both shipped themes. On 9 November 2026: 96.9 % (Dusk Peaks) and 96.8 % (Ruska) of
pixels within 24 levels, every text edge within a pixel or two. What's left is the TV decoding the wallpaper in 16-bit
colour and the edges of text. The renders and difference pictures land in `build/mini_tv_match/`.

**The TV's own app pictures.** Launcher 2.8 hands out each app's tile picture (its banner, or its icon when it has
none) through its provider, read-only, for apps Home shows: `app_art/<package>.png`, drawn by the launcher's own rules
once per app version and cached on the TV. After Model check (and again after setup, when the launcher may only then
be 2.8) the app reads the ones it doesn't have, three at a time, checks each is a PNG of a sensible size, and keeps it
on this computer per TV and app version (`app-art/<tv id>/<package>@<versionCode>.png` in the support folder; the
versionCodes come from one `pm list packages`), so each is read once per app version: when an app updates, its new
picture is read and replaces the old one. An older launcher is never asked. The pictures are decoded off the UI thread
and arrive in the mini TV in one dock repaint; any app without one, and every app in Look around without a TV, keeps
its letter tile.

**The glass dock's square icons.** The launcher's icon dock doesn't use those tile pictures: it draws each app's own icon
(`DockIcon.java`), and its provider has no way to hand that out. So for the apps the glass dock shows, and only while it's
on, the app reads the icon from the app's APK on the TV (`lib/core/apk_icon.dart`): `pm path`, `stat` and a few `dd`
reads of the zip's file list, `AndroidManifest.xml`, `resources.arsc` and the icon's own files, never the whole APK and
nothing written or started on the TV. It takes the TV activity's icon, else the app's, at the highest density, and
understands PNG, WebP and JPEG pictures, adaptive icons, layer lists, shapes and vectors. `lib/editor/icon_draw.dart`
draws it by the launcher's rules (both layers of an adaptive icon full bleed; an old-style one trimmed and laid on its
own edge's colour). One app at a time, after Model check's other reads, once per app version, kept beside the tile
pictures (`app-art/<tv id>/icons/`) and so shown before a saved TV answers. The mini TV then chooses as the launcher
does: the theme's own `dock_icons` picture, the icon, or, when the icon is too small to be sharp or can't be read, the
banner laid whole across the square on the colour at its corner; a banner is never cropped. On tv-preview an app takes
0.03 to 0.2 s (Settings, with a 13 MB resource table, 0.6 s). `test/apk_icon_test.dart` has a made-up APK for it.

**The TV's own app names.** Launcher 2.9 also lists the apps Home shows with their labels (`content query` on
`app_labels`: the app's own label in the TV's language, cleaned as a tile name is). The mini TV then shows exactly
those apps, named and ordered as the TV has them (dock apps first, the rest by label). With an older launcher the
labels come from package info, which only has the ones an app gives as plain text, and the rest keep the mini TV's own
names; Look around without a TV always does. `tool/emulator_art_test.dart` checks pictures and labels against an
emulator, and `tool/editor_frames_test.dart` times the editor's frames with letters and with pictures.

## The Dock page

The editor's second page (Dock in the side bar on a computer, the Dock tab of the sheet on a phone) edits the dock
with the launcher's own keys, per theme, and every change shows at once on the mini TV, which moves its focus to the
app being edited:

- **Order, adding and taking out** write `dock_apps`, the list the launcher puts first, in order. Unset, the launcher
  uses its own list; an empty list is an empty dock. The dock has one place per app in a row (`columns`); with
  `fill_dock` (on unless a theme turns it off) free places take the TV's other apps by name, as the mini TV shows. An
  app the TV doesn't have stays in the list and takes no place. On a computer a row is dragged with the mouse (or moved
  with the arrow buttons and the row's accessibility actions); on a phone a row is touched and held, then dragged.
  The launcher drops a reorder made on the TV itself when `dock_apps` changes.
- **Glow colour** writes `app_colors` (`{"package": "#RRGGBB"}`). Without one, the glow comes from the app's picture as
  the launcher takes it (`AppAdapter.vividColor`, ported in `lib/editor/app_colour.dart`): the picture drawn at 12 by
  12, the most saturated pixel that isn't dark, lifted a little; a picture with no real colour gives its average,
  at least 55 % bright. Letter tiles glow in their own colour. When the theme has the glow off (`app_glow`), the page
  says so and offers to turn it on.
- **Lines above the dock** write `dock_taglines` (`{"package": ["line", ...]}`), shown while the app has focus in
  place of its name; blank lines are kept while typing and left out of what is sent.

Put on TV works as for Adjust: the playback check, the backup (Undo everything covers it), then only the files whose
checksum differs, so a dock change sends `config.json` alone, and the log names the keys that changed. The theme check
allows the three keys. `test/dock_test.dart` covers the keys, the colour sampling and what is sent, the screenshots
are `14-editor-dock`, `14b-editor-dock-changed` and `p14-editor-dock`, and `tool/emulator_dock_test.dart` puts a dock
change on an emulator, checks what arrived and that Undo everything leaves the emulator as it was.
`tool/dock_frames_test.dart` times dock edits against Adjust changes on both layouts.

## The glass dock and the Glass theme

The look of the TV this app was made on: the apps as rounded icons on a clear glass bar, Settings and More apps on
frosted tiles at the end of the row, a big tall clock with the date (and the weather, once a place is set) on one
line above it, its digits glass, no buttons at the top and no app name above the dock. Launcher 2.9's own keys
(`lib/core/glass.dart`, from `Config.java`, `AppAdapter.java`, `DockGlass.java` and `MainActivity.java`):

- **Dock page, Glass dock:** `icon_dock` (the icon row, with Settings and More apps after the docked apps) written
  together with `plain_focus` (no dock band and no focus glass, which the panel replaces). Under it: Glass
  (`glass_intensity`, 0 is no panel), Clearness (one slider, 50 to 150, as TV Studio has it: `dock_transparency` up to
  100, then `dock_clear` for the sharp wallpaper mixed into the blur), Blur (`dock_blur`), Shine (`glass_shine`, which
  also glosses every tile), Icon size (`icon_dock_size`, 40 to 100 dp; the panel's corners follow it, there is no
  corner key), In the middle (`dock_align` `center`) and Light sweep (`glass_sweep`). The switch also turns on
  `more_apps` and `library_button`, as on that TV: Home stops after the dock row and every other app waits in the
  More apps grid, whose button goes to the top bar rather than under the dock, where the More apps tile already is.
  Turning the glass dock off brings the buttons at the top back, so Settings stays in reach, and the theme's own
  `more_apps` and `library_button`.
- **Which apps sit before Settings** (`AppAdapter.reload` and `addDockActions`): the TV's apps on the dock's list come
  first, in its order, and the first of them, one per place (Apps per row), sit before Settings and More apps. With
  fewer, the row's other places show the TV's next apps after More apps, as small icons with no tile; every other app
  is in More apps. The Dock page says so under the list, and each app there says "Place N, before Settings" or "In
  More apps". `tool/emulator_many_apps_test.dart` checks this with 24 stand-in apps (`tool/dummy_apps.dart`).
  Without `more_apps` (a theme from elsewhere with the icon dock), the other apps sit in rows below the screen: Down
  scrolls them up while the glass panel stays put, and with `glass_shine` above 0 the top edge of the next row
  shows at the screen's bottom, since the launcher lays its gloss over every tile it binds.
- **Clock page, Glass digits** (`big_clock_glass`, `GlassDigits.java`): the digits filled with a picture as big as
  the screen, the wallpaper blurred by 14 px, moved 12 px right and 10 px down and brightened (saturation 1.25,
  brightness +0.05, gamma 0.76, at half size: TV Studio's `Glass.clockGlass`, within 1/255 on average of its Core
  Image output for Dusk Peaks). The launcher lays it at 85 % inside the digits with white over it: Opacity becomes
  Milkiness (`big_clock_opacity`, a tenth at 30 to nearly solid at 100). Shine (`glass_shine`, the glass dock's too)
  adds a soft light and a bright edge on each stroke's top left and a soft dark one below; the Clock page has it
  under the switch. Off writes an empty `big_clock_glass`, plain digits.
- **Theme page, Adjust:** Buttons at the top (`top_buttons`; it can be turned off only with the glass dock on, whose
  Settings tile stands in for theirs) and App name above the dock (`dock_title`).
- **The glass pictures.** The TV never blurs: the panel shows `glass_strip`, the wallpaper's bottom 34 % blurred, and
  `glass_rim`, the wallpaper bent at the panel's rounded edge; without the strip the launcher draws no panel at all.
  TV Studio makes them on a Mac with Core Image; this app makes them the same way in plain Dart (`GlassPictures`:
  the launcher's centre crop and dim, a Gaussian blur of 24 + 0.76 x glass intensity pixels as three box blurs,
  saturation 1.3, gamma 0.95, the clear mix, half size when it is all blur; the rim's 30 px band pulled out by up to
  34 px nearer the edge), off the UI thread, 0.35 s after the look stops changing, from the wallpaper the TV shows (a
  photo of your own once it is prepared). Put on TV waits for them and sends them as `scene/glass.jpg`,
  `scene/glass-rim.png` and `scene/clock-glass.jpg`. A theme's own pictures stand for its own look until something
  changes them.
- **The glass follows the wallpaper** (`lib/editor/glass_maker.dart`). Each kind of picture has a key: the theme,
  the photo and the exact crop it was prepared for, whether the wallpaper shows, the background, `wallpaper_dim`
  and, for the dock, its keys. A change to any of them makes the pictures again; only pictures made for the key as
  it is at that moment are ever named in config.json or sent. Until they are made, the keys go (no panel, plain
  digits); Put on TV waits for them as its last step before sending, and if they can't be made it stops with "The
  glass couldn't be made for this wallpaper" rather than send glass of another wallpaper or none.
- **The mini TV** draws the panel from those pictures as `DockGlass.bake` does (the strip at the blur's alpha, the
  rim, the tint, the highlight, the gloss and the 1 px edge), the icons where the launcher puts them (`HomeLayout`:
  56 dp icons, centred, `dock_bottom_room` 0 give the icons' bottom at 970 px, as TV Studio measured on the emulator),
  the frosted Settings and More apps tiles, the glow and lift of the tile in focus, and, as on the TV, only the apps on
  the dock's list before Settings, the TV's next apps after More apps, the gloss on every tile with Shine, and the
  glass digits with their edges. With `top_buttons` off it draws no top bar.
- **The big clock's limits** (`lib/editor/clock_room.dart`) keep the clock clear of the top bar only while its
  buttons are shown, and of the line above the dock only while the app's name or a tagline is shown. With both gone
  the clock can take any size and place the launcher allows (in the Glass theme, up to 50 % at 20 % from the top).

**The Glass theme** (`assets/themes/glass/`) is that look with shippable things only: Dusk Peaks' wallpaper (MIT), 6
apps, 56 dp icons, glass 100, clearness 150, no shine, More apps for the rest, the big clock at 32 % of the screen, 20 %
from the top, in Roboto Flex Tall (below), its digits glass at milkiness 55. Its glass pictures are made by `dart run
tool/glass_theme.dart` from its wallpaper and config with the editor's own code; `test/glass_test.dart` checks they are
what that makes. The theme's card carries a small glass bar so it reads apart from Dusk Peaks.

`test/glass_test.dart` covers the placement against TV Studio's numbers, the pictures, the clock's limits, Roboto
Flex Tall's keys, what Put on TV sends, the clock's glass, and the glass following the dim, a photo, its crop and
back to the theme's own, with no stale picture at any step; `test/mini_tv_match_test.dart` sets the mini TV against
the launcher's own screenshots of the Glass theme on tv-preview, as shipped and with Shine 40 (98.2 % of pixels
close, 95.1 % and 95.4 % in the dock); the screenshots are `10e-mini-tv-glass` and `14c-editor-glass-dock`.
`tool/emulator_glass_test.dart` (tv-preview only) puts the Glass theme on through the editor, checks its config,
pictures and font arrived byte for byte and that the launcher logged no glass panel or font it couldn't use, makes
the glass clearer and shinier on the Dock page and checks the pictures made for that arrived, dims the wallpaper
just before Put on TV and checks the dock's and the clock's glass made for the dimmed wallpaper arrived, takes
screenshots, then checks Undo everything brings every theme file back. `tool/emulator_many_apps_test.dart` installs
24 stand-in apps, puts the Glass theme on, takes screenshots of Home, with Shine, after Down and of More apps, then
takes everything off again.

## The Wallpaper page

The editor's third page (Wallpaper in the side bar on a computer, the Wallpaper tab of the sheet on a phone) puts a
photo of the person's own in place of the theme's picture, per theme, and the mini TV shows it at once.

- **Choosing:** Use my own photo opens the file picker on a computer (`file_selector`, starting in Pictures) and
  Android's photo picker on a phone (`ACTION_PICK_IMAGES` where Android has it, else the gallery through
  `ACTION_GET_CONTENT`; no storage permission either way). Files over 80 MB, or over 120 million pixels, are refused
  in words, and so is a file that isn't a picture. The photo is opened upright (its EXIF orientation applied) and kept
  in memory at 3200 pixels across at most; the log has its size in pixels and KB, never its name.
- **Cropping:** a 16:9 frame over the whole photo, dragged to move and pinched (or the mouse wheel) to zoom, up to 4
  times; the arrow keys and + and - do the same, and so do the frame's accessibility actions. While the frame moves,
  the mini TV draws the photo straight from memory; once it settles (350 ms) the photo is prepared for the TV and the
  mini TV shows exactly that picture.
- **Prepared for the TV** (`lib/editor/wallpaper_photo.dart`): the crop drawn at 1920 x 1080 (the launcher decodes the
  wallpaper at screen size into a 16-bit bitmap, and TVs have little memory), encoded as a baseline JPEG at quality 90,
  stepped down to 70 if it would pass 2 MB (the launcher reads up to 8.4 million pixels), off the UI thread. The JPEG
  is made from raw pixels, so it carries no EXIF at all: no location, camera, date or thumbnail. About 120 ms on a Mac
  for a 12-megapixel phone photo. A crop smaller than 1280 pixels across is stretched to fill and the page says it may
  look soft. The theme check now also refuses a wallpaper over the launcher's 8.4 million pixels.
- **Brightness:** Dim the wallpaper writes `wallpaper_dim` (0 to 90 %), which the launcher lays as black over the
  picture as it decodes it; the mini TV and the editor's own background show it too. The page measures the picture
  behind the clock and greeting (the brightest quarter of that area, after the dim) and, when it is very bright, says
  so and offers the dim that makes it readable, in steps of 5. Both shipped themes pass without a dim.
- **No blurred copy is needed.** TV Studio made a pre-blurred `glass_strip` for the launcher's icon dock with glass,
  but the classic dock these themes use (`DockDecoration`) draws its glass as a white tint and never reads one, and
  a theme can't turn the icon dock on. So nothing is blurred, on the phone or on the TV.

Put on TV works as on the other pages: the playback check, the backup, then only what differs, so a photo sends
`wallpaper.jpg` and `config.json`. The backup is made before the first change, with the launcher's theme files when the
launcher was already on the TV, so Undo everything puts the old wallpaper back, checked file by file. Use the theme's
picture (or Reset to the theme) drops the photo. `test/wallpaper_test.dart` covers the crop, orientation, the EXIF
and GPS being gone, size, quality, the bright-clock warning and what is sent; the screenshots are
`15-editor-wallpaper`, `15b-editor-wallpaper-photo`, `15c-editor-wallpaper-dimmed` and `p15-editor-wallpaper`, and
`tool/emulator_wallpaper_test.dart` starts from an emulator with the launcher and a theme of its own, puts a 12
megapixel photo on through the editor, checks what arrived (exactly the JPEG made, 1920 x 1080, no EXIF,
`wallpaper_dim`), then that Undo everything brings the old theme back file for file.

## The Clock page

The editor's fourth page (Clock in the side bar, the Clock tab of the sheet on a phone). Every change shows on the mini
TV at once. The keys are launcher 2.9's own, with its defaults and ranges (`lib/editor/clock_look.dart`, from
`Config.java` and `config.xml`):

- **Style:** Small (at the top left, the default) or Big (`big_clock`: the time large in the middle, behind the dock,
  with the date above it, as `BigClock.java` draws it). The big clock has Size (`big_clock_size`, 15 to 50 % of the
  screen's height, default 34), Position (`big_clock_top`, 5 to 40 %, default 16) and Opacity (`big_clock_opacity`,
  30 to 100 %, default 80; Milkiness with Glass digits, see the glass dock). The small clock has none of these in the
  launcher, so the page says they are for the big clock. The launcher keeps its top bar with the big clock; so does
  the mini TV.
- **Kept clear of the top bar** (while its buttons are shown, see the glass dock): the big clock's date line sits
  6.3 % of the screen above the digits (`BigClock.java`), so at the launcher's default (16 %) a long date runs into
  Inputs, Wi-Fi and Settings.
  `lib/editor/clock_room.dart` works out, with the launcher's own layout numbers, where the top bar is (pill sizes,
  the Wi-Fi pill at its widest, 180 dp, since it shows the network's name; `top_menu`, `library_button` and
  icon-only buttons), how wide the date line can get (the widest weekday and month, and the weather when it is on),
  and how big the digits are in each font. The Size and Position sliders stop there: the part beyond is drawn faint,
  with a mark at the limit, and the mini TV shades the area to keep clear. With Dusk Peaks and Ruska the line reaches
  the bar's side at any size, so Position starts at 27 %; with icon-only buttons the limit is on Size instead.
  Choosing Big moves the clock clear if it has to; a theme whose own values reach the bar shows "The clock reaches
  the top bar" with a button to move it.
- **Greeting and date:** beside the small clock, on or off (`clock_only`). The big clock always has its date line.
- **24-hour time:** the launcher has no key for it: its clocks are Android TextClocks, which follow the TV's own
  setting (`time_12_24`). So the page changes that setting with Put on TV, reads it back, and records how the TV had it
  in the backup (a backup from before this page gets it added once, before the first change). Undo everything puts
  it back, or deletes it when it was never set. Without a TV it only changes the mini TV.
- **Font:** the Fonts page owns every font, the clock's included. The Clock page shows the clock's font in its own
  letters with "Change it on the Fonts page", which opens it. Changing Small or Big keeps the font that shows.

## The Fonts page

The fifth page (Fonts in the side bar, the Fonts tab on a phone). Launcher 2.9 reads four places under `fonts`
(`ThemeFonts.java`), and nothing else: there are no size keys, so the sizes stay the launcher's own, and the greeting
and the pills are never themed. `lib/editor/font_look.dart` has the places, what each draws and in what size:

- **Clock** (`fonts.clock`): the small clock (52 sp, its am/pm 15 sp), the big clock's digits (`big_clock_size`) and
  the screensaver's clock (150 sp).
- **Date and weather** (`fonts.line`): the date beside the small clock (14 sp), the big clock's date line (17 sp)
  and the weather's reading (24 sp).
- **App names** (`fonts.labels`): names on the dock's tiles (14 sp) and under them (13 sp), and the Keep watching,
  watchlist and mood cards.
- **Line above the dock** (`fonts.taglines`): the app's name or its tagline above the dock (48 sp, 30 sp for a
  tagline).

Each place offers the free fonts this app bundles, never another: Outfit (the launcher's own), Inter, Roboto Flex, and
for the clock only, Roboto Flex's clock digits (they have no letters) and **Tall**: Roboto Flex with its width and
weight axes, at its largest optical size (144), where the digits narrow (at its default, 14, the narrowest width takes
only a tenth off them). Its Width (25 to 151) and Weight (100 to 1000) sliders show under it; it starts at width 63,
weight 510, which measures within 2 % of a narrow display face such as SF Pro at width 35, weight 485 in the digits'
width, stroke and colon against their height. The launcher's own Roboto Flex is one fixed instance and `{"bundled":
...}` takes no axes (`ThemeFonts.java`), so Tall goes as the full variable font (`assets/fonts/RobotoFlexVariable.ttf`,
1.7 MB, unchanged from Google Fonts) in the theme's `fonts/` folder as `fonts/roboto_flex.ttf`, with `"axes": {"opsz":
144, "wdth": ..., "wght": ...}`. The others are written as the launcher reads them: Inter and Roboto Flex as
`{"bundled": ...}`; Outfit (at the weight the launcher draws that place) and the clock digits as a file in the theme's
`fonts/` folder, sent from this app's own copy (`assets/fonts/`); nothing at all where the font is the place's default.
A theme with a font of its own keeps it until another is chosen. The mini TV draws every place in its font at the
launcher's exact sizes, and a sample on the page shows each one.

**Use my own font** picks a .ttf or .otf file (Android's document picker, or a file dialog on a computer), checked
before anything else happens (`lib/core/font_file.dart`, plain Dart): at most 32 MB (the launcher's own limit,
`ThemeFonts.MAX_BYTES`), and parsed, not judged by its
name: a real OpenType header and table directory with every table inside the file (the launcher's own check), then
`head`, `maxp` and the character map (formats 4 and 12), which must have A to Z, a to z, 0 to 9 and the colon, as
the launcher draws them. Web fonts (WOFF), collections (.ttc), anything else and damaged files are refused with a
line that says why. The page says "Only use fonts you're allowed to use." An accepted font is named by its content,
`fonts/own-<12 hex>.ttf` or `.otf`, and kept in memory only: it goes into the theme's `fonts/` folder on the TV and
never into the app's files or this repository, and the log gives its size, never its name. A variable font gets a
Weight slider (400 to start), always written as its `wght` axis so the TV and the mini TV draw the same weight. Your
fonts lists each with its size and where it is used; one used nowhere isn't sent, and Remove or Reset drops it.

**After the app restarts** the font isn't in memory any more, but the TV still has it. Put on TV reads the TV's
`config.json` first, and wherever it names a font of the person's own that the TV holds whole (its MD5 starts with
the 12 hex digits in its name) and the person hasn't chosen a font for that place since the restart, it keeps that
place as the TV has it, file and weight: the font is neither sent nor deleted, and the status line says so in one
line ("Your own font already on the TV stays for the clock."). Choosing any font for that place, its weight or
Remove sends that choice instead (`Installer.keepOwnFonts`).

Put on TV, the playback check, the backup and Undo everything are as on the other pages: fonts are theme files, so
they are sent as a delta, checked (the theme check parses own fonts again and refuses one whose content doesn't
match its name), renamed, and put back or removed by Undo file by file. `test/fonts_test.dart` covers the parser
(fake text, HTML, a JPEG, empty, cut short, tables past the end, WOFF, .ttc, over 32 MB, the clock digits, missing
letters or digits all refused), the keys for each place, the own font from picking to what is sent, and the theme
check. The screenshots are `19-editor-fonts`, `19b-editor-fonts-own`, `19c-editor-fonts-refused` and
`p20-editor-fonts`.
`tool/emulator_fonts_test.dart` (tv-preview only) refuses a file that isn't a font, puts Roboto Flex, Inter and a
font of my own at weight 600 on through the editor, checks the config and that the font arrived byte for byte with
no other font file, that the restarted launcher logged no font it couldn't use, takes a screenshot, then checks Undo
everything brings every theme file back.

## The Screensaver page

The sixth page. The screensaver is the launcher's idle fade (`MainActivity`, `Screensaver.java`): after a while
untouched on Home, everything but the background fades and the screensaver shows; any button brings Home back. Unlike
Android's own screensaver it never starts over live TV or an app. On the page:

- **Screensaver** on or off, and **Starts after** 1 to 60 minutes (`idle_fade_minutes`; on starts at 5, or the
  theme's own wait; a longer wait from a theme is kept until the slider moves).
- **What it shows** (`screensaver`): Big clock (`clock`, in the clock's font, else Outfit Light), The wallpaper
  (`wallpaper`), or My own photo (`slideshow`, which shows the pictures in the theme's `screensaver/` folder). The photo
  goes through the Wallpaper page's own pipeline: the same picker, 16:9 crop, 1920 x 1080 JPEG with no EXIF, sent as
  `screensaver/photo.jpg`, per theme, apart from the wallpaper's photo. Choosing another option stops sending it.
- **How dark it gets** (`screensaver_dim`, 0 to 80 %) and **Wake animation** (`wake_animation`: a button brings the
  dock up from below on the launcher's spring, `WakeMotion.java`; the mini TV plays it once when switched).
- **From the remote** (`idle_key`, `idle_key_scancodes`, `idle_key_presses`): a few quick presses of a spare remote
  button show the screensaver, through the launcher's Home key helper. Offered only where the model's profile knows
  such a button (`DeviceProfile.idleButton`): the Xiaomi MiTV-MOOQ3's PatchWall button (scancode 580), which does
  nothing once PatchWall isn't Home. The Mi Box S sends the same scancode for its Apps button, but the helper already
  makes that one Home, so it isn't offered. Elsewhere a short line says the remote has no button this app knows to be
  free; without a TV it says a TV is needed to tell.
- **Preview on TV** shows the TV's screensaver for 10 seconds: only with a TV connected and nothing unsent, and only
  after the playback check (nothing playing, no input showing). It starts the launcher's own idle action
  (`com.gathin.tvhome.action.IDLE_NOW`), counts down on the page, then wakes Home with a key Home ignores (F12), and
  only if the launcher is still in front, so nothing reaches an app opened meanwhile.

While the Screensaver page is open the mini TV shows the screensaver, fading as the launcher does. Put on TV, the
backup and Undo everything work as on the other pages; font and screensaver files are theme files, so they are sent
as a delta, checked and renamed, and put back or removed by Undo file by file. `test/clock_test.dart` covers the keys,
ranges, font encoding, what is sent and the theme check; `test/core_test.dart` the 12 or 24-hour backup, Undo and the
preview's commands; the screenshots are `16-editor-clock`, `16b-editor-clock-big`, `17-editor-screensaver`,
`17b-editor-screensaver-photo`, `p17-editor-clock` and `p18-editor-screensaver`. `tool/emulator_clock_test.dart`
(tv-preview only) puts the clock digits, no greeting, a 24-hour clock and a photo screensaver on through the editor,
checks each on the emulator, previews the screensaver with screenshots, then checks Undo everything brings every
theme file and the time setting back.

## The Weather page

The seventh page. Launcher 2.9's weather (`Weather.java`) asks Open-Meteo, which is free and needs no key: its
geocoding API turns the place's name into a latitude and longitude, then its forecast API gives the temperature and
the weather code, every 30 minutes. So this app has no key to ask for, keep or send. The launcher has one key for it,
`weather_city` (empty means off); it always shows degrees Celsius and has no setting for Fahrenheit or for where the
weather goes, so the page offers neither and says why:

- **Weather** on or off. Off writes `weather_city: ""` (or leaves the key out where the theme had none); on puts back
  the last place, and without one asks for a place first.
- **Place:** a city search box (no GPS, no location from the phone). After a short pause it asks Open-Meteo's
  geocoding with only the typed text, as the launcher will, and lists the answers with region and country
  (`lib/core/weather_places.dart`). Choosing one writes the shortest name the launcher will turn back into that very
  place: `Weather.place` takes the first answer whose region and country contain the words after the first comma,
  so the page writes "Springfield, Oregon, United States", checks it with one more search, and adds the county or
  country code when needed. The log only says a place was chosen, never which.
- **Where it shows** follows the clock: beside the small clock (icon and "24°C"), on the big clock's date line
  ("24° Partly cloudy"), and **On the screensaver** (`screensaver: "clock_weather"`) under the screensaver's clock.
  The mini TV draws a sample (24 °C, partly cloudy) in the launcher's own sizes and icons (`WeatherIcon.java`,
  ported in `lib/editor/weather_look.dart`), with no network call. When the weather lengthens the big clock's line
  enough to reach the top bar, the Clock page's limit moves too and the page offers to move the clock.

Put on TV, the playback check, the backup and Undo everything are the same as on the other pages: `weather_city` is
a config.json key. `test/weather_test.dart` covers the keys, the search and the launcher's pick on recorded
Open-Meteo answers (`test/weather/`), and that nothing but `weather_city` and `screensaver` changes;
`test/clock_room_test.dart` the top bar and the limits. The screenshots are `18-editor-weather`,
`18b-editor-weather-on`, `18c-editor-screensaver-weather`, `18d-editor-weather-big-clock`,
`18e-mini-tv-weather-long-date`, `16c-editor-clock-reaches-bar` and `p19-editor-weather`.
`tool/emulator_weather_test.dart` (tv-preview only) finds a place through Open-Meteo, puts the weather on beside the
small clock, on the big clock and on the screensaver, takes screenshots of each, then checks Undo everything.

One thing in the launcher itself: with the big clock on, a clock screensaver draws its own clock over the big one,
which doesn't fade (`fadingViews`). The mini TV shows it as the TV does, and the editor steers clear of it without
changing the launcher: while the Home clock is big, the Screensaver page greys out Big clock (and the Weather page
its screensaver switch) with the line "Your Home clock is already big; it stays on screen behind the screensaver".
Where both are set already (a theme with both, or Big chosen after the screensaver's clock), the Screensaver, Clock
and Weather pages show that line with Use the wallpaper instead (screenshots `17d-editor-screensaver-two-clocks`
and `17e-editor-screensaver-big-home-clock`).

## The Night light page

The eighth page, laid out as macOS lays out Night Shift: Schedule (Off, Sunset to sunrise, Custom), Turn on until
tomorrow, and Warmth. It belongs to the TV, not the theme: `lib/editor/night_controller.dart` sends each change at once
(`Installer.setNightLight`), and Put on TV has nothing to do with it. It needs launcher 2.12 (2.13 for the preview), which does all the work on
the TV (`NightLight.java`; the schedule in `NightPlan`, the colours in `NightColours`, what is showing in `NightVideo`,
the tint in `NightOverlay`). `lib/core/night_light.dart` is the app's half.

- **Files.** `night_light.json` (the settings) goes through the launcher's provider, which takes it up without a
  restart; `night_light_state.json` is the launcher's answer: its state, and which of the two ways this TV gets.
- **On Xiaomi TVs** with `picture_color_temperature` and the three gains, it switches the colour temperature to User and
  lowers only blue: 600 by default, 500 to 900 of 1024. Only the picture mode that is showing is ever written, and only
  mode 9 (`NightColours.TRIED`), which a real TV uses for Home and ordinary video. Its mode 15 is for HDR
  (`NightColours.HDR`): the TV can be in it some seconds before Android's layers say so, so the mode alone means no
  colours and no tint. In any other mode the colours stay as they are and the tint is used instead, once the mode has held for six seconds and nothing below says to leave the picture alone. The
  tint writes no setting, and it goes before the colours are touched again, so the two are never on together.
- **The originals** are noted before the first write, in the launcher's own file and in the global setting
  `tvsetup_night_light`, which outlives the launcher: one line, `v1|mode:temperature,r,g,b:User's r,g,b:flags|…`. Each
  mode is put back exactly the next time the TV shows it. A crash, a restart or a launcher update carries on from the
  notes. The backup keeps a copy (`night_colours`), brought up to date on every connection.
- **HDR, Dolby Vision, HDMI and Live TV** are left alone: before every write the launcher reads SurfaceFlinger and
  tv_input, and anything it can't make out counts as a reason not to write. Video on a sideband layer (tunnelled) is one
  of those. A bare `SidebandStream` line isn't: Mstar TVs list it on every screen, as something their display chip can
  do.
- **Other TVs,** and those Xiaomi modes, get a tint over the screen (an accessibility overlay that takes no focus or touch), kept between 12 and
  39 %, since a tint lifts black.
- **Turning it on** grants the launcher WRITE_SECURE_SETTINGS and DUMP and turns on `NightLightService`, an accessibility
  service that keeps it alive and may lay the tint. It asks Android for no keys and no events
  (`res/xml/night_light_service.xml`), so no remote button changes. The Home key helper (`HomeKeyService`), which does
  take keys, is neither turned on nor touched for Night light. Undo everything takes back what wasn't there before (`night_grants`).
- **Colours left behind.** On every connection the app reads the notes. If something is owed and the launcher is gone,
  switched off, not running or without that service, twice 10 s apart, it offers to put the colours back
  (`lib/setup/warm_dialog.dart`). It never switches the picture mode: for another mode it asks for Home on the TV.
- **Undo everything** turns Night light off first and waits for the launcher to put the colours back, or does it itself.
  With another mode still warm it stops before anything else, says how to show that mode, and offers to go on anyway.

`test/night_light_test.dart` runs all of that against a fake TV; `test/night_light_screens_test.dart` renders
`39-night-light`, `39b-night-light-on`, `39c-night-light-preview` and `40-still-warm`. On tv-preview only, with `tool/fake_xiaomi.sh` as the
picture service: `tool/emulator_night_light.dart` (the launcher: crash, force stop, update, restart, tint, keys, fades, preview, a picture service that doesn't answer) and
`tool/emulator_night_light_app_test.dart` (the app: launcher removed, switched off or stopped, Undo, and the slider timed). On a real TV
(Xiaomi, Android 11, YouTube): the fade, HDR10 left alone, and every setting back exactly. Not tried on one yet: Dolby
Vision, HDMI, tunnelled video and other apps. Launcher 2.13 on the same TV (2026-12-31): updated from 2.12 with Night light
on, a change by hand there after 2.3 to 2.5 s, User's own gains seen for about 0.1 s before warming, the first preview
after 5.1 s and the next after 2.2 s, the schedule's fade in 58 s, HDR10 left alone, and switched off with colours still
to put back: they were back 12 s after it woke. That TV's own Warm has blue at 816, so a warmth of 816 to 900 changes
nothing there. Its gains follow a change of temperature within about 0.1 s, also at the end, where 2.5 s are waited.

**When the TV doesn't answer (launcher 2.13).** While its picture service is away, as when the TV is going down, the
settings keep what is written but nothing takes it up. Up to 2.12 the launcher could then forget its notes with the
colours still warm. Now a mode is forgotten only once the preset shows its own gains again; until then the note has flag 8
(put back, not seen to arrive), and once the TV answers, "User" is looked at and put back once more. The app counts a mode
with flag 8 as still warm. Left open: a picture service that goes and comes back within about six seconds in the middle
of putting back, with the launcher running on, can't be told from one that is slow.

**How fast (1.2.1, launcher 2.13).** The schedule's start and end take their minute (30 steps, two seconds apart). A
change made in the app takes 1.5 s, in steps every 0.3 s that go by the clock, since asking what is on the screen can
take a slow TV as long as a step. The slider sends 0.3 s after its last movement, and when the launcher already has the
picture in hand (`NightNow.inHand`) the app writes first and reads afterwards. On tv-preview the TV is there about 1.7 s
after the finger stops.

**Preview on TV** (off each time the app starts) writes `preview_at`, the TV's time, with the warmth. The launcher shows
it for 20 s from then and fades back in 1.5 s by itself, whatever becomes of the app; HDR, Dolby Vision, inputs and
anything unclear are left alone as always. Turning the switch on writes `preview_ready`: the picture is only watched, for
ten minutes, so that the six seconds a mode must hold before it is noted are over when the first preview comes. That one
still takes 4 to 5 s, because User's gains are noted first. It needs the same permissions, service and backup as turning
Night light on.

**The flash before the first warming.** User's own gains, often bluer, show from the moment the TV switches to User until
the gains from before are written over them. `NightColours.borrow` looks every 25 ms, notes them once they hold for 0.1 s
and writes the earlier ones back: about 0.15 s on tv-preview, where it was 2.8 s. A gain is only ever written after its
User value was seen, or after the 2.5 s everything waits. Until that time is over the note is marked (flag 4), also for a
launcher that starts again, and a gain that arrives late is noted then (`sure`). Nothing fades before that.

**Still there: a bluer moment at the end.** Putting a mode back writes User's own gains, waits 2.5 s for the TV to keep
them, then switches to the preset. The TV doesn't say when it has kept them, and switching too early could leave User
with the warm gains, so the wait stays until it has been measured on a real TV. It shows after a preview too.

## The Watchlist and Moods pages

The eighth and ninth pages, ported from TV Studio's Watchlist and Moods. Each title stands in the lineup as its poster,
or as its character cut out on a Mac (see Cut-outs below). They are the same on every theme: the list
and its settings are kept in this app's support folder (`watchlist.json`, `watchlist-pictures/`) and laid over the
theme being edited, so the mini TV shows them and Put on TV sends them with the theme.

What launcher 2.9 reads (`Config.java`, `config.xml`; `lib/core/watchlist.dart`), all from the theme's config.json:

- `watchlist` (false), `watchlist_heading`, `watchlist_items` (at most 140, up to 7 a page; this app puts 6): each
  title's `key`, `title`, `image` (its poster), `scene` (the darkened black-and-white backdrop behind), `page`, `row`
  (0 back, 1 front), `x`, `bottom`, `height`, and how OK opens it: `package`, `uri`, `component`, `flags`, `extras`,
  `app`. Down from the bottom row of apps goes to it.
- `watchlist_remove` (false), `watchlist_remove_hold` (1 to 30 s, 5): holding OK takes a title off on the TV, which
  lists it in `watchlist_removed.json`; the next Put on TV says so before it writes anything, Reload takes them off the
  list here, and the Put on TV after that clears the file.
- `mood_deck` (false, needs the watchlist), `mood_deck_heading`, `mood_deck_titles` (at most 200), `mood_deck_moods`
  (at most 12, each a name, a colour and its titles' keys): a card per mood under the watchlist; OK spins a reel of the
  card's posters and opens one at random.
- `mood_posters` (false) and `mood_posters_heading`: OK on a card opens a row of its posters instead;
  `mood_surprise_reel` (true): what "Surprise me" on that row does; `mood_watched` (false): "I've watched it" by
  holding OK, recorded in `watchlist_removed.json` like a removal.
- `keep_watching` (false), `keep_watching_heading`: Android TV's Watch Next row above the dock. It needs no TMDB and
  no key, so it's on the Watchlist page even without one.

**TMDB and the key.** Only this app talks to TMDB; the launcher never does (it has no key setting and makes no network
call for any of this, so a network that blocks TMDB changes nothing on the TV). Each person brings their own key, a
v3 API key or a Read Access Token from a free TMDB account (`lib/core/tmdb.dart`). It's kept in the OS's secret store
(Keychain, Credential Manager, Android Keystore) under `tmdb-key`, shown only masked (its last four characters), sent
only to TMDB from this device, and never written to the TV, a file, the log or a screenshot. Without a key, and with
no lists from the TV, the watchlist and the cards are off and the page says what a key is and where to get one. **Check key** makes one call
and tells a wrong key (TMDB answers 401) from TMDB being out of reach: no answer, or an ISP's block page instead of
TMDB's JSON, on both `api.themoviedb.org` and `api.tmdb.org`. Some Indian ISPs block TMDB; the message suggests
another network or Private DNS on this device.

**Import my TMDB watchlist** brings in the films and shows on the person's own TMDB watchlist, read only, through
TMDB's v4 sign-in: the app asks TMDB for a request token (signed with the person's Read Access Token: TMDB doesn't
take a v3 API key for this, and the page says so), opens `themoviedb.org/auth/access` in the person's own browser,
where they sign in to TMDB if asked and press Approve, and swaps the approved token for their access token. Their
password only ever goes to TMDB's website, never through this app. While it waits the app asks TMDB every 4 seconds
(and as soon as it comes back to the front) whether the token is approved, for the 15 minutes TMDB keeps one; I've
approved it asks at once, Open again and Copy link help when the browser is elsewhere. The access token and the account
id are kept in the secret store under `tmdb-user`, next to the key, and never go to the log, a file, the screen or the
TV; the username isn't even asked for. With them the app reads `/4/account/<id>/movie/watchlist` and `/tv/watchlist`,
every page, oldest first, and never writes to TMDB. Titles already on the list keep their places (the person may have
ordered them); the new ones go at the end, films and shows in turn, each once, up to the TV's 140; the page says how many
were added, how many were already there and how many didn't fit, and the log has only those counts. Import again does
the same, so nothing is doubled. **Sign out of TMDB** forgets the sign-in here and ends it on TMDB too
(`DELETE /4/auth/access_token`); one TMDB no longer accepts is forgotten and the page says to sign in again. TMDB's
website is blocked by some Indian ISPs (JioFiber among them), like its API: as the sign-in starts the app checks
whether `www.themoviedb.org` answers on this network, and when it doesn't it says so and suggests mobile data (or a
phone's hotspot on a computer) or Private DNS (or 1.1.1.1 / 8.8.8.8 on a computer); the same advice stays under the
waiting line in case the browser's network differs. Opening the page uses Android's browser intent, `NSWorkspace` on a
Mac and `url.dll` on Windows, for https pages on `www.themoviedb.org` only (`lib/platform/open_link.dart`).
`test/tmdb_import_test.dart` covers the sign-in, the pages, the merge, the secret store, Sign out and a blocked site with
a fake TMDB (`test/support/tmdb_account.dart`); the screenshots are `20c-editor-watchlist-tmdb-approve`,
`20d-editor-watchlist-tmdb-imported`, `p21b-editor-watchlist-tmdb-approve` and `p21c-editor-watchlist-tmdb-imported`.

**The page.** Search sends only the words typed; each result can be added. A title's app is where TMDB's watch
providers (JustWatch's data, for this device's country) say it streams, if the TV has that app, else YouTube's search;
OK on the TV opens the app at a search for the title (TV Studio's links, Netflix with its fresh-task flags). Titles
are reordered by dragging (touch and hold on a phone) or with the arrows on the open title, which also offers its app
and its moods (from its TMDB genres until changed by hand). TMDB's poster (w342) and backdrop (w1280) are made into
the TV's pictures once, off the UI thread: a 300 x 450 poster and a 1280 x 720 scene. A title whose pictures couldn't
be fetched isn't sent until they are (Try again). The Moods page turns on the cards and their options, and each mood's
card on or off with how many titles it has.

**Cut-outs.** On a Mac with macOS 14 or newer an open title offers **Cut out the character**. It's TV Studio's own way
of doing it (`Cutout.swift` and `WLLayout` there), so what lands on the TV is the same:

- *Pictures* (`TmdbClient.cutOutPictures`): the title's posters without words, then its backdrops, then its English
  posters, best voted first, and the lead's portrait to recognise them by. They're looked at on this Mac and never kept.
- *Vision* (`macos/Runner/CutOut.swift`, behind the channel `tvsetup/cutout` in `CutOutChannel.swift`, on a queue of its
  own): people and faces are found, `VNGenerateForegroundInstanceMaskRequest` masks the figure, and the best are ranked
  and shown as previews, up to eight. When no picture has a person, the biggest subject in the foreground is offered
  instead (animals and cartoons; TV Studio doesn't do this). Nothing found: the page says so and the poster stays.
- *Placing* (`lib/core/cut_out.dart`): TV Studio's sizes from the face, its rows and its cut at the screen's edge.
  `test/cut_out_test.dart` holds numbers made by TV Studio's own code. The figure moves with the sliders or by dragging it
  on the mini TV. Size is this app's addition: 100% is TV Studio's size, 50 to 160% scales it from the top of the face.
- *What's sent*: `image` `watchlist/KEY.png` (clear background, at its exact size on a 1080-line screen), `glow`
  `watchlist/KEY-glow.png`, `scene` `watchlist/KEY-bg.jpg` (1280 x 720), `color`, `row`, `x`, `bottom`, `height` and
  `head`. A title on the mood cards also keeps its poster and poster scene there. The figure is made for the TV when a
  move has settled, or at Put on TV; if it can't be made nothing is sent.

A title that's a poster on the TV, or one of TV Studio's cut-outs, can be cut out again: its place in the list, its row,
its link and any key this app doesn't know stay. **Back to the poster** (or to the TV's cut-out) undoes it. The cut-out
stays adjustable on the Mac that made it until another device changes the TV's list; from then on it's the TV's, kept
word for word, and has to be cut out again to change. Phones, Windows and older Macs show one line about it and treat a
cut-out like TV Studio's: its files and keys stay as they are, and only `x` changes when its page has more or fewer
titles. That holds for 1.0.4 and newer; 1.0.3 and older never read the TV's list and replace it.

**The mini TV** shows the launcher's own watchlist and mood deck on these pages (`lib/editor/mini_tv_shelf.dart`,
from `WatchlistView` and `MoodDeckView`): the selected title's scene, the posters grey and dimmed unless selected,
the shade, the heading, the title and its app; the deck's glow, the cards peeking behind, the fanned posters, the name
and count, and the keys.

Put on TV, the playback check, the backup and Undo everything are the same as on the other pages; the posters and
scenes go first and config.json last. `test/watchlist_test.dart` covers the key, Check key's answers, the keys and the
lineup, the cards, the pictures, the page's state, the draft and the removals, with a fake TMDB and placeholder
pictures drawn in code (`test/support/posters.dart`): no real TMDB image is in the repository. The screenshots are
`20-editor-watchlist-no-key`, `20b-editor-watchlist`, `21-editor-moods`, `22-credits`, `24-privacy`, `p24-privacy`, `p21-editor-watchlist` and
`p22-editor-moods`. `tool/emulator_watchlist_test.dart` (tv-preview only, the same fake TMDB and placeholders) puts
the watchlist and the cards on the TV, checks the key isn't there, opens both with the remote, takes a title off "on
the TV", and checks Undo everything. Cut-outs are covered by `test/cut_out_test.dart` with a stand-in for Vision that draws
plain figures (`test/support/cutter.dart`), the screenshot `20e-editor-watchlist-cut-out`, and
`tool/emulator_cut_out_test.dart` (tv-preview only): Put on TV is refused while something plays, the cut-outs go on, a
phone's edit leaves them alone, and Undo everything brings the theme back. The Swift side runs only on a Mac, so no test
covers Vision itself.

## TV Monitor

**TV Monitor** sits under the TV's name in the side bar on a computer, and in More on a phone. It shows what the
connected TV is doing now. It's a port of TV Studio's TV Monitor, cut down to what any Android TV from Android 9 gives
without root, and kept light on the TV. `lib/core/tv_monitor.dart` has the reads and the rules,
`lib/editor/monitor_controller.dart` the polling and actions, and `lib/editor/monitor_page.dart` the page.

- **What it shows:** the app on screen (its name only), whether anything is playing, paused or on an input, and memory
  used and free. Free memory is summed from its parts, since one Xiaomi kernel reports 162 GB available. It also
  shows the apps using the most memory, how busy the TV is, how long it has been on, its temperature where a sensor
  can be read, storage free, the Wi-Fi signal (the number only, never the network's name) or a network cable,
  download and upload speed, the model, the Android version and the launcher's version.
- **Light on the TV:** one shell command every 3 seconds, filtered on the TV so only a few lines come back. The
  playback check runs every 6 s, app memory, storage and Wi-Fi every 15 s, the temperature every minute, and the
  installed apps, Home and the cache probe once. On tv-preview a reading takes 36 ms on average and is about 4 KB.
  Nothing is read before the last answer is in, and every action waits its turn on the same connection.
- **Only while it's looked at:** readings start when the page opens and stop when it closes, when the app leaves the
  front (any lifecycle state but resumed), and while Put on TV or Undo everything runs. A lost connection says so,
  asks the editor to reconnect, and tries again after 15 s.
- **What a TV doesn't give:** a read that comes back empty twice is hidden. The page shows one line in its place
  ("This TV doesn't share its Wi-Fi signal.") and the read isn't asked for again while the page is open. The
  temperature gets one try.
- **Three actions, each behind a confirm:**
  - **Stop** (`am force-stop`) and **Clear cache** are only for apps the person installed (`pm list packages -3`).
    They are never for a system app, Android's, Google's, Xiaomi's, Sony's or the boards' parts (`MonitorActions.core`
    and `corePrefixes`) or a launcher of this app's family, and only for a name that is a plain package name.
  - **Clear cache** uses `pm clear --cache-only` from Android 14, and only when the TV's own `pm` help lists that
    option: an older `pm` would ignore the option and clear the whole app. Elsewhere it empties the cache folder the
    app keeps in shared storage, the only part of the cache reachable without root. Where neither works, the buttons
    are hidden with a line saying so.
  - **Restart Home** is only for this app's launcher, only while it is Home and in front. It uses the installer's
    restart, which turns the Home key helper back on.
  - Each action reads the playback check again right before it runs. It does nothing while anything is playing,
    paused, on an input or Live TV, or when the TV doesn't say; the buttons are held meanwhile.
- **The TV's screen:** only when Show the TV's screen is tapped. `screencap -p` runs once, the picture is decoded in
  memory at no more than 1280 pixels across, shown in a dialog and let go when the dialog closes. It is never saved,
  never put in Flutter's image cache and never logged. Protected video shows black.
- **The log:** counts and timings only. It records opening and closing (readings, failures, average and slowest
  times, size), pausing, the rows a TV doesn't give, and each action's result in time and MB. It never records an
  app's name, what's on screen or the screen itself.

`test/monitor_test.dart` covers the reads, the parsing, the rules and the controller against a pretend TV
(`test/support/monitor_tv.dart`):
- polling only while open and in front, and waiting during Put on TV
- a lost link
- hidden rows
- every action refused when something plays, is paused, is on an input or the TV doesn't say what's in front, even
  when it started after the last reading
- `--cache-only` only from Android 14
- the screen read only when asked and written nowhere
- a log with no app's name in it

The screenshots are `23-tv-monitor`, `23b-tv-monitor-confirm-stop`, `23c-tv-monitor-playing`,
`23d-tv-monitor-screen`, `p23-tv-monitor` and `p23b-tv-monitor-rows-hidden`. `tool/emulator_monitor_test.dart`
(tv-preview only) runs the controller over a real link. It reads, checks nothing is read in the background, stops an
installed app, clears a throwaway file from its cache, reads the screen once and checks the log.

## The Android app

The same app, built for Android 8 and later (`io.github.sanskar_singh111.tvsetup`, `android/`).

- **Phone layout** (short side under 600 dp; `lib/ui/form_factor.dart`): each setup card fills the screen under a slim
  step bar (`lib/setup/step_bar.dart`), and buttons sit side by side when they fit, else stacked full width with the
  main one at the bottom (`lib/ui/row_or_stack.dart`). The editor (`lib/editor/editor_phone.dart`) has the TV's status
  badge and the round three-dots button on top, then the mini TV with the line saying what's on the TV right under it,
  the theme picks, and Adjust as a glass sheet that rises to just under that line. Where a small phone has no room for
  the line above the open sheet, it fades out as the sheet comes up, and a Put on TV that fails brings the sheet down
  so its reason is seen. The sheet's header shows the theme's name (", changed" once edited) with Put on TV on its right,
  so it's in reach whether the sheet is open or not, or a quiet "Up to date" when nothing here differs from the TV; until
  a saved TV has been read the button is there, disabled, since nothing is known yet. Under them are the nine pages'
  names, in two rows (Adjust, Dock, Wallpaper, Clock, Fonts; then Screensaver, Weather, Watchlist, Moods), so any page is one
  tap away with nothing to scroll sideways; on the narrowest phones, or with large text, every name shrinks by the same
  amount rather than wrap. Closed, the sheet shows its header above Android's navigation bar (three buttons or the gesture
  handle) and its glass runs on underneath; its controls are painted only once it moves. Phones stay upright. Tablets
  get the desktop layout.
- **The status badge** (`TvStatusBadge`, `lib/editor/saved_tv_ui.dart`, on the desktop too): the TV's name on dark glass
  with a dot, green when connected, amber while connecting, looking for it, waiting for Allow or when the TV has changed,
  grey when it isn't connected. It's a status, not a button: no pressed look. A tap says what the TV needs, or goes to
  Your TVs. Screen readers get the status in words. It and the three-dots button (`AppButton.dots`) share one piece of
  glass (`GlassChip`), the badge with an edge and the button without; they are the only fully round shapes.
- **Back in the editor** never closes the app (`lib/editor/editor_back.dart`): it closes the sheet if it is open, then
  goes back to the Theme page, and on the Theme page asks "Leave the editor?". Leave goes back to where the editor was
  opened from; the question says whether changes not yet on the TV would be lost.
- **Network:** mDNS holds a multicast lock while it looks (and no `reusePort`, which Android's Dart refuses), and the
  sweep skips the phone's own addresses. INTERNET, ACCESS_NETWORK_STATE, ACCESS_WIFI_STATE and
  CHANGE_WIFI_MULTICAST_STATE cover Android 8 to 16. ACCESS_LOCAL_NETWORK is declared for Android 17, and asked for at
  run time only once the app targets API 37 (Android's guidance; it targets 36 now, where INTERNET still covers it).
- **Going to the background:** setup, Put on TV and Undo everything run under a foreground service (type
  connectedDevice, a quiet "Setting up your TV" notification) with a partial wake lock, and the screen stays on while
  the app is in front. The app never asks for the notification permission: on Android 13+ the service runs without
  it and only the notification is hidden, so asking in the middle of setup would be a question that changes nothing.
  It can be turned on in Android's settings for the app. The Flutter engine belongs to the app, not the activity, so
  closing it from Recents doesn't stop the work either. Back in front after Done or in the editor, a link the phone dropped is opened again quietly. No
  Wi-Fi lock: since Android 9 Wi-Fi stays connected during sleep, and on Android 15 any Wi-Fi lock is a low-latency
  lock, which on the emulator stalled the open connection to the TV.
- **Look:** the Night Wave stands still in battery saver, below 20 % battery when not charging, and always on a phone
  with Android's low-RAM flag, under 3 GB of memory or four cores or fewer (logged as "night wave: still image, ...").
  Otherwise it moves at 30 updates a second from a timer, not a ticker (a ticker asks for a frame on every refresh, 120
  a second on a 120 Hz phone), and every part of it, the thin lines too, is a pre-drawn half-resolution picture, so a
  frame only moves and fades pictures and strokes no path. (Merging the layers into one picture per update was tried:
  slower, as that is an extra offscreen pass each time.) The editor's glass paints a pre-blurred copy of the wallpaper
  (`lib/editor/wallpaper_glass.dart`), one per theme while the screen size stays, instead of blurring live, and the
  wallpaper's dim is laid into the picture as it's drawn instead of a full-screen layer of black.
- **Nothing is backed up or moved to a new phone** (`allowBackup` off, `data_extraction_rules.xml`): the Keystore key
  can't move, so a copied secret would be useless.
- **Export log** goes through Android's Save dialog.

**Measured on a real phone** (iQOO Neo 7: Dimensity 8100, Mali-G610, 1080 x 2400, 120 Hz; 16 Nov), with the profiling
build below. Flutter draws with Impeller on **OpenGL ES** there, not Vulkan: the engine blocks Vulkan on Mali drivers
older than 25.1, and this one is r38p1. On that path a frame that draws nothing already costs 3 to 7.5 ms of raster
time (more as the phone warms up), so everything is measured against that floor.

- **Find TV:** 9.2 ms raster on average at first. The Night Wave itself was only about 0.6 ms of it; the step bar's
  blurred text shadows cost about 2 ms (a blur pass each, every frame) and the glass cards' rounded clips about 1 ms
  (a stencil pass each). The bar now has no shadow on phones (it sits on the wave's near-black top), and glass paints
  its blurred copy as one rounded rectangle through an image shader, with no clip. After: 6.0 to 6.8 ms on average,
  so the moving Night Wave stays (the still background with a glow pulse was the fallback above about 8 ms).
- **Editor:** 60 Hz at rest and 120 Hz while a finger is down and for a second after. It asks for a display mode,
  not just a refresh rate: on this phone Android 16 ignores the window's preferred refresh rate
  (`dumpsys display`: `mIgnorePreferredRefreshRate: true`) and, left alone, keeps the app at 60 Hz. It draws no
  frames at rest. Redrawn on purpose, a frame costs 18 to 21 ms there, and the mini TV is the largest part (6 to 8 ms;
  its dock about 4 ms): with Impeller every layer is drawn again on every frame, RepaintBoundary or not. So while a
  finger is down the mini TV is drawn from a still picture of itself (`lib/ui/still_picture.dart`), taken at rest
  once it has held still for 0.3 s and dropped the moment anything on it changes; a slider that changes the mini TV
  shows it live. At rest it's drawn live, so it's sharp wherever it stops. (Snapshotting the whole page the moment
  the sheet moved was tried before and was worse: the first frame of every motion paid for the picture.)
- **The sheet's page picker** (9 Dec): the old row of nine names scrolled sideways under a fade mask. Same actions,
  before | after, frame time in ms (the longer of build and raster), average / p95 / frames over 8 ms:

  | | before | after |
  |---|---|---|
  | switching pages (20 taps) | 10.0 to 10.2 / 14.4 / 90 to 95 % | 5.1 to 5.2 / 8.4 to 21.9 / 5 to 10 % |
  | scrolling a page | 8.7 to 12.4 / 17.4 to 18.8 / 29 to 61 % | 3.9 to 4.0 / 4.9 to 5.1 / 0 to 1 % |
  | dragging the sheet | 9.3 to 10.0 / 17.8 to 18.3 / 33 to 39 % | 3.0 to 3.3 / 4.1 to 4.3 / 0 to 1 % |
  | swiping the row of names | 14.0 to 15.2 / 20.5 / 75 to 86 % | (no row to swipe) |

  Two sessions of each on the phone (a third of the after build gave the same). A page switch is a single frame: its
  build time fell from about 9 ms to 3.7 to 5.1 ms (the part above the sheet is no longer rebuilt when only the page
  changes; p95 of 20 frames is close to their worst one). For moving things, most of the gain is the 120 Hz rate:
  with frames coming twice as often the GPU runs faster. The still mini TV adds the rest: with it turned off
  (`TVSETUP_NO_STILL=true`), scrolling measured 5.0 / 6.1 ms and dragging the sheet 4.6 / 7.8 ms.

**Profiling on a phone:** `flutter build apk --profile --target-platform android-arm64 --dart-define=TVSETUP_PROFILE=true`
installs as `io.github.sanskar_singh111.tvsetup.profile`, next to the release app. It keeps the screen on, forces 30
frames a second, turns parts of the screen off one after another on Find TV and in the editor
(`lib/ui/profile_knobs.dart`), and prints each variant's frame times to logcat (`adb logcat -s flutter:I | grep
PROFILE`). Without the define all of it is compiled out.

Add `--dart-define=TVSETUP_TOUCH=true` for a touch recording instead: no variants and no forced frames, the editor
prints every real frame's build and raster time with what was happening (`switch`, `sheet`, `touch`, `idle`) while
you, or `adb shell input`, use it. Where macOS won't run the profile build's `gen_snapshot` (Gatekeeper blocked it on
9 Dec), a release build measures the same: `TVSETUP_ANDROID_ID_SUFFIX=.measure flutter build apk --release
--target-platform android-arm64 --dart-define=TVSETUP_PROFILE=true --dart-define=TVSETUP_TOUCH=true` installs as
`io.github.sanskar_singh111.tvsetup.measure`, signed with the debug key, never in the real app's place. Keep adb to
the phone's USB serial (`adb -s`) with `ADB_MDNS_AUTO_CONNECT` off, so it can't reach a TV on the same Wi-Fi.

### Building and signing

```bash
flutter build apk --debug                        # signed with the debug key
tool/build_android_release.sh                    # signed with the phone app's release key, one APK per CPU type
tool/android_icons.sh                            # the launcher icon, from lib/ui/app_icon.dart
```

Releases ship as two APKs instead of one with every CPU type in it (about 56 MB): `app-arm64-v8a-release.apk` for
nearly every phone, and `app-armeabi-v7a-release.apk` for old 32-bit ones.

The phone app has its own release key, never the launcher's: `~/.tvsetup-android-signing/tvsetup-android-release.p12`
(PKCS12, alias `tvsetup-android`, RSA 4096, valid to 2056), its password in the login Keychain (service
`tvsetup-android-release-keystore`, account `tvsetup`). Losing it means the app can never be updated in place, so back
up the file and the password together, somewhere apart from this Mac. Add `--dart-define=ADB_TRACE=true` to any build
to log one line per ADB message (never payloads).

### Testing on the emulators

The phone emulator (`phone-test`, Pixel 6a, Android 15) reaches tv-preview at `10.0.2.2:5561`. Start tv-preview first
with no adb server running and the phone on port 5556, and drive the phone through the app's own ADB client
(`work/phone.dart`, not committed) rather than the adb server, which finds tv-preview through the emulator's discovery
files and leaves an Allow prompt on it. For tv-preview to trust the app, its key (CleanYourTV's) is placed as the old
plain `adb-key.json`, which the app then moves into the Keystore: that's the migration test too. Use the emulator's
Ethernet (`svc wifi disable`): its emulated Wi-Fi dropped connections that were quiet for about 20 s, and after the
Wi-Fi locks it lost packets until a cold boot.

## Layout

```
lib/
  core/      talks to the TV; plain Dart, no Flutter (adb/, discovery, device profile, playback guard, installer, themes,
             the font file check, the place search for the weather, the TMDB client and the watchlist's keys, TV Monitor's
             reads and rules, the unfinished-setup note, and the interfaces the Android app fills in:
             host_services.dart)
  setup/     the six setup steps and their controller
  editor/    the editor screen, its Theme, Dock, Wallpaper, Clock, Fonts, Screensaver, Weather, Night light, Watchlist
             and Moods pages, TV Monitor, the credits, Privacy, the photo preparation, the room the big clock has under the top bar, and the mini TV
  ui/        the design system: tokens, motion, glass, buttons, backdrop, dialog, dotted path, form factor
  platform/  the OS around the app: power, frame times, Save dialog, photo and font pickers, and Android (android.dart)
android/     the Android app: MainActivity (the engine outlives it), TvSetupPlugin, SetupWorkService, SecretBox
assets/
  credits/   TMDB's logo, as TMDB serves it
  themes/    the three shipped themes (manifest.json, config.json, wallpaper.jpg, Glass's scene/)
  launcher/  launcher.json; the APK itself comes from tool/fetch_launcher.sh and isn't committed
tool/        fetch_launcher.sh, emulator_run.dart (the whole setup and Undo against an emulator)
test/        core tests, and screenshots of every step in test/goldens/
```

## Build and test

```bash
tool/fetch_launcher.sh            # copies the launcher build from ../cleanyourtv
flutter test                      # core tests and step screenshots
flutter run -d macos              # needs Xcode; Windows needs Visual Studio with C++
```

Against an emulator, never a real TV:

```bash
dart run tool/emulator_run.dart 127.0.0.1 5561 work/emu-keys [--pem <adb key the emulator trusts>] [--keep]
```

## Cloud builds

`.github/workflows/ci.yml` runs format, analyzer and tests on Linux for every push to `main` and every pull request
(`pull_request`, so a fork's code gets a read-only token and no secrets), then builds the Android
APKs on Linux, split per CPU type (artifact `TV-Setup-android-unsigned`, arm64 and armv7, kept 14 days). They are
unsigned, for checking only: no signing key or password is ever put in GitHub, and releases are signed on the Mac. Run by hand (Actions > CI > Run workflow), it also builds an unsigned
macOS app (ad hoc signed, as Flutter's template does) and a Windows app, each kept as a build artifact for 14 days. The
macOS job also renders every screen and runs the real Keychain test; the Windows job runs the real Credential Manager
test. The launcher APK is fetched from a release of this repository when the `LAUNCHER_RELEASE_TAG` and
`LAUNCHER_APK_SHA256` repository variables are set, and its SHA-256 is checked.

A new launcher gets its own pre-release first (`launcher-2.13`, with the signed APK as `launcher.apk`), and the two
variables are pointed at it, so CI builds the Mac and Windows apps with it inside. Never change an app after it was
built: that breaks the Mac app's signature.

## The launcher

The launcher is the CleanYourTV fork built with its own app ID, `io.github.sanskar_singh111.tvhome`, and signed with
the release key: `tool/build_launcher.sh` builds and signs it (the key's password comes from the Keychain and is
never stored), and `tool/fetch_launcher.sh work/launcher-build/tvhome-release.apk` puts it in `assets/launcher/`.
A TV that already has CleanYourTV's launcher (`com.gathin.tvhome`) keeps it: it's never switched off or removed, the
new launcher becomes Home in its place, setup can copy its theme across, and Undo everything makes it Home again.

