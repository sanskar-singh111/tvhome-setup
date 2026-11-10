// The app shell: the wallpaper of the chosen theme behind everything, then the current screen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show MaterialApp, ThemeData, Colors, Material, MaterialType, NoSplash;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'core/launcher_info.dart';
import 'editor/editor_controller.dart';
import 'editor/editor_screen.dart';
import 'platform/frame_stats.dart';
import 'platform/save_log.dart';
import 'core/secrets/secret_store.dart';
import 'core/theme_pack.dart';
import 'setup/setup_controller.dart';
import 'setup/setup_flow.dart';
import 'ui/a11y.dart';
import 'ui/backdrop.dart';
import 'ui/buttons.dart';
import 'ui/dialog.dart';
import 'ui/motion.dart';
import 'ui/night_wave.dart';
import 'ui/tokens.dart';
import 'ui/wallpaper_tone.dart';

const shippedThemes = ['dusk-peaks', 'ruska'];

Future<ThemePack> loadShippedTheme(AssetBundle bundle, String id) async {
  final base = 'assets/themes/$id';
  final manifest = ThemeManifest.fromJson(
    jsonDecode(await bundle.loadString('$base/manifest.json')) as Map<String, dynamic>,
  );
  Future<Uint8List> bytes(String name) async => (await bundle.load('$base/$name')).buffer.asUint8List();
  return ThemePack(manifest, {
    'config.json': await bytes('config.json'),
    'wallpaper.jpg': await bytes('wallpaper.jpg'),
  });
}

ImageProvider wallpaperOf(ThemePack t) => AssetImage('assets/themes/${t.manifest.id}/wallpaper.jpg');

/// Everything the controller needs, read once at start.
Future<SetupEnvironment> loadEnvironment() async {
  final themes = [for (final id in shippedThemes) await loadShippedTheme(rootBundle, id)];
  var launcher = LauncherInfo.current;
  Uint8List? apk;
  try {
    launcher = LauncherInfo.fromJson(await rootBundle.loadString('assets/launcher/launcher.json'));
    apk = (await rootBundle.load('assets/launcher/launcher.apk')).buffer.asUint8List();
  } catch (_) {
    // A build without the launcher: everything up to Model check still works.
  }
  final luminance = <String, double>{};
  for (final t in themes) {
    try {
      luminance[t.manifest.id] = await measureLuminance(t.files['wallpaper.jpg']!);
    } catch (_) {
      luminance[t.manifest.id] = 0.5;
    }
  }
  final support = await getApplicationSupportDirectory();
  return SetupEnvironment(
    supportFolder: support,
    secrets: platformSecretStore(),
    launcher: launcher,
    launcherApk: apk,
    themes: themes,
    wallpaperLuminance: luminance,
  );
}

class TvSetupApp extends StatefulWidget {
  const TvSetupApp({super.key, required this.env, this.a11y, this.controller});
  final SetupEnvironment env;

  /// Fixed accessibility choices, for screenshots and tests.
  final A11yPrefs? a11y;
  final SetupController? controller;

  @override
  State<TvSetupApp> createState() => _TvSetupAppState();
}

/// Owns the setup controller, so the whole app (dialogs included) can follow the shown wallpaper.
class _TvSetupAppState extends State<TvSetupApp> {
  late SetupController c = widget.controller ?? SetupController(widget.env);

  double get _luminance => widget.env.wallpaperLuminance[c.selectedTheme.manifest.id] ?? 0.5;

  void _restart() {
    final old = c;
    setState(() => c = SetupController(widget.env));
    if (widget.controller != old) old.dispose();
  }

  @override
  void dispose() {
    if (widget.controller != c) c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TV Setup',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: Type.family,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
      ),
      builder: (context, child) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => WallpaperToneScope(
          // The Night Wave behind setup is dark; the editor follows the theme's wallpaper.
          dark: !c.editing || WallpaperTone.isDark(_luminance),
          child: A11yScope(
            pinned: widget.a11y,
            child: DefaultTextStyle(style: Type.body, child: child!),
          ),
        ),
      ),
      home: Material(
        type: MaterialType.transparency,
        child: _Home(c: c, luminance: () => _luminance, onFinish: _restart),
      ),
    );
  }
}

class _Home extends StatefulWidget {
  const _Home({required this.c, required this.luminance, required this.onFinish});
  final SetupController c;
  final double Function() luminance;
  final VoidCallback onFinish;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  SetupController get c => widget.c;

  // Frame times go to the log, so a real build's numbers can be read from an exported log.
  late final FrameStats _frames = FrameStats((line) => widget.c.log.add(line))..start();

