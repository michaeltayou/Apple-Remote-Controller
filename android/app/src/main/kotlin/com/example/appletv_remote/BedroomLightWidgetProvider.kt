package com.example.appletv_remote

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.widget.RemoteViews
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/** LockStar / home-screen controls for the HA-backed bedroom Lexman bulb. */
class BedroomLightWidgetProvider : AppWidgetProvider() {
    companion object {
        private const val ACTION_ON = "com.example.appletv_remote.widget.BEDROOM_ON"
        private const val ACTION_OFF = "com.example.appletv_remote.widget.BEDROOM_OFF"
        private const val ACTION_NIGHT = "com.example.appletv_remote.widget.BEDROOM_NIGHT"
        private const val ACTION_DAY = "com.example.appletv_remote.widget.BEDROOM_DAY"
        private const val ACTION_NET_CHANGED =
            "com.example.appletv_remote.widget.BEDROOM_NET_CHANGED"

        private const val PREFS_NAME = "tv_media_state"
        private const val KEY_MODE = "bedroom_light_mode"
        private const val REQ_NET = 92
        private val executor = Executors.newSingleThreadExecutor()

        private data class HaConfig(val base: String, val token: String, val entity: String)

        private fun haConfig(context: Context): HaConfig? {
            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences", Context.MODE_PRIVATE
            )
            val base = prefs.getString("flutter.ha_base_url", null)
                ?.trimEnd('/')?.takeIf { it.isNotEmpty() } ?: return null
            val token = prefs.getString("flutter.ha_token", null)
                ?.takeIf { it.isNotEmpty() } ?: return null
            val entity = prefs.getString("flutter.ha_bedroom_light_entity_id", null)
                ?.takeIf { it.isNotEmpty() } ?: "light.lexman_bulb"
            return HaConfig(base, token, entity)
        }

        private fun isReachable(context: Context): Boolean {
            val config = haConfig(context) ?: return false
            val host = runCatching { URL(config.base).host }.getOrNull() ?: return false
            return TvMediaService.isOnHomeWifi(context, host)
        }

