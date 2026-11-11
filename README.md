# TV Setup

A Windows and macOS app that sets up a calm Home screen on an Android TV over the home network: it finds the TV,
installs the launcher, makes it Home, applies a theme, and can put everything back with Undo everything.

Phase 1 is in progress. The setup flow works end to end against the Android TV emulator, and the editor has its live
mini TV; the rest of the editor and packaging are still to come.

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
- **The key stays in the OS's secret store.** The ADB key lives in the macOS Keychain or Windows Credential Manager
  (Android's Keystore comes with the Android app). An older plain key file is moved in, read back, then wiped.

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

## Layout

```
lib/
  core/      talks to the TV; plain Dart, no Flutter (adb/, discovery, device profile, playback guard, installer, themes)
  setup/     the six setup steps and their controller
  editor/    the editor screen and the mini TV
  ui/        the design system: tokens, motion, glass, buttons, backdrop, dialog, dotted path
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

`.github/workflows/ci.yml` runs format, analyzer and tests on Linux for every push to `main`. Run by hand (Actions > CI >
Run workflow), it also builds an unsigned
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
