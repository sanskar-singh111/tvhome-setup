import 'package:flutter/widgets.dart';

import 'app.dart';
import 'setup/setup_controller.dart' show appClock;

Future<void> main() async {
  appClock.start();
  WidgetsFlutterBinding.ensureInitialized();
  runApp(TvSetupApp(env: await loadEnvironment()));
}
