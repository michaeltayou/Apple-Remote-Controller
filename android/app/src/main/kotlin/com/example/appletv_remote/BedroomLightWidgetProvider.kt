package com.example.appletv_remote

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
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
        private const val PREFS_NAME = "tv_media_state"
        private const val KEY_MODE = "bedroom_light_mode"
        private const val KEY_UNAVAILABLE = "bedroom_light_unavailable"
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
            // light.lexman_bulb is now the ZIGBEE-backed entity (renamed in
            // HA's entity registry from light.adeo_zbek_2) - the id never
            // changed on phones, so no app reconfiguration was needed.
            val entity = prefs.getString("flutter.ha_bedroom_light_entity_id", null)
                ?.takeIf { it.isNotEmpty() } ?: "light.lexman_bulb"
            return HaConfig(base, token, entity)
        }

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, BedroomLightWidgetProvider::class.java)
            )
            ids.forEach { id -> updateWidget(context, manager, id) }
        }

        private fun refreshFromHa(context: Context, pending: PendingResult) {
            executor.execute {
                try {
                    val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    val mode = fetchMode(context)
                    prefs.edit()
                        .putBoolean(KEY_UNAVAILABLE, mode == null)
                        .apply()
                    mode?.let { prefs.edit().putString(KEY_MODE, it).apply() }
                    updateAll(context)
                } finally {
                    pending.finish()
                }
            }
        }

        private fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            id: Int,
        ) {
            val mode = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_MODE, "off") ?: "off"
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val available = haConfig(context) != null &&
                !prefs.getBoolean(KEY_UNAVAILABLE, false)
            val views = RemoteViews(context.packageName, R.layout.widget_bedroom_light).apply {
                val title = when {
                    haConfig(context) == null -> "Bedroom • Set up Home Assistant"
                    !available -> "Bedroom • HA unavailable"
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
                ids.forEach {
                    setTextColor(
                        it,
                        if (available) 0xFFFFFFFF.toInt() else 0xBFFFFFFF.toInt(),
                    )
                }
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
            if (haConfig(context) == null) {
                context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit().putBoolean(KEY_UNAVAILABLE, true).apply()
                updateAll(context)
                return
            }
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_MODE, mode)
                .putBoolean(KEY_UNAVAILABLE, false)
                .apply()
            updateAll(context)

            // The Zigbee (ZHA) light exposes no scene effects — express the
            // moods with kelvin + brightness instead, which works on any
            // light entity (Zigbee now, BLE legacy included).
            val success = when (mode) {
                "off" -> callService(context, "turn_off", emptyMap())
                "on" -> callService(context, "turn_on", emptyMap())
                "night" -> callService(
                    context,
                    "turn_on",
                    mapOf("color_temp_kelvin" to 2700, "brightness_pct" to 8),
                )
                "day" -> callService(
                    context,
                    "turn_on",
                    mapOf("color_temp_kelvin" to 6500, "brightness_pct" to 100),
                )
                else -> false
            }
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (success) {
                val actualMode = fetchMode(context)
                prefs.edit().putBoolean(KEY_UNAVAILABLE, actualMode == null).apply()
                actualMode?.let { prefs.edit().putString(KEY_MODE, it).apply() }
            } else {
                // Keep the last requested mode visible and surface the API failure.
                // The old implementation falsely changed the widget to Off here.
                prefs.edit().putBoolean(KEY_UNAVAILABLE, true).apply()
            }
            updateAll(context)
        }

        private fun callService(
            context: Context,
            service: String,
            values: Map<String, Any>,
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
                val status = connection.responseCode
                if (status in 200..299) {
                    connection.inputStream?.close()
                    connection.disconnect()
                    true
                } else {
                    connection.errorStream?.close()
                    connection.disconnect()
                    false
                }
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
                val attrs = json.optJSONObject("attributes")
                val brightness = attrs?.optInt("brightness", 255) ?: 255
                val kelvin = attrs?.optInt("color_temp_kelvin") ?: 0
                return when {
                    // Zigbee moods: night = very dim + warm, day = full + cool.
                    brightness <= 40 && kelvin in 1..3500 -> "night"
                    brightness >= 225 && kelvin >= 5500 -> "day"
                    // Legacy BLE integration scene effects.
                    attrs?.optString("effect") == "Night" -> "night"
                    attrs?.optString("effect") == "Daylight" -> "day"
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
        appWidgetIds.forEach { updateWidget(context, appWidgetManager, it) }
        refreshFromHa(context, goAsync())
    }

    override fun onEnabled(context: Context) {
        updateAll(context)
        refreshFromHa(context, goAsync())
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val mode = when (intent.action) {
            ACTION_ON -> "on"
            ACTION_OFF -> "off"
            ACTION_NIGHT -> "night"
            ACTION_DAY -> "day"
            else -> null
        }
        if (mode != null) {
            val pending = goAsync()
            executor.execute {
                try {
                    applyMode(context, mode)
                } finally {
                    pending.finish()
                }
            }
        } else if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            refreshFromHa(context, goAsync())
        }
    }
}
