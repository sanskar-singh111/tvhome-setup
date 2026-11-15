package io.github.sanskar_singh111.tvsetup

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * The one screen. Its Flutter engine belongs to the app, not to this activity: when the activity goes (closed from
 * Recents, or recreated by the system) the engine and the work in it carry on, and the next activity shows the same
 * running app. While setup, Put on TV or Undo everything runs, SetupWorkService keeps the process alive, so that work
 * always reaches its end; it is never cut off half way because the screen went away.
 */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine = engine(context)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    companion object {
        private const val ENGINE_ID = "tvsetup"

        fun engine(context: Context): FlutterEngine {
            val cache = FlutterEngineCache.getInstance()
            cache.get(ENGINE_ID)?.let { return it }
            // Plugins are registered by the engine itself (GeneratedPluginRegistrant); ours is added once here.
            val engine = FlutterEngine(context.applicationContext)
            engine.plugins.add(TvSetupPlugin())
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            cache.put(ENGINE_ID, engine)
            return engine
        }
    }
}
