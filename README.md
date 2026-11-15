# TV Setup

A Windows, macOS and Android app that sets up a calm Home screen on an Android TV over the home network: it finds the TV,
installs the launcher, makes it Home, applies a theme, and can put everything back with Undo everything.

Phase 1 is in progress and Phase 2, the Android phone app, has started. The setup flow works end to end against the
Android TV emulator from the desktop and from an Android phone emulator, and the editor has its live mini TV; the rest
of the editor and packaging are still to come.

## How it talks to the TV

One pure-Dart ADB client on every platform, a patched copy of [flutter_adb](https://pub.dev/packages/flutter_adb) in
`third_party/flutter_adb` (what changed is in its `LOCAL-CHANGES.md`). No `adb` binary is bundled.

- **One connection, kept open.** The TV shows one "Allow USB debugging?" question at a time, so the app makes a single
  attempt and keeps it open for three minutes while the person presses Allow.
- **Nothing while something plays.** Right before every change the app checks what's in front, whether any media
  session is playing or paused, and whether an input or Live TV is showing. If the TV doesn't say, it waits.
- **Backup first, first record wins.** How the TV was is saved on this computer and on the TV
  (`/data/local/tmp/tvsetup-backup.json`) before the first change, and never overwritten by a retry.
- **Home is checked.** The launcher must start on its own before it becomes Home, Home must resolve to it before the
  stock Home is switched off (never removed), and at the end the app presses Home and looks at what opened.
- **Themes are sent as a delta.** Only files whose checksum differs from the TV's copy are sent.
- **Asks before replacing a theme of your own.** If the launcher already holds pictures that aren't ours, the first
  theme apply (in setup or the editor) asks once per TV: keep the current theme (the default) or replace it. The
  answer is remembered, and the editor can open the backup folder.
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
- **A count is whole or not used.** Every folder listing ends with the TV's own file count (`@end N`); one without
  that end, or with fewer checksums than the count, is never taken as the folder. A command whose connection went
  before its answer was complete fails (`LinkDropped`) instead of returning the part that arrived. When the link drops
  while Continue counts what is on the TV, or during the backup, the app reconnects (the key is trusted by then) and
  starts that count, or the backup, again from the beginning, up to three times; then it says so and stays put.
  Continue, Connect and Make these changes each run once at a time, so tapping again while one runs does nothing, and
  going Back stops a count without moving on (`test/link_drop_test.dart`). Found on a real phone: each extra tap on
  Continue used to start a count, and when the link closed each one entered Review changes with a partial count.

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

**The TV's own app names.** Launcher 2.9 also lists the apps Home shows with their labels (`content query` on
`app_labels`: the app's own label in the TV's language, cleaned as a tile name is). The mini TV then shows exactly
those apps, named and ordered as the TV has them (dock apps first, the rest by label). With an older launcher the
labels come from package info, which only has the ones an app gives as plain text, and the rest keep the mini TV's own
names; Look around without a TV always does. `tool/emulator_art_test.dart` checks pictures and labels against an
emulator, and `tool/editor_frames_test.dart` times the editor's frames with letters and with pictures.

## The Android app

The same app, built for Android 8 and later (`io.github.sanskar_singh111.tvsetup`, `android/`).

- **Phone layout** (short side under 600 dp; `lib/ui/form_factor.dart`): each setup card fills the screen under a slim
  step bar (`lib/setup/step_bar.dart`), and buttons sit side by side when they fit, else stacked full width with the
  main one at the bottom (`lib/ui/row_or_stack.dart`). The editor (`lib/editor/editor_phone.dart`) has the TV's name and
  a More button on top, then the mini TV, theme picks and Put on TV, and Adjust as a glass sheet that rises to just
  under the mini TV. Closed, the sheet shows its header above Android's navigation bar (three buttons or the gesture
  handle) and its glass runs on underneath; its controls are painted only once it moves. Phones stay upright. Tablets
  get the desktop layout.
