package com.example.appletv_remote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.SystemClock
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.media.app.NotificationCompat.MediaStyle
import com.chaquo.python.PyObject
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/**
 * Foreground media service that exposes the Apple TV in Android's
 * notification shade (Spotify-style media card) + lockscreen + Bluetooth
 * headset buttons.
 *
 * Compact card buttons: Previous, Play/Pause, Next. Expanded actions add
 * Volume −, Volume + and Sleep. State is synced from Flutter AND polled
 * directly from Python every 4 s so play/pause, artwork and the timeline stay
 * accurate even when the Flutter UI is backgrounded or frozen by the OS.
 */
class TvMediaService : android.app.Service() {

    companion object {
        // v2 channel: DEFAULT importance so the rows show on the lock screen.
        // Channel settings can't change once created, hence a new ID
        // (still silent — no sound is configured).
        const val CHANNEL_ID = "tv_media_v2"
        const val NOTIF_ID = 42
        const val VOLUME_NOTIF_ID = 43
        const val LAMP_NOTIF_ID = 44
        const val ACTION_START = "com.example.appletv_remote.media.START"
        const val ACTION_STOP = "com.example.appletv_remote.media.STOP"
        const val ACTION_CMD = "com.example.appletv_remote.media.CMD"
        const val ACTION_UPDATE = "com.example.appletv_remote.media.UPDATE"
        const val ACTION_DISMISSED = "com.example.appletv_remote.media.DISMISSED"
        const val ACTION_VOLUME_DISMISSED = "com.example.appletv_remote.media.VOLUME_DISMISSED"
        const val ACTION_LAMP_DISMISSED = "com.example.appletv_remote.media.LAMP_DISMISSED"
        const val EXTRA_CMD = "cmd"
        const val EXTRA_CONNECTED = "connected"
        const val EXTRA_PLAYING = "playing"
        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE = "subtitle"
        const val EXTRA_POSITION_MS = "position_ms"
        const val EXTRA_DURATION_MS = "duration_ms"
        const val EXTRA_PICTURE_URL = "picture_url"
        const val EXTRA_HA_TOKEN = "ha_token"
        const val EXTRA_HA_URL = "ha_url"
        const val EXTRA_LAMP_ENTITY = "lamp_entity"
        const val EXTRA_LAST_DEVICE = "last_device"
        const val EXTRA_DEVICE_HOST = "device_host"

        private const val PREFS_NAME = "tv_media_state"
        private const val KEY_DISMISSED = "dismissed"

        @Volatile var appInForeground: Boolean = false

        fun isDismissed(context: Context): Boolean =
            context.getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
                .getBoolean(KEY_DISMISSED, false)

        fun setDismissed(context: Context, value: Boolean) {
            context.getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
                .edit().putBoolean(KEY_DISMISSED, value).apply()
        }

        /**
         * True only when the phone is on Wi-Fi AND on the same /24 subnet as
         * the Apple TV (default home LAN: 192.168.1.x). Uses the Wi-Fi IPv4
         * address so no location permission is needed to read the SSID.
         */
        fun isOnHomeWifi(context: Context, deviceHost: String?): Boolean {
            return try {
                val cm = context.getSystemService(ConnectivityManager::class.java)
                    ?: return false
                val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
                if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return false
                val phoneIp = wifiIpv4() ?: return false
                val prefix = subnetPrefix(deviceHost) ?: subnetPrefix(phoneIp) ?: return false
                phoneIp.substringBeforeLast('.') == prefix
            } catch (_: Exception) {
                false
            }
        }

        private fun subnetPrefix(ip: String?): String? {
            val parts = ip?.trim()?.split('.') ?: return null
            if (parts.size != 4 || parts.any { it.toIntOrNull() !in 0..255 }) return null
            return parts.take(3).joinToString(".")
        }

        private fun wifiIpv4(): String? {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
            for (ni in interfaces) {
                if (!ni.name.startsWith("wlan") && !ni.name.startsWith("swlan")) continue
                for (addr in ni.inetAddresses) {
                    if (!addr.isLoopbackAddress && addr is Inet4Address) {
                        return addr.hostAddress
                    }
                }
            }
            return null
        }
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val refreshing = AtomicBoolean(false)
    private var syncThread: HandlerThread? = null
    private var syncHandler: Handler? = null
    private var session: MediaSessionCompat? = null
    private var dismissReceiver: BroadcastReceiver? = null

    @Volatile private var connected = false
    @Volatile private var playing = false
    @Volatile private var title = "Apple TV Remote"
    @Volatile private var subtitle = "Not connected"
    @Volatile private var positionMs = 0L
    @Volatile private var durationMs = 0L
    @Volatile private var positionUpdatedAt = SystemClock.elapsedRealtime()
    @Volatile private var lastDevice: String? = null
    @Volatile private var deviceHost: String? = null
    @Volatile private var artBitmap: Bitmap? = null
    @Volatile private var lastArtUrl: String? = null
    @Volatile private var volumeDismissed = false
    @Volatile private var lampDismissed = false
    @Volatile private var haUrl: String? = null
    @Volatile private var haToken: String? = null
    @Volatile private var lampEntity = "switch.salon_lampe_chambre_lampe"
    @Volatile private var lampOn: Boolean? = null

    private val syncRunnable = object : Runnable {
        override fun run() {
            requestPythonRefresh()
            executor.execute { refreshLampState() }
            syncHandler?.postDelayed(this, 4000)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
        session = MediaSessionCompat(this, "TvMediaSession").apply {
            setCallback(object : MediaSessionCompat.Callback() {
                override fun onPlay() = onCommand("play_pause")
                override fun onPause() = onCommand("play_pause")
                override fun onSkipToNext() = onCommand("next")
                override fun onSkipToPrevious() = onCommand("prev")
                override fun onSeekTo(pos: Long) = onSeek(pos)
                override fun onCustomAction(action: String, extras: android.os.Bundle?) {
                    when (action) {
                        "vol_down" -> onCommand("volume_down")
                        "vol_up" -> onCommand("volume_up")
                        "power" -> onCommand("power")
                    }
                }
            })
            isActive = true
        }
        val prefs = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        lastDevice = prefs.getString("flutter.last_apple_tv_identifier", null)
        deviceHost = prefs.getString("flutter.last_apple_tv_host", null)
        prefs.getString("flutter.ha_base_url", null)?.let { haUrl = it.trimEnd('/') }
        prefs.getString("flutter.ha_token", null)?.let { haToken = it }
        prefs.getString("flutter.ha_lamp_entity_id", null)
            ?.takeIf { it.isNotEmpty() }?.let { lampEntity = it }
        // Start from the last persisted lamp state so the notification label
        // matches the widget before the first HA poll.
        lampOn = getSharedPreferences(LampWidgetProvider.PREFS_NAME, MODE_PRIVATE)
            .getBoolean(LampWidgetProvider.KEY_LAMP_ON, false)

        dismissReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == ACTION_VOLUME_DISMISSED) {
                    volumeDismissed = true
                    return
                }
                if (intent?.action == ACTION_LAMP_DISMISSED) {
                    lampDismissed = true
                    return
                }
                if (intent?.action != ACTION_DISMISSED) return
                // Swiping the card away always dismisses it and stops the
                // service until the app is reopened (or a headset/media button).
                setDismissed(this@TvMediaService, true)
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        ContextCompat.registerReceiver(
            this,
            dismissReceiver,
            IntentFilter().apply {
                addAction(ACTION_DISMISSED)
                addAction(ACTION_VOLUME_DISMISSED)
                addAction(ACTION_LAMP_DISMISSED)
            },
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )

        syncThread = HandlerThread("tv-media-sync").also { it.start() }
        syncHandler = Handler(syncThread!!.looper).also {
            it.postDelayed(syncRunnable, 4000)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                setDismissed(this, false)
                volumeDismissed = false
                lampDismissed = false
            }
            ACTION_CMD -> {
                setDismissed(this, false)
                val cmd = intent.getStringExtra(EXTRA_CMD) ?: return START_NOT_STICKY
                if (cmd == "lamp_toggle") {
                    onLampToggle()
                } else {
                    onCommand(cmd)
                }
            }
            ACTION_UPDATE -> {
                if (isDismissed(this)) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                val wasPlaying = playing
                connected = intent.getBooleanExtra(EXTRA_CONNECTED, connected)
                playing = intent.getBooleanExtra(EXTRA_PLAYING, playing)
                title = intent.getStringExtra(EXTRA_TITLE) ?: title
                subtitle = intent.getStringExtra(EXTRA_SUBTITLE) ?: subtitle
                durationMs = intent.getLongExtra(EXTRA_DURATION_MS, durationMs)
                lastDevice = intent.getStringExtra(EXTRA_LAST_DEVICE) ?: lastDevice
                deviceHost = intent.getStringExtra(EXTRA_DEVICE_HOST) ?: deviceHost
                intent.getStringExtra(EXTRA_HA_URL)?.let { haUrl = it.trimEnd('/') }
                intent.getStringExtra(EXTRA_HA_TOKEN)?.let { haToken = it }
                intent.getStringExtra(EXTRA_LAMP_ENTITY)?.takeIf { it.isNotEmpty() }?.let { lampEntity = it }
                // Config may have changed — keep the widget in sync (reachability,
                // labels) even before the next HA poll.
                LampWidgetProvider.updateAll(this)
                if (durationMs > 0) {
                    val incoming = intent.getLongExtra(EXTRA_POSITION_MS, positionMs)
                    val live = currentPositionMs()
                    // Ignore small backwards jumps from a cached HA poll while playing.
                    positionMs = if (wasPlaying && playing && incoming < live &&
                        live - incoming < 4000
                    ) {
                        live
                    } else {
                        incoming
                    }
                    positionUpdatedAt = SystemClock.elapsedRealtime()
                }
                syncArtwork(intent.getStringExtra(EXTRA_PICTURE_URL), intent.getStringExtra(EXTRA_HA_TOKEN))
                startForegroundWithNotification()
                return START_NOT_STICKY
            }
        }
        startForegroundWithNotification()
        requestPythonRefresh()
        return START_NOT_STICKY
    }