        private fun networkPendingIntent(context: Context): PendingIntent {
            val intent = Intent(ACTION_NET_CHANGED)
                .setComponent(ComponentName(context, BedroomLightWidgetProvider::class.java))
                .setPackage(context.packageName)
            return PendingIntent.getBroadcast(
                context,
                REQ_NET,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun registerNetworkMonitor(context: Context) {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE)
                as? ConnectivityManager ?: return
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .build()
            val pendingIntent = networkPendingIntent(context)
            runCatching { cm.unregisterNetworkCallback(pendingIntent) }
            runCatching { cm.registerNetworkCallback(request, pendingIntent) }
        }

        private fun unregisterNetworkMonitor(context: Context) {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE)
                as? ConnectivityManager ?: return
            runCatching { cm.unregisterNetworkCallback(networkPendingIntent(context)) }
        }

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, BedroomLightWidgetProvider::class.java)
            )
            ids.forEach { id -> updateWidget(context, manager, id) }
        }

        private fun refreshFromHa(context: Context) {
            executor.execute {
                fetchMode(context)?.let { mode ->
                    context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit().putString(KEY_MODE, mode).apply()
                }
                updateAll(context)
            }
        }

        private fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            id: Int,
        ) {
            val mode = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_MODE, "off") ?: "off"
            val reachable = isReachable(context)
            val views = RemoteViews(context.packageName, R.layout.widget_bedroom_light).apply {
                val title = when {
                    !reachable -> "Bedroom • Unavailable"
                    mode == "night" -> "Bedroom • Night"
                    mode == "day" -> "Bedroom • Day"
                    mode == "on" -> "Bedroom • On"
                    else -> "Bedroom • Off"
                }
                setTextViewText(R.id.bedroom_widget_title, title)

                val ids = listOf(
                    R.id.bedroom_widget_on,
                    R.id.bedroom_widget_off,
                    R.id.bedroom_widget_night,
                    R.id.bedroom_widget_day,
                )
                ids.forEach { setTextColor(it, if (reachable) 0xFFFFFFFF.toInt() else 0x80FFFFFF.toInt()) }
                setInt(
                    R.id.bedroom_widget_on,
                    "setBackgroundResource",
                    if (mode == "on") R.drawable.lamp_btn_on_bg else R.drawable.volume_btn_bg,
                )
                setInt(
                    R.id.bedroom_widget_off,
                    "setBackgroundResource",
                    if (mode == "off") R.drawable.lamp_btn_on_bg else R.drawable.volume_btn_bg,
                )
                setInt(
                    R.id.bedroom_widget_night,
                    "setBackgroundResource",
                    if (mode == "night") R.drawable.lamp_btn_on_bg else R.drawable.volume_btn_bg,
                )
                setInt(
                    R.id.bedroom_widget_day,
                    "setBackgroundResource",
                    if (mode == "day") R.drawable.lamp_btn_on_bg else R.drawable.volume_btn_bg,
                )
                setOnClickPendingIntent(R.id.bedroom_widget_on, actionIntent(context, ACTION_ON))
                setOnClickPendingIntent(R.id.bedroom_widget_off, actionIntent(context, ACTION_OFF))
                setOnClickPendingIntent(R.id.bedroom_widget_night, actionIntent(context, ACTION_NIGHT))
                setOnClickPendingIntent(R.id.bedroom_widget_day, actionIntent(context, ACTION_DAY))
            }
            manager.updateAppWidget(id, views)
        }

        private fun actionIntent(context: Context, action: String): PendingIntent {
            val intent = Intent(action)
                .setComponent(ComponentName(context, BedroomLightWidgetProvider::class.java))
                .setPackage(context.packageName)
            return PendingIntent.getBroadcast(
                context,
                action.hashCode(),
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun applyMode(context: Context, mode: String) {
            if (!isReachable(context)) {
                updateAll(context)
                return
            }
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit().putString(KEY_MODE, mode).apply()
            updateAll(context)

            executor.execute {
                val success = when (mode) {
                    "off" -> callService(context, "turn_off", emptyMap())
                    "on" -> callService(context, "turn_on", emptyMap())
                    "night" -> callService(
                        context,
                        "turn_on",
                        mapOf("effect" to "Night"),
                    )
                    "day" -> callService(
                        context,
                        "turn_on",
                        mapOf("effect" to "Daylight"),
                    )
                    else -> false
                }
                if (!success) {
                    context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit().putString(KEY_MODE, "off").apply()
                }
                updateAll(context)
            }
        }

        private fun callService(
            context: Context,
            service: String,
            values: Map<String, String>,
        ): Boolean {
            return try {
                val config = haConfig(context) ?: return false
                val body = JSONObject().put("entity_id", config.entity)
                values.forEach { (key, value) -> body.put(key, value) }
                val connection =
                    (URL("${config.base}/api/services/light/$service")
                        .openConnection() as HttpURLConnection).apply {
                        requestMethod = "POST"
                        setRequestProperty("Authorization", "Bearer ${config.token}")
                        setRequestProperty("Content-Type", "application/json")
                        doOutput = true
                        connectTimeout = 4000
                        readTimeout = 5000
                    }
                connection.outputStream.bufferedWriter().use { it.write(body.toString()) }
                val success = connection.responseCode in 200..299
                connection.disconnect()
                success
            } catch (_: Exception) {
                false
            }
        }

        private fun fetchMode(context: Context): String? {
            return try {
                val config = haConfig(context) ?: return null
                val connection =
                    (URL("${config.base}/api/states/${config.entity}")
                        .openConnection() as HttpURLConnection).apply {
                        setRequestProperty("Authorization", "Bearer ${config.token}")
                        connectTimeout = 4000
                        readTimeout = 5000
                    }
                if (connection.responseCode != 200) {
                    connection.disconnect()
                    return null
                }
                val json = JSONObject(
                    connection.inputStream.bufferedReader().use { it.readText() }
                )
                connection.disconnect()
                if (json.optString("state") != "on") return "off"
                when (json.optJSONObject("attributes")?.optString("effect")) {
                    "Night" -> "night"
                    "Daylight" -> "day"
                    else -> "on"
                }
            } catch (_: Exception) {
                null
            }
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        registerNetworkMonitor(context)
        appWidgetIds.forEach { updateWidget(context, appWidgetManager, it) }
        refreshFromHa(context)
    }

    override fun onEnabled(context: Context) {
        registerNetworkMonitor(context)
        updateAll(context)
        refreshFromHa(context)
    }

    override fun onDisabled(context: Context) {
        unregisterNetworkMonitor(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_ON -> applyMode(context, "on")
            ACTION_OFF -> applyMode(context, "off")
            ACTION_NIGHT -> applyMode(context, "night")
            ACTION_DAY -> applyMode(context, "day")
            ACTION_NET_CHANGED,
            Intent.ACTION_BOOT_COMPLETED -> {
                registerNetworkMonitor(context)
                refreshFromHa(context)
            }
        }
    }
}
