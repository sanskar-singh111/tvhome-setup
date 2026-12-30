// The app shell: the wallpaper of the chosen theme behind everything, then the current screen.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show MaterialApp, ThemeData, Colors, Material, MaterialType, NoSplash;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'core/host_services.dart';
import 'core/launcher_info.dart';
import 'editor/editor_controller.dart';
import 'editor/editor_screen.dart';
import 'editor/font_look.dart';
import 'editor/wallpaper_glass.dart';
import 'platform/android.dart';
import 'platform/frame_stats.dart';
import 'platform/power.dart';
import 'platform/save_log.dart';
import 'core/secrets/secret_store.dart';
import 'core/theme_pack.dart';
import 'setup/setup_controller.dart';
import 'setup/setup_flow.dart';
import 'setup/warm_dialog.dart';
import 'ui/a11y.dart';
import 'ui/backdrop.dart';
import 'ui/buttons.dart';
import 'ui/dialog.dart';
import 'ui/form_factor.dart';
import 'ui/motion.dart';
import 'ui/night_wave.dart';
import 'ui/tokens.dart';
import 'ui/wallpaper_tone.dart';

const shippedThemes = ['dusk-peaks', 'ruska', 'glass'];

Future<ThemePack> loadShippedTheme(AssetBundle bundle, String id) async {
  final base = 'assets/themes/$id';
  final manifest = ThemeManifest.fromJson(
    jsonDecode(await bundle.loadString('$base/manifest.json')) as Map<String, dynamic>,
  );
  Future<Uint8List> load(String path) async {
    final data = await bundle.load(path);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  // Every file its manifest licenses (the config, the wallpaper, the glass dock's pictures), and the fonts this app
  // carries that its config names, from the app's own assets rather than a second copy in the theme's folder.
  final files = {
    for (final name in {'config.json', 'wallpaper.jpg', ...manifest.licences.keys}) name: await load('$base/$name'),
  };
  final config = jsonDecode(utf8.decode(files['config.json']!)) as Map<String, Object?>;
  for (final f in FontKeys.appFilesFor(config)) {
    files[f] = await load(TvFont.files[f]!);
  }
  return ThemePack(manifest, files);
}

ImageProvider wallpaperOf(ThemePack t) => t.fromTv && t.wallpaper != null
    ? MemoryImage(t.wallpaper!)
    : AssetImage('assets/themes/${t.manifest.id}/wallpaper.jpg');

/// Everything the controller needs, read once at start; what doesn't wait for anything else at the same time.
Future<SetupEnvironment> loadEnvironment() async {
  final android = Platform.isAndroid;
  Future<ThemePack> theme(String id, Map<String, double> luminance) async {
    final t = await loadShippedTheme(rootBundle, id);
    try {
      luminance[t.manifest.id] = await measureLuminance(t.files['wallpaper.jpg']!);
    } catch (_) {
      luminance[t.manifest.id] = 0.5;
    }
    return t;
  }

  Future<(LauncherInfo, Uint8List?)> bundled() async {
    var launcher = LauncherInfo.current;
    try {
      launcher = LauncherInfo.fromJson(await rootBundle.loadString('assets/launcher/launcher.json'));
      return (launcher, (await rootBundle.load('assets/launcher/launcher.apk')).buffer.asUint8List());
    } catch (_) {
      // A build without the launcher: everything up to Model check still works.
      return (launcher, null);
    }
  }

  final luminance = <String, double>{};
  final (themes, (launcher, apk), support, lowEnd) = await (
    Future.wait([for (final id in shippedThemes) theme(id, luminance)]),
    bundled(),
    getApplicationSupportDirectory(),
    android ? androidLowEndReason() : Future.value(),
  ).wait;
  if (android) lowEndDevice.value = lowEnd;
  return SetupEnvironment(
    supportFolder: support,
    secrets: android ? const AndroidSecretStore() : platformSecretStore(),
    network: android ? const AndroidNetworkAccess() : null,
    work: android ? AndroidWorkGuard() : const NoWorkGuard(),
    launcher: launcher,
    launcherApk: apk,
    themes: themes,
    wallpaperLuminance: luminance,
  );
}

class TvSetupApp extends StatefulWidget {
  const TvSetupApp({super.key, required this.env, this.a11y, this.controller, this.formFactor, this.bakedGlass});
  final SetupEnvironment env;

  /// A fixed layout, for screenshots and tests; null follows the screen (FormFactor.forSize).
  final FormFactor? formFactor;

  /// Whether the editor's glass paints a pre-blurred copy of the wallpaper instead of blurring live. Null means on
  /// Android, where a live blur costs the most.
  final bool? bakedGlass;

  /// Fixed accessibility choices, for screenshots and tests.
  final A11yPrefs? a11y;
  final SetupController? controller;

  @override
  State<TvSetupApp> createState() => _TvSetupAppState();
}

/// Owns the setup controller, so the whole app (dialogs included) can follow the shown wallpaper.
class _TvSetupAppState extends State<TvSetupApp> {
  /// A TV that finished setup here before opens straight in the editor.
  late SetupController c = widget.controller ?? (SetupController(widget.env)..openAtLaunch());

  /// The brightness of the photo the editor shows in place of the theme's wallpaper, when it shows one.
  final _photoLuminance = ValueNotifier<double?>(null);

  double get _luminance =>
      _photoLuminance.value ??
      (c.selectedTheme.fromTv ? c.tvLuminance : null) ??
      widget.env.wallpaperLuminance[c.selectedTheme.manifest.id] ??
      0.5;

  void _restart() {
    final old = c;
    setState(() => c = SetupController(widget.env));
    if (widget.controller != old) old.dispose();
  }

  @override
  void dispose() {
    if (widget.controller != c) c.dispose();
    _photoLuminance.dispose();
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
        listenable: Listenable.merge([c, _photoLuminance]),
        builder: (context, _) => FormFactorScope(
          value: widget.formFactor ?? FormFactor.forSize(MediaQuery.sizeOf(context)),
          child: WallpaperToneScope(
            // The Night Wave behind setup is dark; the editor follows the theme's wallpaper.
            dark: !c.editing || WallpaperTone.isDark(_luminance),
            child: A11yScope(
              pinned: widget.a11y,
              child: DefaultTextStyle(style: Type.body, child: child!),
            ),
          ),
        ),
      ),
      home: Material(
        type: MaterialType.transparency,
        child: _Home(
          c: c,
          luminance: () => _luminance,
          onFinish: _restart,
          bakedGlass: widget.bakedGlass ?? Platform.isAndroid,
          photoLuminance: _photoLuminance,
        ),
      ),
    );
  }
}