    private fun currentPositionMs(): Long {
        if (!playing) return positionMs
        val live = positionMs + (SystemClock.elapsedRealtime() - positionUpdatedAt)
        return if (durationMs > 0) minOf(live, durationMs) else live
    }

    private fun ensurePython(): PyObject {
        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(applicationContext))
        }
        return Python.getInstance().getModule("atv_bridge").also { mod ->
            mod.callAttr("set_files_dir", filesDir.absolutePath)
        }
    }

    private fun requestPythonRefresh() {
        if (!refreshing.compareAndSet(false, true)) return
        executor.execute {
            try {
                refreshFromPython()
            } finally {
                refreshing.set(false)
            }
        }
    }

    private fun onCommand(cmd: String) {
        executor.execute {
            try {
                val py = ensurePython()
                val state = JSONObject(py.callAttr("get_state").toString())
                if (!state.optBoolean("connected")) {
                    lastDevice?.let { py.callAttr("ensure_connected", it) }
                }
                when (cmd) {
                    "play_pause" -> py.callAttr("send_command", "play_pause")
                    "next" -> py.callAttr("send_command", "next")
                    "prev" -> py.callAttr("send_command", "previous")
                    "volume_down" -> py.callAttr("send_command", "volume_down")
                    "volume_up" -> py.callAttr("send_command", "volume_up")
                    "power" -> py.callAttr("send_command", "power_off")
                }
                Thread.sleep(600)
                refreshFromPython()
            } catch (_: Exception) {
                // Keep the notification alive even if a command fails.
            }
        }
    }

    private fun onLampToggle() {
        val targetOn = !(lampOn ?: false)
        lampOn = targetOn // optimistic update for the notification
        // Single command path: HA POST + persist + widget update + confirm.
        LampWidgetProvider.setLampPower(this, targetOn)
        updateSessionAndNotification()
    }

    private fun refreshLampState() {
        if (haUrl == null || haToken == null) return
        if (!isOnHomeWifi(this, deviceHost)) return
        val newOn = LampWidgetProvider.fetchLampState(this) ?: return
        if (newOn != lampOn) {
            lampOn = newOn
            getSharedPreferences(LampWidgetProvider.PREFS_NAME, MODE_PRIVATE)
                .edit().putBoolean(LampWidgetProvider.KEY_LAMP_ON, newOn).apply()
            updateSessionAndNotification()
            LampWidgetProvider.updateAll(this)
        }
    }

    private fun onSeek(posMs: Long) {
        executor.execute {
            try {
                val py = ensurePython()
                py.callAttr("set_position", (posMs / 1000).toInt())
                Thread.sleep(600)
                refreshFromPython()
            } catch (_: Exception) {
            }
        }
    }

    private fun refreshFromPython() {
        if (!isOnHomeWifi(this, deviceHost)) {
            connected = false
            playing = false
            artBitmap = null
            lastArtUrl = null
            updateSessionAndNotification()
            return
        }
        try {
            val py = ensurePython()
            var state = JSONObject(py.callAttr("get_state").toString())
            if (!state.optBoolean("connected") && !lastDevice.isNullOrEmpty()) {
                py.callAttr("ensure_connected", lastDevice)
                state = JSONObject(py.callAttr("get_state").toString())
            }
            connected = state.optBoolean("connected")
            if (!connected) {
                playing = false
                updateSessionAndNotification()
                return
            }
            val np = JSONObject(py.callAttr("now_playing").toString())
            if (np.optBoolean("ok")) {
                np.optString("title").takeIf { it.isNotEmpty() && it != "null" }?.let { title = it }
                val show = listOf(np.optString("showName"), np.optString("artist"))
                    .firstOrNull { it.isNotEmpty() && it != "null" && it != title }
                val app = np.optString("appName").takeIf { it.isNotEmpty() && it != "null" }
                subtitle = listOfNotNull(show, app).joinToString(" · ").ifEmpty { subtitle }
                playing = np.optString("state") == "Playing"
                val posSec = np.optInt("position", -1)
                if (posSec >= 0) {
                    val incoming = posSec * 1000L
                    val live = currentPositionMs()
                    // HA/pyatv polls can lag a couple of seconds — don't jump back.
                    positionMs = if (playing && incoming < live && live - incoming < 4000) {
                        live
                    } else {
                        incoming
                    }
                    positionUpdatedAt = SystemClock.elapsedRealtime()
                }
                val totalSec = np.optInt("totalTime", -1)
                if (totalSec >= 0) durationMs = totalSec * 1000L
                updateSessionAndNotification()
            } else {
                playing = false
                updateSessionAndNotification()
            }
        } catch (_: Exception) {
        }
    }

    private fun syncArtwork(artUrl: String?, token: String?) {
        if (artUrl == lastArtUrl) return
        lastArtUrl = artUrl
        if (artUrl == null) {
            artBitmap = null
            return
        }
        if (token == null) return
        executor.execute {
            try {
                val conn = (URL(artUrl).openConnection() as HttpURLConnection).apply {
                    setRequestProperty("Authorization", "Bearer $token")
                    connectTimeout = 4000
                    readTimeout = 4000
                }
                val bmp = BitmapFactory.decodeStream(conn.inputStream)
                if (bmp != null && artUrl == lastArtUrl) {
                    artBitmap = bmp
                    updateSessionAndNotification()
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun startForegroundWithNotification() {
        updateSessionAndNotification()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                NOTIF_ID,
                buildNotification(),
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIF_ID, buildNotification())
        }
    }

    private fun updateSessionAndNotification() {
        val s = session ?: return
        val metadata = MediaMetadataCompat.Builder()
            .putString(MediaMetadataCompat.METADATA_KEY_TITLE, title)
            .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, subtitle)
            .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, durationMs)
        val art = artBitmap
        if (art != null) {
            metadata.putBitmap(MediaMetadataCompat.METADATA_KEY_ALBUM_ART, art)
            metadata.putBitmap(MediaMetadataCompat.METADATA_KEY_ART, art)
            metadata.putBitmap(MediaMetadataCompat.METADATA_KEY_DISPLAY_ICON, art)
        }
        s.setMetadata(metadata.build())

        val actions = PlaybackStateCompat.ACTION_PLAY or
            PlaybackStateCompat.ACTION_PAUSE or
            PlaybackStateCompat.ACTION_PLAY_PAUSE or
            PlaybackStateCompat.ACTION_SKIP_TO_NEXT or
            PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS or
            PlaybackStateCompat.ACTION_SEEK_TO or
            PlaybackStateCompat.ACTION_STOP

        s.setPlaybackState(
            PlaybackStateCompat.Builder()
                .setState(
                    if (playing) PlaybackStateCompat.STATE_PLAYING else PlaybackStateCompat.STATE_PAUSED,
                    currentPositionMs(),
                    if (playing) 1.0f else 0.0f,
                    positionUpdatedAt,
                )
                .setActions(actions)
                .build()
        )
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIF_ID, buildNotification())
        if (!isDismissed(this) && !volumeDismissed) {
            nm.notify(VOLUME_NOTIF_ID, buildVolumeNotification())
        }
        if (!isDismissed(this) && !lampDismissed && haUrl != null && haToken != null) {
            nm.notify(LAMP_NOTIF_ID, buildLampNotification())
        }
    }

    /** Companion row to switch the ESPHome lamp on/off via Home Assistant. */
    private fun buildLampNotification(): Notification {
        val openApp = PendingIntent.getActivity(
            this,
            0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val views = android.widget.RemoteViews(packageName, R.layout.notification_lamp).apply {
            setTextViewText(
                R.id.lamp_status,
                when (lampOn) {
                    true -> "On — tap bulb to turn off"
                    false -> "Off — tap bulb to turn on"
                    null -> "Tap bulb to toggle"
                },
            )
            setInt(
                R.id.btn_lamp_power,
                "setBackgroundResource",
                if (lampOn == true) R.drawable.lamp_btn_on_bg else R.drawable.volume_btn_bg,
            )
            setOnClickPendingIntent(R.id.btn_lamp_power, cmdPendingIntent("lamp_toggle"))
        }
        val dismiss = PendingIntent.getBroadcast(
            this,
            2,
            Intent(ACTION_LAMP_DISMISSED).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val statusText = when (lampOn) {
            true -> "On — tap to turn off"
            false -> "Off — tap to turn on"
            null -> "Tap to toggle"
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Bedside lamp")
            .setContentText(statusText)
            .setContentIntent(openApp)
            .setDeleteIntent(dismiss)
            // Standard action button: this is what makes the toggle usable
            // from the lock screen (One UI renders actions on the lockscreen).
            .addAction(
                R.drawable.ic_lightbulb,
                if (lampOn == true) "Turn off" else "Turn on",
                cmdPendingIntent("lamp_toggle"),
            )
            .setCustomContentView(views)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setOngoing(false)
            .setShowWhen(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()
    }

    /** Companion bar so One UI's 3-button media card still has volume keys. */
    private fun buildVolumeNotification(): Notification {
        val openApp = PendingIntent.getActivity(
            this,
            0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val views = android.widget.RemoteViews(packageName, R.layout.notification_volume).apply {
            setTextViewText(R.id.volume_subtitle, if (connected) subtitle else "Not connected")
            setOnClickPendingIntent(R.id.btn_vol_down, cmdPendingIntent("volume_down"))
            setOnClickPendingIntent(R.id.btn_vol_up, cmdPendingIntent("volume_up"))
            setOnClickPendingIntent(R.id.btn_sleep, cmdPendingIntent("power"))
        }
        val dismiss = PendingIntent.getBroadcast(
            this,
            1,
            Intent(ACTION_VOLUME_DISMISSED).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Apple TV volume")
            .setContentIntent(openApp)
            .setDeleteIntent(dismiss)
            .setCustomContentView(views)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setOngoing(false)
            .setShowWhen(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()
    }

    private fun cmdPendingIntent(cmd: String): PendingIntent {
        val i = Intent(this, TvMediaService::class.java)
            .setAction(ACTION_CMD)
            .putExtra(EXTRA_CMD, cmd)
        return PendingIntent.getService(
            this,
            cmd.hashCode(),
            i,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun buildNotification(): Notification {
        val openApp = PendingIntent.getActivity(
            this,
            0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val dismiss = PendingIntent.getBroadcast(
            this,
            0,
            Intent(ACTION_DISMISSED).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val playIcon =
            if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        val playLabel = if (playing) "Pause" else "Play"

        val style = MediaStyle()
            .setMediaSession(session?.sessionToken)
            .setShowActionsInCompactView(0, 1, 2)

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(if (connected) subtitle else "Not connected — tap to open")
            .setLargeIcon(artBitmap)
            .setContentIntent(openApp)
            .setDeleteIntent(dismiss)
            .setStyle(style)
            .setOngoing(playing && appInForeground)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .addAction(
                NotificationCompat.Action.Builder(
                    android.R.drawable.ic_media_previous, "Previous", cmdPendingIntent("prev")
                ).build(),
            )
            .addAction(
                NotificationCompat.Action.Builder(
                    playIcon, playLabel, cmdPendingIntent("play_pause")
                ).build(),
            )
            .addAction(
                NotificationCompat.Action.Builder(
                    R.drawable.ic_lightbulb,
                    if (lampOn == true) "Lamp off" else "Lamp on",
                    cmdPendingIntent("lamp_toggle"),
                ).build(),
            )
            .addAction(
                NotificationCompat.Action.Builder(
                    android.R.drawable.ic_media_next, "Next", cmdPendingIntent("next")
                ).build(),
            )
            .addAction(
                NotificationCompat.Action.Builder(
                    R.drawable.ic_volume_down, "Volume −", cmdPendingIntent("volume_down")
                ).build(),
            )
            .addAction(
                NotificationCompat.Action.Builder(
                    R.drawable.ic_volume_up, "Volume +", cmdPendingIntent("volume_up")
                ).build(),
            )
            .addAction(
                NotificationCompat.Action.Builder(
                    R.drawable.ic_power, "Sleep", cmdPendingIntent("power")
                ).build(),
            )
            .build()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Apple TV controls",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Now playing and Apple TV controls"
                setShowBadge(false)
                // Stay silent: the rows are informational, not alerts.
                setSound(null, null)
            }
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    override fun onDestroy() {
        syncHandler?.removeCallbacksAndMessages(null)
        syncThread?.quitSafely()
        syncThread = null
        syncHandler = null
        dismissReceiver?.let { runCatching { unregisterReceiver(it) } }
        dismissReceiver = null
        executor.shutdownNow()
        session?.release()
        session = null
        getSystemService(NotificationManager::class.java)?.cancel(VOLUME_NOTIF_ID)
        getSystemService(NotificationManager::class.java)?.cancel(LAMP_NOTIF_ID)
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