  @override
  void initState() {
    super.initState();
    _frames; // starts measuring
    // Help > Export log from the Windows runner's native menu (windows/runner/flutter_window.cpp).
    _menu.setMethodCallHandler((call) async {
      if (call.method == 'exportLog') await _exportLog();
    });
  }

  static const _menu = MethodChannel('tvsetup/menu');

  /// macOS's menu bar: the usual app and Window menus, and Help > Export log (⌘L). Flutter replaces the whole bar, so
  /// the standard items are listed here.
  Widget _withMenus(Widget child) {
    final exportLog = CallbackShortcuts(
      // Ctrl+L on Windows; on macOS the menu item's ⌘L.
      bindings: {const SingleActivator(LogicalKeyboardKey.keyL, control: true): _exportLog},
      child: Focus(autofocus: true, child: child),
    );
    if (defaultTargetPlatform != TargetPlatform.macOS) return exportLog;
    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          label: 'TV Setup',
          menus: [
            const PlatformMenuItemGroup(members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.about)]),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.hide),
                PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.hideOtherApplications),
                PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.showAllApplications),
              ],
            ),
            const PlatformMenuItemGroup(members: [PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.quit)]),
          ],
        ),
        const PlatformMenu(
          label: 'Window',
          menus: [
            PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.minimizeWindow),
            PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.zoomWindow),
            PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.toggleFullScreen),
          ],
        ),
        PlatformMenu(
          label: 'Help',
          menus: [
            PlatformMenuItem(
              label: 'Export log',
              shortcut: const SingleActivator(LogicalKeyboardKey.keyL, meta: true),
              onSelected: _exportLog,
            ),
          ],
        ),
      ],
      child: exportLog,
    );
  }

  Future<void> _exportLog() async {
    final File? file;
    try {
      file = await chooseLogFile();
    } catch (e) {
      c.log.add('log export: the save dialog failed: $e');
      return;
    }
    if (file == null) return; // cancelled
    try {
      await c.exportLogTo(file);
      if (!mounted) return;
      await showGlassDialog<void>(
        context,
        builder: (context) => GlassDialog(
          title: 'Log saved',
          body: const Text('It has no addresses, names or keys in it, so it is safe to share.'),
          actions: [AppButton(label: 'Close', autofocus: true, onPressed: () => Navigator.of(context).pop())],
        ),
      );
    } on FileSystemException catch (e) {
      // The whole error, OS code included, goes to the log; the person gets the cause in plain words.
      c.log.add('log export failed: ${e.message}, ${e.osError}, ${e.path ?? ''}');
      if (!mounted) return;
      await showGlassDialog<void>(
        context,
        builder: (context) => GlassDialog(
          title: 'The log could not be saved',
          body: Text(exportErrorMessage(e)),
          actions: [AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop())],
        ),
      );
    }
  }

  EditorController? _editor;

  /// The editor's state lives while the editor is open, and belongs to the current setup.
  EditorController? _editorFor(SetupController c) {
    if (!c.editing) {
      _editor?.dispose();
      _editor = null;
      return null;
    }
    if (_editor?.setup != c) {
      _editor?.dispose();
      _editor = EditorController(c);
    }
    return _editor;
  }

  @override
  void dispose() {
    _frames.stop();
    _editor?.dispose();
    super.dispose();
  }

  /// Each action in the log (and each one only marked) is what the next slow frames are matched to; the frame lines
  /// themselves aren't actions.
  void _noteActions() => c.log.onAdd = (m) {
    if (!m.startsWith('frames: ') && !m.startsWith('slow frame')) _frames.note(m);
  };

  @override
  Widget build(BuildContext context) {
    _noteActions(); // again for a new setup's controller
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final editor = _editorFor(c);
        // Setup runs over the Night Wave; the editor over the chosen theme's wallpaper, which its theme picks change.
        return _withMenus(
          AnimatedSwitcher(
            duration: Motion.fade(context, Motion.enter),
            reverseDuration: Motion.fade(context, Motion.exit),
            switchInCurve: Motion.curve,
            child: editor != null
                ? WallpaperBackdrop(
                    key: const ValueKey('editor'),
                    image: wallpaperOf(c.selectedTheme),
                    dim: WallpaperTone.dimFor(widget.luminance()),
                    child: SafeArea(
                      child: EditorScreen(
                        e: editor,
                        wallpaperOf: wallpaperOf,
                        onExportLog: _exportLog,
                        onSetUpAnother: widget.onFinish,
                      ),
                    ),
                  )
                : NightWave(
                    key: const ValueKey('setup'),
                    onFrozen: c.log.add,
                    child: SafeArea(
                      child: SetupFlow(
                        c: c,
                        wallpaperOf: wallpaperOf,
                        onExportLog: _exportLog,
                        onFinish: widget.onFinish,
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
