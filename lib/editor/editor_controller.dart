// The editor's state: which theme, the changes made to it in the Adjust panel, and putting the result on the TV.
//
// Changes are kept per theme as overrides on top of the theme's own config.json, so switching themes and back keeps
// them, and Reset drops them. Nothing reaches the TV until Put on TV.
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/theme_pack.dart';
import '../setup/setup_controller.dart';
import 'app_art_images.dart';
import 'mini_apps.dart';

enum AdjustKind { toggle, slider, stepper }

/// One control in the Adjust panel, tied to one config.json key. [fallback] is the launcher's own default
/// (config.xml), which applies when the theme doesn't set the key.
class Adjustment {
  const Adjustment.toggle(this.key, this.label, this.detail, {required bool this.fallback, this.inverted = false})
    : kind = AdjustKind.toggle,
      min = 0,
      max = 1,
      step = 1,
      unit = '';
  const Adjustment.slider(
    this.key,
    this.label,
    this.detail, {
    required int this.fallback,
    required this.min,
    required this.max,
    this.step = 5,
    this.unit = '',
  }) : kind = AdjustKind.slider,
       inverted = false;
  const Adjustment.stepper(
    this.key,
    this.label,
    this.detail, {
    required int this.fallback,
    required this.min,
    required this.max,
  }) : kind = AdjustKind.stepper,
       step = 1,
       unit = '',
       inverted = false;

  final String key, label;
  final String? detail;
  final AdjustKind kind;
  final Object fallback;
  final int min, max, step;
  final String unit;

  /// The control shows the opposite of the key ("Calm focus" on means focus_overshoot false).
  final bool inverted;
}

const adjustments = [
  Adjustment.stepper('columns', 'Apps per row', null, fallback: 5, min: 3, max: 8),
  Adjustment.slider(
    'dock_opacity',
    'Dock',
    'Lower lets the wallpaper show through',
    fallback: 100,
    min: 30,
    max: 100,
    unit: '%',
  ),
  Adjustment.toggle('app_glow', 'Glow in the app\'s colour', null, fallback: false),
  Adjustment.toggle('ambient_glow', 'Soft light from the wallpaper', null, fallback: true),
  Adjustment.toggle(
    'focus_overshoot',
    'Calm focus',
    'Moves straight to the next app, no swing',
    fallback: true,
    inverted: true,
  ),
  Adjustment.toggle('always_show_names', 'Names under every app', null, fallback: false),
];

enum SendState { idle, sending, sent, failed }

class EditorController extends ChangeNotifier {
  EditorController(this.setup) {
    // What setup just put on the TV counts as already there; a TV that kept its own theme has none of ours.
    _onTv = setup.keepingTheme ? null : _key();
    setup.addListener(_syncArt);
    _syncArt();
  }

  /// The TV's app pictures for the mini TV, decoded off the UI thread. None in demo mode: the launcher's own dock
  /// apps are shown as letter tiles there.
  final art = AppArtImages();

  void _syncArt() {
    final bytes = setup.demo ? const <String, Uint8List>{} : setup.appArt;
    art.update(bytes).then((changed) {
      if (changed) setup.log.mark('editor: ${art.images.length} app pictures shown');
    });
  }

  @override
  void dispose() {
    setup.removeListener(_syncArt);
    art.dispose();
    super.dispose();
  }

  final SetupController setup;
  final Map<String, Map<String, Object>> _overrides = {};
  String? _onTv;

  SendState send = SendState.idle;
  String? sendMessage;

  ThemePack get theme => setup.selectedTheme;
  Map<String, Object> get _mine => _overrides.putIfAbsent(theme.manifest.id, () => {});

  Object _raw(Adjustment a) => _mine[a.key] ?? theme.config[a.key] ?? a.fallback;

  /// What the control shows.
  Object valueOf(Adjustment a) {
    final v = _raw(a);
    return a.inverted && v is bool ? !v : v;
  }

  void set(Adjustment a, Object shown) {
    final value = a.inverted && shown is bool ? !shown : shown;
    setup.log.mark('adjust ${a.key} = $value');
    final base = theme.config[a.key] ?? a.fallback;
    if (value == base) {
      _mine.remove(a.key);
    } else {
      _mine[a.key] = value;
    }
    _changedLocally();
  }

  void chooseTheme(ThemePack t) {
    setup.chooseTheme(t);
    _changedLocally();
  }

  void reset() {
    setup.log.add('editor: reset ${theme.manifest.id} to the theme');
    _mine.clear();
    _changedLocally();
  }

  bool get hasOverrides => _mine.isNotEmpty;

  /// The theme's config.json as edited, for the mini TV.
  Map<String, Object?> get config => configOf(theme);

  /// Any theme's config.json with the changes made to it here.
  Map<String, Object?> configOf(ThemePack t) => {...t.config, ...?_overrides[t.manifest.id]};

  /// The TV's apps as the launcher would order them, by the TV's own labels (and, from launcher 2.9, exactly the apps
  /// its Home shows): worked out again only when the TV or its labels change. Demo mode keeps the mini TV's own list.
  List<MiniApp> get apps {
    final home = setup.demo ? null : setup.homeApps;
    final tvApps = home ?? setup.profile?.info.tvApps;
    final labels = setup.demo ? const <String, String>{} : setup.appLabels;
    if (!identical(tvApps, _appsFor) || !identical(labels, _labelsFor) || _apps == null) {
      _appsFor = tvApps;
      _labelsFor = labels;
      _apps = MiniApps.forTv(tvApps, labels: labels, fromHome: home != null);
    }
    return _apps!;
  }

  List<String>? _appsFor;
  Map<String, String>? _labelsFor;
  List<MiniApp>? _apps;

  /// The theme as edited: its files, with config.json carrying the changes.
  ThemePack draft() {
    final config = {...theme.config, ..._mine};
    return ThemePack(theme.manifest, {
      ...theme.files,
      'config.json': Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(config))),
    });
  }

  String _key() =>
      '${theme.manifest.id}:${jsonEncode(Map.fromEntries([..._mine.entries]..sort((a, b) => a.key.compareTo(b.key))))}';

  /// Whether the TV shows something other than what's on screen here.
  bool get unsent => _key() != _onTv;

  void _changedLocally() {
    if (send != SendState.sending) {
      send = SendState.idle;
      sendMessage = null;
    }
    notifyListeners();
  }

  Future<void> putOnTv() async {
    if (send == SendState.sending) return;
    send = SendState.sending;
    sendMessage = null;
    notifyListeners();
    final key = _key();
    final error = await setup.putThemeOnTv(draft());
    send = error == null ? SendState.sent : SendState.failed;
    sendMessage = error;
    if (error == null) _onTv = key;
    notifyListeners();
  }
}