class _Home extends StatefulWidget {
  const _Home({
    required this.c,
    required this.luminance,
    required this.onFinish,
    required this.bakedGlass,
    required this.photoLuminance,
  });
  final SetupController c;
  final double Function() luminance;
  final VoidCallback onFinish;
  final bool bakedGlass;

  /// Set while the editor shows a photo of the person's own, so the whole app follows its brightness.
  final ValueNotifier<double?> photoLuminance;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> with WidgetsBindingObserver {
  SetupController get c => widget.c;

  // Frame times go to the log, so a real build's numbers can be read from an exported log.
  late final FrameStats _frames = FrameStats((line) => widget.c.log.add(line))..start();

  /// Back in front: a link the phone dropped while the app was in the background is opened again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      c.resumed();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      c.backgrounded();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    if (Platform.isAndroid) return _exportLogAndroid();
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

  /// Android's Save dialog writes the file itself, so the log goes to it as bytes.
  Future<void> _exportLogAndroid() async {
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
    final bool saved;
    try {
      saved = await androidSaveDocument('tv-setup-log-$stamp.txt', utf8.encode(c.exportLogText()));
    } on PlatformException catch (e) {
      c.log.add('log export failed: ${e.code} ${e.message}');
      if (!mounted) return;
      await showGlassDialog<void>(
        context,
        builder: (context) => GlassDialog(
          title: 'The log could not be saved',
          body: const Text('The log could not be saved there. Try another folder.'),
          actions: [AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop())],
        ),
      );
      return;
    }
    if (!saved || !mounted) return;
    c.log.add('log exported');
    await showGlassDialog<void>(
      context,
      builder: (context) => GlassDialog(
        title: 'Log saved',
        body: const Text('It has no addresses, names or keys in it, so it is safe to share.'),
        actions: [AppButton(label: 'Close', autofocus: true, onPressed: () => Navigator.of(context).pop())],
      ),
    );
  }

