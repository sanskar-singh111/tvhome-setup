package io.github.sanskar_singh111.tvsetup

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.ext.SdkExtensions
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.abs

/**
 * The app's own platform code, on two channels:
 *  - tvsetup/android: the Keystore secrets, the multicast lock, the local network permission, the work guard (the
 *    foreground service and keeping the screen on), whether this is a low-end phone, the Save dialog, the photo
 *    picker and the font picker.
 *  - tvsetup/power: battery saver and the battery level, as the macOS runner reports them, read once and then each
 *    time they change.
 *
 * It belongs to the engine, which outlives the activity, so the activity comes and goes here: anything shown on the
 * screen (the keep-screen-on flag, a permission question, the Save dialog) waits for one.
 */
class TvSetupPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.RequestPermissionsResultListener, PluginRegistry.ActivityResultListener {

    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var power: MethodChannel
    private lateinit var secrets: SecretBox
    private var activity: ActivityPluginBinding? = null
    private var multicast: WifiManager.MulticastLock? = null
    private var working = false
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var powerReceiver: BroadcastReceiver? = null
    private var lastPower: Map<String, Any?>? = null

    private var permissionResult: MethodChannel.Result? = null
    private var saveResult: MethodChannel.Result? = null
    private var saveBytes: ByteArray? = null
    private var pickResult: MethodChannel.Result? = null
    /** The most the file being picked may have: a photo's limit, or a font's. */
    private var pickMax: Int = MAX_PHOTO_BYTES

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        secrets = SecretBox(context)
        channel = MethodChannel(binding.binaryMessenger, "tvsetup/android").also { it.setMethodCallHandler(this) }
        power = MethodChannel(binding.binaryMessenger, "tvsetup/power").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "read") result.success(readPower()) else result.notImplemented()
            }
        }
        watchPower()
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        power.setMethodCallHandler(null)
        powerReceiver?.let { context.unregisterReceiver(it) }
        powerReceiver = null
        multicast?.let { if (it.isHeld) it.release() }
        if (working) SetupWorkService.stop(context)
        io.shutdown()
    }

    // ---- activity ----

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding
        binding.addRequestPermissionsResultListener(this)
        binding.addActivityResultListener(this)
        keepScreenOn(working)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        activity?.removeRequestPermissionsResultListener(this)
        activity?.removeActivityResultListener(this)
        activity = null
    }

    private fun keepScreenOn(on: Boolean) {
        val a: Activity = activity?.activity ?: return
        a.runOnUiThread {
            if (on) a.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else a.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    // ---- calls ----

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "secretRead", "secretWrite", "secretDelete" -> secret(call, result)
            "multicast" -> {
                if (call.argument<Boolean>("hold") == true) {
                    val lock = multicast ?: (context.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                        .createMulticastLock("tvsetup-mdns").apply { setReferenceCounted(false) }
                    multicast = lock
                    if (!lock.isHeld) lock.acquire()
                } else {
                    multicast?.let { if (it.isHeld) it.release() }
                }
                result.success(null)
            }
            "localNetwork" -> localNetwork(result)
            "workBegin" -> {
                working = true
                keepScreenOn(true)
                askForNotifications()
                try {
                    SetupWorkService.start(context, call.argument<String>("title") ?: "", call.argument<String>("text") ?: "")
                    result.success(true)
                } catch (e: Exception) {
                    // Android 12+ refuses a foreground service started from the background; the screen is still kept on.
                    result.success(false)
                }
            }
            "workEnd" -> {
                working = false
                keepScreenOn(false)
                SetupWorkService.stop(context)
                result.success(null)
            }
            // Profiling builds only (lib/ui/profile_knobs.dart): the screen stays on while frame times are measured.
            "keepScreenOn" -> {
                keepScreenOn(call.argument<Boolean>("on") == true)
                result.success(null)
            }
            // The editor asks for 60 Hz (a 120 Hz screen otherwise draws it twice as often); 0 is the default again.
            "preferredRefreshRate" -> {
                val hz = (call.argument<Number>("hz") ?: 0).toFloat()
                val a: Activity? = activity?.activity
                a?.runOnUiThread {
                    val lp = a.window.attributes
                    lp.preferredRefreshRate = hz
                    // Some phones ignore preferredRefreshRate (Android 16 on an iQOO Neo 7: dumpsys display says
                    // mIgnorePreferredRefreshRate: true) but follow a display mode, so ask for the nearest one too.
                    lp.preferredDisplayModeId = if (hz > 0) displayModeNear(a, hz) else 0
                    a.window.attributes = lp
                }
                result.success(null)
            }
            "openLink" -> openLink(call.argument<String>("url"), result)
            "deviceClass" -> result.success(deviceClass())
            "saveDocument" -> saveDocument(call, result)
            "pickPhoto" -> pickPhoto(result)
            "pickFont" -> pickFont(result, call.argument<Int>("maxBytes") ?: MAX_FONT_BYTES)
            else -> result.notImplemented()
        }
    }

    /** TMDB's sign-in page in the person's browser (lib/platform/open_link.dart); https on themoviedb.org only. */
    /** The display mode at the screen's current resolution whose refresh rate is nearest [hz]; 0 (none) if unknown. */
    private fun displayModeNear(a: Activity, hz: Float): Int {
        val display = (if (Build.VERSION.SDK_INT >= 30) a.display else null)
            ?: @Suppress("DEPRECATION") a.windowManager.defaultDisplay
            ?: return 0
        val now = display.mode
        return display.supportedModes
            .filter { it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight }
            .minByOrNull { abs(it.refreshRate - hz) }
            ?.modeId ?: 0
    }

    private fun openLink(url: String?, result: MethodChannel.Result) {
        val uri = url?.let { Uri.parse(it) }
        if (uri == null || uri.scheme != "https" || uri.host != "www.themoviedb.org") {
            result.success(false)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)
            val a: Activity? = activity?.activity
            if (a != null) a.startActivity(intent) else context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            result.success(true)
        } catch (e: ActivityNotFoundException) {
            result.success(false)
        }
    }

    /** The Keystore off the main thread: making the key the first time can take a moment. */
    private fun secret(call: MethodCall, result: MethodChannel.Result) {
        val name = call.argument<String>("name")
        if (name == null) {
            result.error("bad-call", "no name", null)
            return
        }
        val value = call.argument<String>("value")
        io.execute {
            try {
                val out: Any? = when (call.method) {
                    "secretRead" -> secrets.read(name)
                    "secretWrite" -> secrets.write(name, value ?: "").let { null }
                    else -> secrets.delete(name).let { null }
                }
                main.post { result.success(out) }
            } catch (e: Exception) {
                main.post { result.error("keystore", "${e.javaClass.simpleName}: ${e.message}", null) }
            }
        }
    }

    // ---- permissions ----

    /**
     * Android 17 blocks the home network for apps that target it until the person allows Nearby devices
     * (ACCESS_LOCAL_NETWORK). Below that target the INTERNET permission still covers it, and Android's guidance is not
     * to ask, so this only asks once the app targets 37 or later.
     */
    private fun localNetwork(result: MethodChannel.Result) {
        val target = context.applicationInfo.targetSdkVersion
        if (Build.VERSION.SDK_INT < 37 || target < 37 ||
            context.checkSelfPermission(LOCAL_NETWORK) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        val a = activity?.activity
        if (a == null || permissionResult != null) {
            result.success(false)
            return
        }
        permissionResult = result
        a.requestPermissions(arrayOf(LOCAL_NETWORK), REQUEST_LOCAL_NETWORK)
    }

    /** The work notification shows only with this on Android 13+; the work runs either way. Asked once. */
    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT < 33) return
        if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        val prefs = context.getSharedPreferences("tvsetup", Context.MODE_PRIVATE)
        if (prefs.getBoolean("askedNotifications", false)) return
        val a = activity?.activity ?: return
        prefs.edit().putBoolean("askedNotifications", true).apply()
        a.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode == REQUEST_NOTIFICATIONS) return true
        if (requestCode != REQUEST_LOCAL_NETWORK) return false
        val r = permissionResult ?: return true
        permissionResult = null
        r.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        return true
    }

    // ---- device class and power ----

    /**
     * A phone that gets the still background: Android's own low-RAM flag, under 3 GB of memory, or four cores or
     * fewer. The moving Night Wave is cheap (cached layers only move and fade), but these phones have the least room.
     */
    private fun deviceClass(): Map<String, Any?> {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val gb = mem.totalMem / (1024.0 * 1024 * 1024)
        val cores = Runtime.getRuntime().availableProcessors()
        val reason = when {
            am.isLowRamDevice -> "Android calls it a low-RAM device"
            gb < 3.0 -> "%.1f GB of memory".format(gb)
            cores <= 4 -> "$cores processor cores"
            else -> null
        }
        return mapOf("lowEnd" to (reason != null), "reason" to reason, "memoryGb" to gb, "cores" to cores)
    }

    private fun readPower(): Map<String, Any?> {
        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val bm = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val level = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        val charging = bm.isCharging
        // A phone on its charger isn't short of power, whatever the level.
        return mapOf("lowPower" to pm.isPowerSaveMode, "battery" to if (level in 0..100 && !charging) level else null)
    }

    private fun watchPower() {
        val r = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                val now = readPower()
                if (now == lastPower) return
                lastPower = now
                main.post { power.invokeMethod("changed", now) }
            }
        }
        val f = IntentFilter().apply {
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            addAction(Intent.ACTION_BATTERY_CHANGED)
        }
        // System broadcasts only; not exported, so no other app can send it anything.
        if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(r, f, Context.RECEIVER_NOT_EXPORTED)
        else context.registerReceiver(r, f)
        powerReceiver = r
    }

    // ---- Save dialog ----

    private fun saveDocument(call: MethodCall, result: MethodChannel.Result) {
        val a = activity?.activity
        val bytes = call.argument<ByteArray>("bytes")
        if (a == null || bytes == null || saveResult != null) {
            result.error("no-screen", "The Save dialog needs the app on screen.", null)
            return
        }
        saveResult = result
        saveBytes = bytes
        val i = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(call.argument<String>("mime") ?: "text/plain")
            .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "tv-setup-log.txt")
        a.startActivityForResult(i, REQUEST_SAVE)
    }

    // ---- Photo picker ----

    /**
     * Android's photo picker where there is one (Android 13 and later, and 11 and 12 with the update that brings it),
     * else the system's Choose an image screen, which offers the gallery. Either hands back one photo the person
     * chose, readable once, so the app asks for no permission to the phone's photos.
     */
    private fun pickPhoto(result: MethodChannel.Result) {
        val a = activity?.activity
        if (a == null || pickResult != null) {
            result.error("no-screen", "The photo picker needs the app on screen.", null)
            return
        }
        pickResult = result
        pickMax = MAX_PHOTO_BYTES
        val picker = Build.VERSION.SDK_INT >= 33 ||
            (Build.VERSION.SDK_INT >= 30 && SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2)
        val i = if (picker) Intent("android.provider.action.PICK_IMAGES").setType("image/*")
        else Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*")
        try {
            a.startActivityForResult(i, REQUEST_PICK)
        } catch (e: Exception) {
            pickResult = null
            result.error("no-picker", "${e.javaClass.simpleName}: ${e.message}", null)
        }
    }

    // ---- Font picker ----

    /**
     * The system's Open screen for one file of any type: font files rarely carry a font type (most come as
     * application/octet-stream), and the app checks what is in the file, never its name or type. Readable once, so the
     * app asks for no permission to the phone's files.
     */
    private fun pickFont(result: MethodChannel.Result, maxBytes: Int) {
        val a = activity?.activity
        if (a == null || pickResult != null) {
            result.error("no-screen", "The font picker needs the app on screen.", null)
            return
        }
        pickResult = result
        pickMax = maxBytes
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
        try {
            a.startActivityForResult(i, REQUEST_PICK)
        } catch (e: Exception) {
            pickResult = null
            result.error("no-picker", "${e.javaClass.simpleName}: ${e.message}", null)
        }
    }

    private fun pickedPhoto(resultCode: Int, data: Intent?) {
        val r = pickResult ?: return
        pickResult = null
        val uri: Uri? = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            r.success(null)
            return
        }
        val max = pickMax
        io.execute {
            try {
                val out = ByteArrayOutputStream()
                context.contentResolver.openInputStream(uri)!!.use { input ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        if (out.size() + n > max) throw PhotoTooBig()
                        out.write(buf, 0, n)
                    }
                }
                val bytes = out.toByteArray()
                main.post { r.success(bytes) }
            } catch (e: PhotoTooBig) {
                main.post { r.error("too-big", "over ${max / 1024 / 1024} MB", null) }
            } catch (e: Exception) {
                main.post { r.error("read", "${e.javaClass.simpleName}: ${e.message}", null) }
            }
        }
    }

    private class PhotoTooBig : Exception()

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQUEST_PICK) {
            pickedPhoto(resultCode, data)
            return true
        }
        if (requestCode != REQUEST_SAVE) return false
        val r = saveResult ?: return true
        val bytes = saveBytes
        saveResult = null
        saveBytes = null
        val uri: Uri? = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || bytes == null) {
            r.success(false)
            return true
        }
        io.execute {
            try {
                context.contentResolver.openOutputStream(uri, "wt")!!.use { it.write(bytes) }
                main.post { r.success(true) }
            } catch (e: Exception) {
                main.post { r.error("write", "${e.javaClass.simpleName}: ${e.message}", null) }
            }
        }
        return true
    }

    private companion object {
        const val LOCAL_NETWORK = "android.permission.ACCESS_LOCAL_NETWORK"
        const val REQUEST_LOCAL_NETWORK = 4701
        const val REQUEST_NOTIFICATIONS = 4702
        const val REQUEST_SAVE = 4703
        const val REQUEST_PICK = 4704
        const val MAX_PHOTO_BYTES = 80 * 1024 * 1024
        const val MAX_FONT_BYTES = 32 * 1024 * 1024
    }
}
