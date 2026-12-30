# TV Setup

TV Setup gives an Android TV a calm, clean Home screen. You do it from your phone or computer, over your home Wi-Fi,
with no cables and nothing to type on the TV.

It finds the TV and installs a light launcher (a build of [CleanYourTV](https://github.com/Gathin23/cleanyourtv)). It
makes that launcher Home and puts on a theme you chose and adjusted in a live preview. **Undo everything** puts the TV
back the way it was.

It runs on Android phones (Android 8 or newer), Macs (macOS 12 or newer) and Windows 10 or 11.

<p>
  <img src="test/goldens/14c-editor-glass-dock.png" alt="The editor on a computer: a live preview of the TV's Home screen with the Glass theme and the Dock page open" width="640">
  <img src="test/goldens/p17-editor-clock.png" alt="The editor on a phone: the live preview above the Clock page" width="180">
</p>

## What it does

- **Setup in six steps:** Find TV, Allow on TV, Model check, Review changes, Installing, Done. Nothing on the TV
  changes until you press **Make these changes** on Review changes, which lists every change first.
- **Set up once.** After that TV Setup opens straight on your TV's theme and connects in the background. It asks again
  only when it needs to: Allow isn't remembered on the TV, the TV can't be found, or its firmware or launcher changed.
  With several TVs you choose from a list, and a newer launcher is offered as an update of its own.
- **A live preview of your TV.** The editor shows a mini TV drawn by the launcher's own rules, with your TV's real app
  names, order and pictures. Ten pages to adjust: Theme, Dock, Wallpaper, Clock, Fonts, Screensaver, Weather,
  Night light, Watchlist and Moods. **Put on TV** sends only what changed.
- **Three themes included:** Dusk Peaks, Ruska and Glass (a clear glass dock and tall glass clock digits). You can use
  your own photo as the wallpaper and your own font for the clock.
- **Watchlist and Moods** (optional) with titles and posters from [TMDB](https://www.themoviedb.org), using your own
  free TMDB key. You can import your TMDB watchlist. On a Mac with macOS 14 or newer, a title's character can be cut
  out of its pictures and stand on the TV in place of the poster; phones and Windows keep those cut-outs as they are.
- **Night light** (off until you turn it on): a warmer picture in the evening, from sunset to sunrise, at hours you
  choose, or just until tomorrow. The TV keeps the schedule itself and fades over about a minute. On the Xiaomi TVs it
  knows, it lowers the blue in the TV's own picture settings and puts your colours back afterwards; other TVs, and
  picture modes it doesn't know, get a light warm tint. No button on the remote changes.
- **TV Monitor:** what the TV is doing right now (the app in front, what's playing, memory). It is read-only apart from
  three actions, each asked first.
- **Undo everything:** removes the launcher, brings back the TV's own Home, and restores any theme that was there
  before.

<p>
  <img src="test/goldens/1-find-tv.png" alt="Find your TV: TVs found on the network, or type the TV's address" width="400">
  <img src="test/goldens/20b-editor-watchlist.png" alt="The Watchlist page with its preview on the mini TV" width="400">
</p>

## Install

Download the app from the [Releases](../../releases) page. TV Setup isn't in any app store, so your phone or computer
asks once whether you trust it.

Each release lists the SHA-256 of every file. To check a download, compare it with `shasum -a 256 <file>` on a Mac,
`certutil -hashfile <file> SHA256` on Windows, or any checksum app on Android.

### Android phone

Use the `arm64` APK. Only a 32-bit phone from before about 2017 needs the `armv7` one.

1. Open the APK on the phone (from Downloads, or after sending it with an app such as LocalSend).
2. Android says it isn't allowed to install apps from there: tap **Settings**, turn on **Allow from this source**,
   go back and tap **Install**. (You can turn that off again later under Settings > Apps > Special app access >
   Install unknown apps.)
3. If Google Play Protect warns about an unknown app, tap **More details**, then **Install anyway**.
4. The first time TV Setup looks for your TV, Android may ask to let it find devices on your network. Allow it.

### Mac

The app isn't notarized by Apple, so macOS blocks it the first time.

1. Unzip `TV-Setup-<version>-macos.zip` and drag **TV Setup** into Applications.
2. Open TV Setup. macOS says Apple could not verify it: click **Done**.
3. Go to **System Settings > Privacy & Security** (macOS 12: System Preferences > Security & Privacy), scroll down to
   the line about TV Setup, click **Open Anyway** and enter your password.
4. Open TV Setup again. macOS asks this only once.

If it asks to let TV Setup find devices on your local network, click **Allow**.

### Windows

1. Unzip `TV-Setup-<version>-windows.zip` somewhere you keep apps, and keep the whole folder together.
2. Open `tvsetup.exe`. If SmartScreen says "Windows protected your PC", click **More info**, then **Run anyway**.
3. If Windows Firewall asks, allow TV Setup on **Private networks** (your home Wi-Fi), so it can find the TV.

If a release has no Mac or Windows download yet, you can build the app yourself (see [Building](#building)).

### Turning on debugging on the TV

TV Setup talks to the TV the same way Android's own developer tools do. So the TV needs **Developer options** and
**USB debugging** turned on while you set it up. TV Setup reminds you to turn debugging off again at the end.

| TV | Turn on Developer options | Then |
|---|---|---|
| Google TV (Chromecast with Google TV, newer Sony, TCL and Xiaomi models) | Settings > System > About, select **Android TV OS build** 7 times | Settings > System > Developer options: **USB debugging** on. On Android 12 or newer also **Wireless debugging**; TV Setup then asks for its pairing code. |
| Xiaomi Mi TV and Mi Box (PatchWall, Android TV) | Settings > Device Preferences > About, select **Build** 7 times | Device Preferences > Developer options: **USB debugging** on, and **Network debugging** if it's there. |
| Sony Bravia (Android TV, before 2021) | Settings > Device Preferences > About, select **Build** 7 times | Device Preferences > Developer options: **USB debugging** on. |
| TCL (Android TV) | Settings > Device Preferences > About, select **Build** 7 times | Device Preferences > Developer options: **USB debugging** on, and **Network debugging** if it's there. |
| Any other Android TV | Settings > Device Preferences (or System) > About, select **Build** 7 times, until it says you are a developer | Developer options, next to About: **USB debugging** on. |
| Fire TV | Settings > My Fire TV > About, select the device's name 7 times | My Fire TV > Developer options: **ADB debugging** on. Fire TV keeps its own Home; the launcher opens from your apps. |

Then, in TV Setup, **Find TV** lists your TV (or type the address from the TV's network settings). The TV asks
**Allow USB debugging?**: tick **Always allow from this computer** and choose **Allow**.

When you're done, turn USB debugging (and Network or Wireless debugging) off again in Developer options. Turn it back
on whenever you want to change the theme: until then TV Setup opens on the theme your TV had last, and says the TV wasn't
found.

## Safety

TV Setup is careful with your TV. These rules are built in and covered by tests:

- **Nothing changes while you watch.** Before every change it checks that nothing is playing or paused, and that no
  input or Live TV is on screen. If the TV doesn't say, it waits.
- **A backup comes first.** Before the first change, it saves how the TV was, both on your phone or computer and on the
  TV. A retry never overwrites that backup.
- **The TV's own Home is never removed.** It is only switched off once the new launcher has started and Home really
  opens it. **Undo everything** switches it back on.
- **It starts from what your TV has.** If the TV already has a theme, from TV Setup on another phone or from
  CleanYourTV's launcher, setup says what it found, keeps it unless you choose to start fresh, and the editor opens on
  it: every setting, the dock, the watchlist and mood cards with their pictures, your fonts and your wallpaper.
- **Nothing is replaced silently.** If the TV's theme changed since the app read it (another phone, or a title taken off
  on the TV), Put on TV says what changed and sends nothing until you choose. Undo everything puts the first theme back
  file by file.
- **Never the wrong TV.** A saved TV is recognised by who it is, not by its address. Another TV at the same address is
  let go of before anything is read or changed, and looking for your TV shows nothing on other TVs. If the only answer
  is from a TV that doesn't know your device, that TV shows Allow once, and is let go of if it isn't yours.
- **Changes that must not stop half way run as one command on the TV,** so a dropped Wi-Fi connection can't leave the
  TV without a Home screen. A setup that was cut off is offered again, and every step is safe to run twice.
- **Only apps you installed** can be stopped or cleared from TV Monitor, and each action asks first.

Things to keep in mind:

- **Debugging gives full control of the TV** to any device you allow. Only allow your own phone or computer, and turn
  debugging off when you're done.
- The launcher replaces the TV's Home screen, so the TV maker's home rows and ads go away. Some TVs (such as Fire TV)
  keep their own Home, and the launcher then opens from your apps.
- This is a hobby project with no warranty (see [LICENSE](LICENSE)). Most TVs and phones work, but it can't be tested
  on every model.

## Privacy

TV Setup has no account, no ads, no analytics and no tracking. It sends nothing about you or how you use it. The same
text is in the app under **Privacy**.

- **Kept in your system's secret store:** the key that lets your device talk to the TV, your TMDB key and your TMDB
  sign-in (Keychain on a Mac, Credential Manager on Windows, encrypted with an Android Keystore key on a phone). These
  never go into a file, the log or the TV.
- **Kept in TV Setup's own folder:** how each TV was before setup (for Undo everything), its picture colours if
  you use Night light, the watchlist with its posters and cut-outs,
  pictures from the TV's theme and its apps, and a log with no addresses, names or keys. Android's backup leaves all of
  it out.
- **Kept for each TV you set up,** in the same folder, so the next start is quick: its name, model and last address, its
  apps' names, the settings of its theme, and a code that tells it from other TVs. The code is made from the TV's serial
  number and Android ID with a random key that stays on your device; the numbers themselves are never kept, and none of
  it is shown, logged or sent. **Forget this TV**, under Your TVs, removes it.
- **Sent only to the TV:** your own photos and fonts. Photos go as a fresh JPEG with no location, camera details or
  date. For Night light from sunset to sunrise, also the place you chose and where it is, to about a kilometre.
- **The only servers it talks to:** your TV on the home network; TMDB (`api.themoviedb.org`, `api.tmdb.org`,
  `image.tmdb.org`, `www.themoviedb.org`), only if you use the Watchlist or Moods; Open-Meteo's place search
  (`geocoding-api.open-meteo.com`), with only the place name you type on the Weather page
  or use for Night light's sunset; and GitHub
  (`api.github.com`), only when you press **Check for updates**, with nothing about you or your TV. A new version's page
  opens in your browser. The TV itself asks Open-Meteo for the weather. The launcher never calls TMDB.

## Building

You need [Flutter](https://flutter.dev) (the version is in `.github/workflows/ci.yml`).

```bash
flutter pub get
flutter test                 # unit tests and screenshots of every screen
flutter run -d macos         # or windows, or a connected Android phone
```

The launcher APK isn't in the repository. Download `launcher.apk` from a `launcher-*` release into
`assets/launcher/`, or build the [launcher fork](https://github.com/sanskar-singh111/cleanyourtv) and run
`tool/fetch_launcher.sh`. Without it the app still runs, up to Model check, and **Look around without a TV** works.

Test against an Android TV emulator, never a TV someone is using. How the app works inside, how releases are built and
signed, and how to test on emulators are all in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

Pull requests are welcome. Please run `tool/check.sh` (formatting, analyzer and every test) before sending one.

## Credits

- **Launcher and the Ruska and Dusk Peaks wallpapers:** [CleanYourTV](https://github.com/Gathin23/cleanyourtv) by
  Gathin and contributors, MIT. Ruska was drawn in code by Riku Pirttinokka, and Dusk Peaks by Manas Arora (recoloured
  here).
- **ADB client:** [flutter_adb](https://pub.dev/packages/flutter_adb) by Pepe Tiebosch, BSD 3-Clause, with local
  changes.
- **Fonts:** Inter, Outfit and Roboto Flex, SIL Open Font License 1.1.
- **Films and shows:** [TMDB](https://www.themoviedb.org). This product uses the TMDB API but is not endorsed or
  certified by TMDB. Where a title streams comes from JustWatch, through TMDB.
- **Weather places:** [Open-Meteo](https://open-meteo.com), data CC BY 4.0.
- **Icons:** Material Icons, Apache 2.0, through Flutter. The app icon and the setup background are drawn in code.

## Licence

TV Setup is released under the [MIT License](LICENSE). Third-party parts keep their own licences: see [NOTICE](NOTICE)
and the full texts in [licences/](licences/). The TMDB logo is TMDB's and isn't covered by the MIT License.

Android, Android TV and YouTube are trademarks of Google LLC. This project isn't affiliated with Google, TMDB or any
TV maker.