  /// Phones stay upright: the step cards and the editor are laid out for portrait. Tablets turn freely.
  FormFactor? _oriented;
  void _orient(FormFactor f) {
    if (f == _oriented || !Platform.isAndroid) return;
    _oriented = f;
    SystemChrome.setPreferredOrientations(f.isPhone ? const [DeviceOrientation.portraitUp] : const []);
  }

  EditorController? _editor;

  /// The editor's state lives while the editor is open, and belongs to the current setup.
  EditorController? _editorFor(SetupController c) {
    if (!c.editing) {
      _editor?.dispose();
      _editor = null;
      if (widget.photoLuminance.value != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => widget.photoLuminance.value = null);
      }
      return null;
    }
    if (_editor?.setup != c) {
      _editor?.dispose();
      _editor = EditorController(c);
      // The editor starts from what the TV has now.
      if (c.fromSaved) {
        unawaited(_editor!.openFromSaved());
      } else if (c.canReadTvTheme) {
        unawaited(_editor!.loadFromTv());
      }
    }
    return _editor;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _frames.stop();
    _editor?.dispose();
    super.dispose();
  }

  /// Each action in the log (and each one only marked) is what the next slow frames are matched to; the frame lines
  /// themselves aren't actions.
  void _noteActions() => c.log.onAdd = (m) {
    if (!m.startsWith('frames: ') && !m.startsWith('slow frame')) _frames.note(m);
  };

  /// On Android the editor's glass paints the wallpaper's pre-blurred copy (WallpaperGlass).
  Widget _editorGlass(ImageProvider image, double dim, Widget child) =>
      widget.bakedGlass ? WallpaperGlass(image: image, dim: dim, child: child) : child;

  /// The editor over the edited theme's wallpaper: its photo once the TV's picture is made, else its own.
  Widget _editorView(EditorController editor) => ValueListenableBuilder<int>(
    key: const ValueKey('editor'),
    valueListenable: editor.photoShown,
    builder: (context, _, _) {
      final photo = editor.photoImageOf(c.selectedTheme);
      final lum = photo == null ? null : editor.photo?.prepared?.luminance;
      if (widget.photoLuminance.value != lum) {
        WidgetsBinding.instance.addPostFrameCallback((_) => widget.photoLuminance.value = lum);
      }
      final image = photo ?? wallpaperOf(c.selectedTheme);
      final dim = WallpaperTone.dimFor(lum ?? widget.luminance());
      return _editorGlass(
        image,
        dim,
        WallpaperBackdrop(
          image: image,
          dim: dim,
          child: SafeArea(
            // The Adjust sheet runs under the gesture bar on a phone; it pads its own end.
            bottom: !FormFactor.of(context).isPhone,
            child: EditorScreen(
              e: editor,
              wallpaperOf: wallpaperOf,
              onExportLog: _exportLog,
              onSetUpAnother: widget.onFinish,
            ),
          ),
        ),
      );
    },
  );

  /// What was last offered, so each connection asks once.
  Object? _warmOffered;

  /// Night light left its colours on the TV: offer to put them back, over whatever is showing.
  void _offerColours() {
    final left = c.warmLeft;
    if (left == null) {
      _warmOffered = null;
      return;
    }
    if (_warmOffered != null || c.fixingColours || c.undoing) return;
    _warmOffered = left;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && c.warmLeft != null) unawaited(showWarmDialog(context, c));
    });
  }

  @override
  Widget build(BuildContext context) {
    _noteActions(); // again for a new setup's controller
    _orient(FormFactor.of(context));
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final editor = _editorFor(c);
        _offerColours();
        // Setup runs over the Night Wave; the editor over the chosen theme's wallpaper, which its theme picks change.
        return _withMenus(
          AnimatedSwitcher(
            duration: Motion.fade(context, Motion.enter),
            reverseDuration: Motion.fade(context, Motion.exit),
            switchInCurve: Motion.curve,
            child: editor != null
                ? _editorView(editor)
                : NightWave(
                    key: const ValueKey('setup'),
                    onFrozen: c.log.add,
                    phone: Platform.isAndroid || Platform.isIOS,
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
