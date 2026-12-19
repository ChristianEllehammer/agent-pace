package com.christian.agentpace

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.io.File
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Native Android home-screen widget. Reads the zero-PII AgentPace app state written by the
 * Tauri shell and renders up to three accounts with session/weekly pace bars and reset times.
 */
class AgentPaceWidgetProvider : AppWidgetProvider() {
    companion object {
        const val ACTION_REFRESH = "com.christian.agentpace.ACTION_REFRESH"
        private const val PREFS_NAME = "agentpace_widget_state"
        private const val PREF_KEY = "state"

        private val PROVIDER_NAMES = mapOf(
            "codex" to "Codex",
            "claude" to "Claude",
            "antigravity" to "Antigravity",
            "gemini" to "Gemini",
            "copilot" to "Copilot",
            "cursor" to "Cursor",
            "windsurf" to "Windsurf",
            "openrouter" to "OpenRouter",
        )

        private val ROW_IDS = listOf(
            intArrayOf(R.id.row1_provider, R.id.row1_reset, R.id.row1_session, R.id.row1_weekly, R.id.row1_session_bar, R.id.row1_weekly_bar),
            intArrayOf(R.id.row2_provider, R.id.row2_reset, R.id.row2_session, R.id.row2_weekly, R.id.row2_session_bar, R.id.row2_weekly_bar),
            intArrayOf(R.id.row3_provider, R.id.row3_reset, R.id.row3_session, R.id.row3_weekly, R.id.row3_session_bar, R.id.row3_weekly_bar),
        )
        private val ROW_CONTAINERS = intArrayOf(R.id.row1, R.id.row2, R.id.row3)

        @JvmStatic
        fun refreshAllFromRust(context: Context) {
            refreshAll(context)
        }

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(context, AgentPaceWidgetProvider::class.java))
            for (id in ids) updateWidget(context, manager, id)
        }

        private fun findStateFile(context: Context): File? {
            val dataDir = File(context.applicationInfo.dataDir)
            val candidates = listOf(
                File(context.filesDir, "agentpace-state.json"),
                File(context.filesDir, "com.christian.agentpace/agentpace-state.json"),
                File(dataDir, "files/agentpace-state.json"),
                File(dataDir, "files/com.christian.agentpace/agentpace-state.json"),
                File(dataDir, "app_agentpace/agentpace-state.json"),
                File(dataDir, "cache/agentpace-state.json"),
            )
            candidates.firstOrNull { it.isFile && it.length() in 1..2_097_152 }?.let { return it }

            val queue = ArrayDeque<Pair<File, Int>>()
            queue.add(dataDir to 0)
            while (queue.isNotEmpty()) {
                val (dir, depth) = queue.removeFirst()
                if (depth > 3) continue
                val children = dir.listFiles() ?: continue
                for (child in children) {
                    if (child.isFile && child.name == "agentpace-state.json" && child.length() in 1..2_097_152) return child
                    if (child.isDirectory && child.name != "cache" && child.name != "code_cache" && child.name != "shared_prefs") {
                        queue.add(child to depth + 1)
                    }
                }
            }
            return null
        }

        private fun cachedState(context: Context): JSONObject? = try {
            val text = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).getString(PREF_KEY, null)
            if (text.isNullOrEmpty()) null else JSONObject(text)
        } catch (_: Exception) {
            null
        }

        private fun loadState(context: Context): JSONObject? {
            val file = findStateFile(context)
            if (file == null) return cachedState(context)
            return try {
                val text = file.readText(Charsets.UTF_8)
                context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit().putString(PREF_KEY, text).apply()
                JSONObject(text)
            } catch (_: Exception) {
                cachedState(context)
            }
        }

        private fun clampPercent(value: Double): Double = value.coerceIn(0.0, 100.0)

        private fun timeLeftPercent(window: JSONObject?, now: Long): Double {
            if (window == null) return 100.0
            val mins = window.optInt("windowMinutes", 0).coerceAtLeast(1)
            val resetsAt = window.optDouble("resetsAt", Double.NaN)
            if (!resetsAt.isNaN() && resetsAt > 0) {
                val remainingMs = (resetsAt - now).coerceAtLeast(0.0)
                return clampPercent(remainingMs / (mins * 60_000.0) * 100.0)
            }
            val stored = window.optDouble("timeLeftPercent", Double.NaN)
            if (!stored.isNaN()) return clampPercent(stored)
            return clampPercent(window.optDouble("leftPercent", 100.0))
        }

        private fun formatDuration(ms: Double): String {
            val totalMinutes = (ms.coerceAtLeast(60_000.0) / 60_000.0).toLong()
            val days = totalMinutes / 1440
            val hours = (totalMinutes % 1440) / 60
            val minutes = totalMinutes % 60
            return when {
                days > 0 -> "${days}d ${hours}h"
                hours > 0 -> "${hours}h ${minutes}m"
                else -> "${minutes.coerceAtLeast(1)}m"
            }
        }

        private fun resetLabel(window: JSONObject?, now: Long): String {
            if (window == null) return "--"
            val resetsAt = window.optDouble("resetsAt", Double.NaN)
            if (resetsAt.isNaN() || resetsAt <= 0) return "--"
            return formatDuration(resetsAt - now)
        }

        private fun statusColor(status: String): Int = when (status) {
            "good" -> Color.parseColor("#34D399")
            "hot" -> Color.parseColor("#F87171")
            else -> Color.parseColor("#60A5FA")
        }

        private fun statusFor(delta: Int): String = when {
            delta < -5 -> "hot"
            delta > 5 -> "good"
            else -> "pace"
        }

        private fun providerTitle(quota: JSONObject): String {
            val provider = quota.optString("provider", "codex")
            val name = PROVIDER_NAMES[provider] ?: provider.replaceFirstChar { it.uppercase() }
            val accountId = quota.optString("accountID", provider)
            val label = quota.optString("accountLabel", "")
            return if (accountId != provider && label.isNotBlank()) "$name · $label" else name
        }

        private fun updateWidget(context: Context, manager: AppWidgetManager, widgetId: Int) {
            val views = RemoteViews(context.packageName, R.layout.widget_agentpace)
            val state = loadState(context)
            val now = System.currentTimeMillis()
            val settings = state?.optJSONObject("settings")
            val showUsed = settings?.optBoolean("showUsedPercent", false) ?: false
            val quotas = state?.optJSONArray("lastQuotas")

            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPending = PendingIntent.getActivity(context, 1, openIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            views.setOnClickPendingIntent(R.id.widget_root, openPending)

            val refreshIntent = Intent(context, AgentPaceWidgetProvider::class.java).apply { action = ACTION_REFRESH }
            val refreshPending = PendingIntent.getBroadcast(context, 2, refreshIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            views.setOnClickPendingIntent(R.id.widget_refresh, refreshPending)

            val count = quotas?.length() ?: 0
            if (count == 0) {
                views.setViewVisibility(R.id.widget_rows, View.GONE)
                views.setViewVisibility(R.id.widget_empty, View.VISIBLE)
                views.setTextViewText(R.id.widget_subtitle, "No live quota yet")
            } else {
                views.setViewVisibility(R.id.widget_rows, View.VISIBLE)
                views.setViewVisibility(R.id.widget_empty, View.GONE)
                val shown = minOf(count, 3)
                views.setTextViewText(R.id.widget_subtitle, if (shown == count) "$shown accounts" else "$shown of $count accounts")

                for (index in 0 until 3) {
                    val ids = ROW_IDS[index]
                    if (index >= shown) {
                        views.setViewVisibility(ROW_CONTAINERS[index], View.GONE)
                        continue
                    }
                    val quota = quotas?.optJSONObject(index) ?: continue
                    views.setViewVisibility(ROW_CONTAINERS[index], View.VISIBLE)
                    views.setTextViewText(ids[0], providerTitle(quota))
                    val session = quota.optJSONObject("session")
                    val weekly = quota.optJSONObject("weekly")
                    val sessionLeft = clampPercent(session?.optDouble("leftPercent", 100.0) ?: 100.0)
                    val weeklyLeft = clampPercent(weekly?.optDouble("leftPercent", 100.0) ?: 100.0)
                    val sessionDelta = (sessionLeft - timeLeftPercent(session, now)).roundToInt()
                    val weeklyDelta = (weeklyLeft - timeLeftPercent(weekly, now)).roundToInt()
                    val sessionStatus = statusFor(sessionDelta)
                    val weeklyStatus = statusFor(weeklyDelta)
                    val sessionDisplay = if (showUsed) 100.0 - sessionLeft else sessionLeft
                    val weeklyDisplay = if (showUsed) 100.0 - weeklyLeft else weeklyLeft

                    views.setTextViewText(ids[2], "${sessionDisplay.roundToInt()}%")
                    views.setTextViewText(ids[3], "${weeklyDisplay.roundToInt()}%")
                    views.setTextColor(ids[2], statusColor(sessionStatus))
                    views.setTextColor(ids[3], statusColor(weeklyStatus))
                    views.setProgressBar(ids[4], 100, sessionDisplay.roundToInt(), false)
                    views.setProgressBar(ids[5], 100, weeklyDisplay.roundToInt(), false)
                    views.setTextViewText(ids[1], resetLabel(session, now))
                }
            }
            manager.updateAppWidget(widgetId, views)
        }
    }

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (id in appWidgetIds) updateWidget(context, appWidgetManager, id)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) refreshAll(context)
    }
}
