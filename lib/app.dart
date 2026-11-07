// The app shell: the wallpaper of the chosen theme behind everything, then the current screen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show MaterialApp, ThemeData, Colors, Material, MaterialType, NoSplash;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'core/launcher_info.dart';
import 'core/secrets/secret_store.dart';
import 'core/theme_pack.dart';
import 'setup/setup_controller.dart';
import 'setup/setup_flow.dart';
import 'ui/a11y.dart';
import 'ui/backdrop.dart';
import 'ui/buttons.dart';
import 'ui/dialog.dart';
import 'ui/tokens.dart';
import 'ui/wallpaper_tone.dart';

const shippedThemes = ['ruska', 'dusk-peaks'];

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
  final dims = <String, double>{};
  for (final t in themes) {
    try {
      dims[t.manifest.id] = WallpaperTone.dimFor(await measureLuminance(t.files['wallpaper.jpg']!));
    } catch (_) {
      dims[t.manifest.id] = WallpaperTone.maxDim;
    }
  }
  final support = await getApplicationSupportDirectory();
  return SetupEnvironment(
    supportFolder: support,
    secrets: platformSecretStore(),
    launcher: launcher,
    launcherApk: apk,
    themes: themes,
    wallpaperDims: dims,
  );
}

class TvSetupApp extends StatelessWidget {
  const TvSetupApp({super.key, required this.env, this.a11y, this.controller});
  final SetupEnvironment env;

  /// Fixed accessibility choices, for screenshots and tests.
  final A11yPrefs? a11y;
  final SetupController? controller;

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
      builder: (context, child) => A11yScope(
        pinned: a11y,
        child: DefaultTextStyle(style: Type.body, child: child!),
      ),
      home: Material(
        type: MaterialType.transparency,
        child: _Home(env: env, controller: controller),
      ),
    );
  }
}

class _Home extends StatefulWidget {
  const _Home({required this.env, this.controller});
  final SetupEnvironment env;
  final SetupController? controller;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  late SetupController c = widget.controller ?? SetupController(widget.env);

  @override
  void dispose() {
    if (widget.controller == null) c.dispose();
    super.dispose();
  }

  Future<void> _exportLog() async {
    try {
      final downloads = await getDownloadsDirectory();
      final folder = downloads ?? await getApplicationDocumentsDirectory();
      await c.exportLog(folder);
      if (!mounted) return;
      await showGlassDialog<void>(
        context,
        builder: (context) => GlassDialog(
          title: 'Log saved',
          body: Text(
            'It is in your ${downloads != null ? 'Downloads' : 'Documents'} folder, named with today\'s date. '
            'It has no addresses, names or keys in it, so it is safe to share.',
          ),
          actions: [AppButton(label: 'Close', autofocus: true, onPressed: () => Navigator.of(context).pop())],
        ),
      );
    } on FileSystemException catch (e) {
      c.log.add('log export failed: ${e.message} ${e.path ?? ''}');
      if (!mounted) return;
      await showGlassDialog<void>(
        context,
        builder: (context) => GlassDialog(
          title: 'The log could not be saved',
          body: const Text('Check there is some free space on this computer, then try again.'),
          actions: [AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop())],
        ),
      );
    }
  }

  void _finish() {
    final old = c;
    setState(() => c = SetupController(widget.env));
    old.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => WallpaperBackdrop(
        image: wallpaperOf(c.selectedTheme),
        dim: widget.env.wallpaperDims[c.selectedTheme.manifest.id] ?? WallpaperTone.maxDim,
        child: SafeArea(
          child: SetupFlow(c: c, wallpaperOf: wallpaperOf, onExportLog: _exportLog, onFinish: _finish),
        ),
      ),
    );
  }
}
