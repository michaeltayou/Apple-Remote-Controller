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

/**
 * Home-screen / LockStar lock-screen widget with two interactive buttons:
 * ON and OFF for the bedside (ESPHome) lamp.
 *
 * Taps arrive here as explicit broadcasts (delivered even while the phone is
 * locked — no unlock, no app UI). The command goes straight to Home
 * Assistant (`switch/<lampEntityId>`); the foreground media service is NOT
 * required. HA URL/token/entity are read from FlutterSharedPreferences (the
 * values the app already stores on the phone).
 *
 * Add it to the lock screen via Good Lock → LockStar → widget picker.
 */
class LampWidgetProvider : AppWidgetProvider() {

    companion object {
        const val ACTION_LAMP_ON = "com.example.appletv_remote.widget.LAMP_ON"
        const val ACTION_LAMP_OFF = "com.example.appletv_remote.widget.LAMP_OFF"
        const val PREFS_NAME = "tv_media_state"
        const val KEY_LAMP_ON = "lamp_on"
        private val executor = Executors.newSingleThreadExecutor()

        /** Push the current (persisted) lamp state into every widget instance. */
        fun updateAll(context: Context) {
            val awm = AppWidgetManager.getInstance(context) ?: return
            val ids = awm.getAppWidgetIds(
                ComponentName(context, LampWidgetProvider::class.java)
            )
            for (id in ids) updateWidget(context, awm, id)
        }

        private fun updateWidget(context: Context, awm: AppWidgetManager, id: Int) {
            val on = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_LAMP_ON, false)
            val views = RemoteViews(context.packageName, R.layout.widget_lamp).apply {
                setTextViewText(
                    R.id.widget_title,
                    if (on) "Lamp • On" else "Lamp • Off",
                )
                setInt(
                    R.id.widget_btn_on,
                    "setBackgroundResource",
                    if (on) R.drawable.lamp_btn_on_bg else R.drawable.volume_btn_bg,
                )
                setInt(
                    R.id.widget_btn_off,
                    "setBackgroundResource",
                    R.drawable.volume_btn_bg,
                )
                setOnClickPendingIntent(
                    R.id.widget_btn_on,
                    actionPendingIntent(context, ACTION_LAMP_ON),
                )
                setOnClickPendingIntent(
                    R.id.widget_btn_off,
                    actionPendingIntent(context, ACTION_LAMP_OFF),
                )
            }
            awm.updateAppWidget(id, views)
        }

        private fun actionPendingIntent(context: Context, action: String): PendingIntent {
            val i = Intent(action)
                .setComponent(ComponentName(context, LampWidgetProvider::class.java))
                .setPackage(context.packageName)
            return PendingIntent.getBroadcast(
                context,
                action.hashCode(),
                i,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /** Lamp command used by the widget AND the media service (single path). */
        fun setLampPower(context: Context, on: Boolean) {
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit().putBoolean(KEY_LAMP_ON, on).apply()
            updateAll(context)
            executor.execute {
                haSwitch(context, on)
                // Confirm the real state shortly after HA applies it.
                Thread.sleep(1500)
                fetchLampState(context)?.let { real ->
                    context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit().putBoolean(KEY_LAMP_ON, real).apply()
                }
                updateAll(context)
            }
        }

        fun haConfig(context: Context): Triple<String, String, String>? {
            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences", Context.MODE_PRIVATE
            )
            val base = prefs.getString("flutter.ha_base_url", null)?.trimEnd('/')
                ?: return null
            val token = prefs.getString("flutter.ha_token", null) ?: return null
            val entity = prefs.getString("flutter.ha_lamp_entity_id", null)
                ?.takeIf { it.isNotEmpty() }
                ?: "switch.salon_lampe_chambre_lampe"
            return Triple(base, token, entity)
        }

        private fun haSwitch(context: Context, on: Boolean) {
            try {
                val (base, token, entity) = haConfig(context) ?: return
                val service = if (on) "turn_on" else "turn_off"
                val conn =
                    (URL("$base/api/services/switch/$service").openConnection() as HttpURLConnection).apply {
                        requestMethod = "POST"
                        setRequestProperty("Authorization", "Bearer $token")
                        setRequestProperty("Content-Type", "application/json")
                        doOutput = true
                        connectTimeout = 4000
                        readTimeout = 5000
                    }
                conn.outputStream.bufferedWriter().use {
                    it.write(JSONObject().put("entity_id", entity).toString())
                }
                runCatching { conn.responseCode }
                conn.disconnect()
            } catch (_: Exception) {
            }
        }

        fun fetchLampState(context: Context): Boolean? {
            return try {
                val (base, token, entity) = haConfig(context) ?: return null
                val conn =
                    (URL("$base/api/states/$entity").openConnection() as HttpURLConnection).apply {
                        setRequestProperty("Authorization", "Bearer $token")
                        connectTimeout = 3000
                        readTimeout = 3000
                    }
                val state = if (conn.responseCode == 200) {
                    JSONObject(
                        conn.inputStream.bufferedReader().use { it.readText() }
                    ).optString("state")
                } else {
                    null
                }
                conn.disconnect()
                when (state) {
                    "on" -> true
                    "off" -> false
                    else -> null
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
        for (id in appWidgetIds) updateWidget(context, appWidgetManager, id)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_LAMP_ON -> setLampPower(context, true)
            ACTION_LAMP_OFF -> setLampPower(context, false)
        }
    }
}
