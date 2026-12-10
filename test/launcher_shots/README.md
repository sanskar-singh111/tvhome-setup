Screenshots of the real launcher, for `test/mini_tv_match_test.dart`.

Taken on the tv-preview emulator (Android TV 12, 1920 x 1080 at density 320, the same size as the TV) on
9 November 2026 at 10:55, with launcher 2.7 (`io.github.sanskar_singh111.tvhome`) showing each shipped theme
straight after it started, focus on the first dock app. The theme was put on with the app's own Installer, and the
launcher's theme folder was put back exactly as it was afterwards.

The apps are tv-preview's: YouTube's banner, then stand-in apps (a coloured square with a white ring and a name).

On 10 December 2026 two brand marks were painted out of both pictures, so none is kept here: YouTube's logo on its
banner (pixels 175,805 to 420,882; each row takes the banner's own colour at x = 165) and the top of the Android
robot on an emulator app's icon in the row under the dock (913,1040 to 1006,1080; colour at x = 914). The test
paints the same boxes on the mini TV's render before comparing. Nothing else in the pictures was changed.

`glass.png` and `glass-shine.png` were taken on tv-preview on 10 December 2026 at 20:44 (its clock), with launcher
2.9 showing the Glass theme as `tool/emulator_many_apps_test.dart` put it on through the editor, focus on the first
dock app; `glass-shine.png` with glass_shine 40 (the edges on the glass digits and the gloss on every tile). Only five
of tv-preview's apps are on the launcher's own dock list, so a sixth follows More apps as a small icon; the 24
stand-in apps the test installs are all in More apps. YouTube's logo on its icon tile was painted out of both (pixels
408,876 to 490,934, each row taking the tile's white at x = 400); the test paints the same box on the mini TV's render.
Nothing else in the pictures was changed.
