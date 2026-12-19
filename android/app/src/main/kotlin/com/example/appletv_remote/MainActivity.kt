package com.example.appletv_remote

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import com.chaquo.python.PyObject
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * Bridges the Flutter UI to the embedded Python `pyatv` backend (atv_bridge.py)
 * via Chaquopy. All Python calls are blocking, so they run on [Dispatchers.IO].
 *
 * A WifiManager.MulticastLock is held for the duration of mDNS scans so that
 * pyatv's Zeroconf discovery receives multicast replies on Android.
 */
class MainActivity : FlutterActivity() {

    companion object {
        const val CHANNEL = "com.example.appletv_remote/pyatv"
        const val SCAN_TIMEOUT_S = 5
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var wifiManager: WifiManager
    private var pyModule: PyObject? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var channel: MethodChannel? = null

    /** When true (TV tab + connected), hardware volume keys drive the TV. */
    @Volatile private var captureVolumeKeys = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager

        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(this))
        }
        val py = Python.getInstance()
        pyModule = py.getModule("atv_bridge")
        // Point the Python bridge at the app-private files dir (FileStorage lives there).
        pyModule?.callAttr("set_files_dir", filesDir.absolutePath)

        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result -> handleCall(call, result) }
        // Python -> Java -> Dart event forwarding (connection lost / reconnecting / connected).
        pyModule?.callAttr("set_event_callback", EventForwarder(ch))
    }

    // ------------------------------------------------------------------ calls

    private fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "scan" -> scope.launch(Dispatchers.IO) {
                val lock = acquireMulticastLock()
                try {
                    val response = pyCall("scan_devices", call.argument<Int>("timeout") ?: SCAN_TIMEOUT_S)
                    deliver(result, parseJson(response))
                } catch (e: Exception) {
                    deliver(result, errorMap(e))
                } finally {
                    releaseMulticastLock(lock)
                }
            }

            "startPairing" -> runPython(result) {
                pyCall("start_pairing", call.argument<String>("identifier"))
            }

            "finishPairing" -> runPython(result) {
                pyCall("finish_pairing", call.argument<String>("pin"))
            }

            "cancelPairing" -> runPython(result) {
                pyCall("cancel_pairing")
            }

            "connect" -> runPython(result) {
                pyCall("connect_device", call.argument<String>("identifier"))
            }

            "disconnect" -> runPython(result) {
                pyCall("disconnect")
            }

            "sendCommand" -> runPython(result) {
                pyCall("send_command", call.argument<String>("cmd"))
            }

            "sendText" -> runPython(result) {
                pyCall("send_text", call.argument<String>("text"))
            }

            "nowPlaying" -> runPython(result) {
                pyCall("now_playing")
            }

            "setPosition" -> runPython(result) {
                pyCall("set_position", call.argument<Int>("position"))
            }

            "listApps" -> runPython(result) {
                pyCall("list_apps")
            }

            "launchApp" -> runPython(result) {
                pyCall("launch_app", call.argument<String>("bundleId"))
            }

            "hasCredentials" -> runPython(result) {
                pyCall("has_credentials", call.argument<String>("identifier"))
            }

            "unpair" -> runPython(result) {
                pyCall("remove_credentials", call.argument<String>("identifier"))
            }

            "getState" -> runPython(result) {
                pyCall("get_state")
            }

            "onForeground" -> runPython(result) {
                pyCall("on_foreground")
            }

            "setVolumeKeyCapture" -> {
                captureVolumeKeys = call.argument<Boolean>("capture") ?: false
                result.success(mapOf("ok" to true))
            }

            "isOnHomeWifi" -> {
                result.success(
                    mapOf("ok" to TvMediaService.isOnHomeWifi(this, call.argument<String>("deviceHost")))
                )
            }

            "startMediaService" -> {
                val host = call.argument<String>("deviceHost")
                if (!TvMediaService.isOnHomeWifi(this, host)) {
                    stopService(android.content.Intent(this, TvMediaService::class.java))
                    result.success(mapOf("ok" to false, "error" to "not_home_wifi"))
                    return
                }
                TvMediaService.setDismissed(this, false)
                val i = android.content.Intent(this, TvMediaService::class.java)
                    .setAction(TvMediaService.ACTION_START)
                    .putExtra(TvMediaService.EXTRA_LAST_DEVICE,
                        call.argument<String>("lastDevice"))
                    .putExtra(TvMediaService.EXTRA_DEVICE_HOST, host)
                    .putExtra(TvMediaService.EXTRA_HA_URL, call.argument<String>("haUrl"))
                    .putExtra(TvMediaService.EXTRA_HA_TOKEN, call.argument<String>("haToken"))
                    .putExtra(TvMediaService.EXTRA_LAMP_ENTITY, call.argument<String>("lampEntity"))
                ContextCompat.startForegroundService(this, i)
                result.success(mapOf("ok" to true))
            }

            "stopMediaService" -> {
                val i = android.content.Intent(this, TvMediaService::class.java)
                    .setAction(TvMediaService.ACTION_STOP)
                stopService(i)
                result.success(mapOf("ok" to true))
            }

            "updateMediaState" -> {
                val i = android.content.Intent(this, TvMediaService::class.java)
                    .setAction(TvMediaService.ACTION_UPDATE)
                    .putExtra(TvMediaService.EXTRA_CONNECTED,
                        call.argument<Boolean>("connected") ?: false)
                    .putExtra(TvMediaService.EXTRA_PLAYING,
                        call.argument<Boolean>("playing") ?: false)
                    .putExtra(TvMediaService.EXTRA_TITLE,
                        call.argument<String>("title"))
                    .putExtra(TvMediaService.EXTRA_SUBTITLE,
                        call.argument<String>("subtitle"))
                    .putExtra(TvMediaService.EXTRA_POSITION_MS,
                        call.argument<Int>("positionMs") ?: 0L)
                    .putExtra(TvMediaService.EXTRA_DURATION_MS,
                        call.argument<Int>("durationMs") ?: 0L)
                    .putExtra(TvMediaService.EXTRA_PICTURE_URL,
                        call.argument<String>("pictureUrl"))
                    .putExtra(TvMediaService.EXTRA_HA_TOKEN,
                        call.argument<String>("haToken"))
                    .putExtra(TvMediaService.EXTRA_LAST_DEVICE,
                        call.argument<String>("lastDevice"))
                    .putExtra(TvMediaService.EXTRA_DEVICE_HOST,
                        call.argument<String>("deviceHost"))
                    .putExtra(TvMediaService.EXTRA_HA_URL,
                        call.argument<String>("haUrl"))
                    .putExtra(TvMediaService.EXTRA_LAMP_ENTITY,
                        call.argument<String>("lampEntity"))
                // Service may not be running (toggle off) — starting it here
                // is harmless while enabled and ignores updates otherwise.
                if (call.argument<Boolean>("enabled") == true &&
                    !TvMediaService.isDismissed(this)
                ) {
                    ContextCompat.startForegroundService(this, i)
                }
                result.success(mapOf("ok" to true))
            }

            else -> result.notImplemented()
        }
    }

    /** Runs a blocking Python call on [Dispatchers.IO] and replies on the main thread. */
    private fun runPython(result: MethodChannel.Result, block: () -> String) {
        scope.launch(Dispatchers.IO) {
            val payload = try {
                parseJson(block())
            } catch (e: Exception) {
                errorMap(e)
            }
            withContext(Dispatchers.Main) { result.success(payload) }
        }
    }

    private fun pyCall(function: String, vararg args: Any?): String {
        val module = pyModule ?: throw IllegalStateException("Python module not initialized")
        val pyArgs = args.filterNotNull().toTypedArray()
        return module.callAttr(function, *pyArgs).toString()
    }

    // ------------------------------------------------------------- multicast

    private fun acquireMulticastLock(): WifiManager.MulticastLock {
        synchronized(this) {
            if (multicastLock == null) {
                multicastLock = wifiManager.createMulticastLock("pyatv_mdns").apply {
                    setReferenceCounted(true)
                }
            }
            multicastLock!!.acquire()
            return multicastLock!!
        }
    }

    private fun releaseMulticastLock(lock: WifiManager.MulticastLock) {
        synchronized(this) {
            if (lock.isHeld) lock.release()
        }
    }

    // ----------------------------------------------------------------- json

    private fun parseJson(response: String): Map<String, Any?> =
        try {
            @Suppress("UNCHECKED_CAST")
            jsonToJava(JSONObject(response)) as Map<String, Any?>
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to "Invalid bridge response: ${e.message}")
        }

    private fun errorMap(e: Exception): Map<String, Any?> =
        mapOf("ok" to false, "error" to (e.message ?: e.toString()))

    /** [MethodChannel.Result] may only be used on the main thread. */
    private fun deliver(result: MethodChannel.Result, payload: Map<String, Any?>) {
        scope.launch(Dispatchers.Main) { result.success(payload) }
    }

    private fun jsonToJava(value: Any?): Any? = when (value) {
        null -> null
        is JSONObject -> value.keys().asSequence().associateWith { key -> jsonToJava(value.get(key)) }
        is JSONArray -> (0 until value.length()).map { jsonToJava(value.get(it)) }
        is String, is Boolean, is Int, is Long, is Double -> value
        else -> value.toString()
    }

    override fun onResume() {
        super.onResume()
        TvMediaService.appInForeground = true
        // Android may freeze the process (and silently kill the Apple TV
        // socket) while backgrounded — let the Python bridge probe/revive.
        scope.launch(Dispatchers.IO) {
            runCatching { pyModule?.callAttr("on_foreground") }
        }
    }

    override fun onPause() {
        TvMediaService.appInForeground = false
        super.onPause()
    }

    /**
     * Intercept hardware volume keys while the TV tab is active and
     * connected: forward them to Dart (-> pyatv volume_up/down) and consume
     * them so the phone's own volume does not change.
     */
    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
        if (captureVolumeKeys &&
            (event.keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP ||
                event.keyCode == android.view.KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (event.action == android.view.KeyEvent.ACTION_DOWN) {
                val direction =
                    if (event.keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP) "up" else "down"
                channel?.invokeMethod("volumeKey", direction)
            }
            return true // consume: the phone volume must not change
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onDestroy() {
        scope.launch(Dispatchers.IO) {
            runCatching { pyModule?.callAttr("shutdown") }
        }
        synchronized(this) {
            multicastLock?.let { if (it.isHeld) it.release() }
            multicastLock = null
        }
        super.onDestroy()
    }
}

/** Called from Python (Chaquopy) on a Python thread; hops to the main thread for Flutter. */
class EventForwarder(private val channel: MethodChannel) {
    private val handler = Handler(Looper.getMainLooper())

    fun onEvent(json: String) {
        handler.post { channel.invokeMethod("onEvent", json) }
    }
}