- **Network:** mDNS holds a multicast lock while it looks (and no `reusePort`, which Android's Dart refuses), and the
  sweep skips the phone's own addresses. INTERNET, ACCESS_NETWORK_STATE, ACCESS_WIFI_STATE and
  CHANGE_WIFI_MULTICAST_STATE cover Android 8 to 16. ACCESS_LOCAL_NETWORK is declared for Android 17, and asked for at
  run time only once the app targets API 37 (Android's guidance; it targets 36 now, where INTERNET still covers it).
- **Going to the background:** setup, Put on TV and Undo everything run under a foreground service (type
  connectedDevice, a quiet "Setting up your TV" notification) with a partial wake lock, and the screen stays on while
  the app is in front. The Flutter engine belongs to the app, not the activity, so closing it from Recents doesn't stop
  the work either. Back in front after Done or in the editor, a link the phone dropped is opened again quietly. No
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

The first real phone (iQOO Neo 7, 120 Hz, 15 Nov) logged the Night Wave at about 12 ms raster on average (p95 17 ms)
and the editor at 10 to 12 ms, before the changes above. After them, the same timed script (Find TV
for 60 s, then the editor switching themes for 60 s, then dragging the sheet for 60 s) was run on the old and new
profile builds back to back on a Pixel 6a-sized emulator (Android 15), with tv-preview running beside it. The emulator
draws through the Mac's GPU, so the numbers compare the builds; they are not the phone's:

| 30 s window | before | after |
| --- | --- | --- |
| Find TV (Night Wave) | 51 frames/s, raster avg 18.5 ms, p95 27.7 ms, 93 % over 8 ms | 33 frames/s, avg 1.8 ms, p95 2.5 ms, none over 8 ms |
| Editor, switching themes | avg 7.6 ms, p95 17.8 ms, 167 frames over 8 ms | avg 4.1 ms, p95 6.9 ms, 5 over 8 ms |
| Editor, dragging Adjust | avg 4.7 ms, p95 6.7 ms | avg 4.1 ms, p95 6.4 ms |

Opening the editor still costs a few slow frames (one about 44 ms, then about 16 ms for its 260 ms fade) while its
pictures are drawn for the first time.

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
             the unfinished-setup note, and the interfaces the Android app fills in: host_services.dart)
  setup/     the six setup steps and their controller
  editor/    the editor screen and the mini TV
  ui/        the design system: tokens, motion, glass, buttons, backdrop, dialog, dotted path, form factor
  platform/  the OS around the app: power, frame times, Save dialog, and Android (android.dart)
android/     the Android app: MainActivity (the engine outlives it), TvSetupPlugin, SetupWorkService, SecretBox
assets/
  themes/    the two shipped themes (manifest.json, config.json, wallpaper.jpg)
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

`.github/workflows/ci.yml` runs format, analyzer and tests on Linux for every push to `main`, then builds the Android
APKs on Linux, split per CPU type (artifact `TV-Setup-android-unsigned`, arm64 and armv7, kept 14 days). They are
unsigned, for checking only: no signing key or password is ever put in GitHub, and releases are signed on the Mac. Run by hand (Actions > CI > Run workflow), it also builds an unsigned
macOS app (ad hoc signed, as Flutter's template does) and a Windows app, each kept as a build artifact for 14 days. The
macOS job also renders every screen and runs the real Keychain test; the Windows job runs the real Credential Manager
test. The launcher APK is fetched from a release of this repository when the `LAUNCHER_RELEASE_TAG` and
`LAUNCHER_APK_SHA256` repository variables are set, and its SHA-256 is checked.

## The launcher

The launcher is the CleanYourTV fork built with its own app ID, `io.github.sanskar_singh111.tvhome`, and signed with
the release key: `tool/build_launcher.sh` builds and signs it (the key's password comes from the Keychain and is
never stored), and `tool/fetch_launcher.sh work/launcher-build/tvhome-release.apk` puts it in `assets/launcher/`.
A TV that already has CleanYourTV's launcher (`com.gathin.tvhome`) keeps it: it's never switched off or removed, the
new launcher becomes Home in its place, setup can copy its theme across, and Undo everything makes it Home again.

## Credits and licences

- Launcher and shipped themes: [CleanYourTV](https://github.com/Gathin23/cleanyourtv), MIT, Copyright (c) 2026 Gathin.
  The Ruska wallpaper was drawn in code by Riku Pirttinokka; Dusk Peaks' shapes by Manas Arora, recoloured here
  (`tool/wallpapers/`).
- ADB client: flutter_adb by Pepe Tiebosch, BSD-3-Clause, modified.
- Fonts: Inter, and Outfit (the launcher's, for the mini TV), both SIL Open Font License 1.1.

The licence texts are in `licences/`.
