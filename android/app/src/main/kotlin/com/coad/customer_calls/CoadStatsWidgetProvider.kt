package com.coad.customer_calls

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.concurrent.thread

/**
 * 휴대폰 홈 화면 위젯 「내 담당 현장」.
 *
 * 숫자는 앱(lib/services/home_widget_service.dart)이 `HomeWidgetPreferences` 에 넣어 두고,
 * 앱이 꺼져 있을 때는 위젯이 같은 조건으로 Supabase 에 개수만 물어 다시 센다
 * (`updatePeriodMillis` 30분마다).
 */
class CoadStatsWidgetProvider : HomeWidgetProvider() {

  override fun onUpdate(
      context: Context,
      appWidgetManager: AppWidgetManager,
      appWidgetIds: IntArray,
      widgetData: SharedPreferences,
  ) {
    for (id in appWidgetIds) render(context, appWidgetManager, id, widgetData)
    if (!needsFetch(widgetData)) return
    val pending = goAsync()
    thread {
      try {
        if (fetchAndSave(widgetData)) {
          for (id in appWidgetIds) render(context, appWidgetManager, id, widgetData)
        }
      } finally {
        pending.finish()
      }
    }
  }

  override fun onAppWidgetOptionsChanged(
      context: Context,
      appWidgetManager: AppWidgetManager,
      appWidgetId: Int,
      newOptions: Bundle,
  ) {
    super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
    val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    render(context, appWidgetManager, appWidgetId, prefs)
  }

  companion object {
    private const val PREFS = "HomeWidgetPreferences"
    private const val FOLLOW_CLOSED = "(2,3,4,5,6,22)"
    private const val UNCALLED_LOOKBACK_DAYS = 60
    private const val FRESH_MS = 5 * 60 * 1000L
    private val SEOUL: TimeZone = TimeZone.getTimeZone("Asia/Seoul")

    private fun SharedPreferences.str(key: String): String =
        when (val v = all[key]) {
          null -> ""
          else -> v.toString()
        }

    private fun SharedPreferences.num(key: String): Int? = str(key).toIntOrNull()

    private fun loggedIn(p: SharedPreferences): Boolean =
        p.getBoolean("w_logged_in", false) && p.str("w_user_name").isNotBlank()

    private fun needsFetch(p: SharedPreferences): Boolean {
      if (!loggedIn(p)) return false
      if (p.str("w_sb_url").isBlank() || p.str("w_sb_key").isBlank()) return false
      val updated = p.str("w_updated_at").toLongOrNull() ?: return true
      return System.currentTimeMillis() - updated > FRESH_MS
    }

    // ── 화면 ────────────────────────────────────────────────

    private fun render(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        p: SharedPreferences,
    ) {
      val opts = manager.getAppWidgetOptions(id)
      val minH = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110)
      val tall = minH >= 180
      val views =
          RemoteViews(
              context.packageName,
              if (tall) R.layout.coad_stats_widget_large else R.layout.coad_stats_widget,
          )

      // 숫자마다 앱의 해당 목록으로 — 빈 곳은 미통화, 로그아웃이면 앱만 연다.
      val scope = if (p.str("w_scope") == "team") "team" else "mine"
      fun launch(target: String) =
          HomeWidgetLaunchIntent.getActivity(
              context,
              MainActivity::class.java,
              Uri.parse("coadwidget://open?homeWidget&target=$target&scope=$scope"),
          )
      views.setOnClickPendingIntent(
          R.id.widget_root,
          launch(if (loggedIn(p)) "uncalled" else "home"),
      )
      views.setOnClickPendingIntent(R.id.tile_open, launch("open"))
      views.setOnClickPendingIntent(R.id.tile_uncalled, launch("uncalled"))
      views.setOnClickPendingIntent(R.id.tile_follow, launch("follow"))
      views.setOnClickPendingIntent(R.id.tile_intake, launch("intake"))

      if (!loggedIn(p)) {
        views.setViewVisibility(R.id.widget_stats, View.GONE)
        views.setViewVisibility(R.id.widget_login, View.VISIBLE)
        views.setTextViewText(R.id.widget_title, "COAD 영업부")
        views.setTextViewText(R.id.widget_time, "")
        manager.updateAppWidget(id, views)
        return
      }
      views.setViewVisibility(R.id.widget_stats, View.VISIBLE)
      views.setViewVisibility(R.id.widget_login, View.GONE)

      val team = p.str("w_scope") == "team"
      views.setTextViewText(
          R.id.widget_title,
          if (team) "팀 전체 현장" else "${p.str("w_user_name")} 담당 현장",
      )
      views.setTextViewText(R.id.widget_time, timeLabel(p.str("w_updated_at").toLongOrNull()))

      fun v(key: String) = p.num(key)?.toString() ?: "–"
      views.setTextViewText(R.id.value_open, v("w_open_total"))
      views.setTextViewText(R.id.value_uncalled, v("w_uncalled"))
      views.setTextViewText(R.id.value_follow, v("w_follow_today"))
      views.setTextViewText(R.id.value_intake, v("w_intake_today"))

      // 넓을수록 숫자를 키운다.
      val minW = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
      val big: Float
      val small: Float
      if (tall) {
        big = (minH / 5f).coerceIn(40f, 72f)
        small = (big * 0.6f).coerceIn(28f, 44f)
      } else {
        big = (minW / 8f).coerceIn(26f, 44f)
        small = big
      }
      views.setTextViewTextSize(R.id.value_open, TypedValue.COMPLEX_UNIT_SP, big)
      views.setTextViewTextSize(R.id.value_uncalled, TypedValue.COMPLEX_UNIT_SP, big)
      views.setTextViewTextSize(R.id.value_follow, TypedValue.COMPLEX_UNIT_SP, small)
      views.setTextViewTextSize(R.id.value_intake, TypedValue.COMPLEX_UNIT_SP, small)
      manager.updateAppWidget(id, views)
    }

    private fun timeLabel(ms: Long?): String {
      if (ms == null) return "갱신 전"
      val now = Calendar.getInstance(SEOUL)
      val then = Calendar.getInstance(SEOUL).apply { timeInMillis = ms }
      val sameDay =
          now.get(Calendar.YEAR) == then.get(Calendar.YEAR) &&
              now.get(Calendar.DAY_OF_YEAR) == then.get(Calendar.DAY_OF_YEAR)
      val f = SimpleDateFormat(if (sameDay) "HH:mm" else "M/d HH:mm", Locale.KOREA)
      f.timeZone = SEOUL
      return "${f.format(Date(ms))} 갱신"
    }

    // ── Supabase 개수 조회 (앱과 같은 조건) ────────────────────

    private fun ymd(ms: Long): String {
      val f = SimpleDateFormat("yyyy-MM-dd", Locale.US)
      f.timeZone = SEOUL
      return f.format(Date(ms))
    }

    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")

    private fun count(
        base: String,
        key: String,
        assignee: String?,
        filters: List<Pair<String, String>>,
    ): Int {
      val q = buildList {
        add("select" to "id")
        if (assignee != null) add("assigned_to" to "eq.$assignee")
        addAll(filters)
      }
      val query = q.joinToString("&") { (k, v) -> "${enc(k)}=${enc(v)}" }
      val conn = URL("${base.trimEnd('/')}/rest/v1/sales_calls?$query").openConnection()
          as HttpURLConnection
      try {
        conn.requestMethod = "HEAD"
        conn.connectTimeout = 15_000
        conn.readTimeout = 15_000
        conn.setRequestProperty("apikey", key)
        conn.setRequestProperty("Authorization", "Bearer $key")
        conn.setRequestProperty("Prefer", "count=exact")
        val code = conn.responseCode
        if (code !in 200..299) throw IllegalStateException("HTTP $code")
        val range = conn.getHeaderField("Content-Range") ?: throw IllegalStateException("no range")
        return range.substringAfterLast('/').toInt()
      } finally {
        conn.disconnect()
      }
    }

    private fun countAll(base: String, key: String, assignee: String?): IntArray {
      val now = System.currentTimeMillis()
      val day = 24 * 60 * 60 * 1000L
      val today = ymd(now)
      val tomorrow = ymd(now + day)
      val from = ymd(now - UNCALLED_LOOKBACK_DAYS * day)
      return intArrayOf(
          count(base, key, assignee, listOf("status_id" to "eq.1")),
          count(
              base,
              key,
              assignee,
              listOf(
                  "call_date" to "gte.$from",
                  "status_id" to "neq.4",
                  "or" to "(call_stage.is.null,call_stage.eq.0)",
              ),
          ),
          count(
              base,
              key,
              assignee,
              listOf(
                  "next_scheduled_date" to "gte.$today",
                  "next_scheduled_date" to "lt.$tomorrow",
                  "status_id" to "not.in.$FOLLOW_CLOSED",
              ),
          ),
          count(
              base,
              key,
              assignee,
              listOf("call_date" to "gte.$today", "call_date" to "lt.$tomorrow"),
          ),
      )
    }

    /** 새로 세어 저장했으면 true. 네트워크 오류면 저장된 숫자 그대로. */
    private fun fetchAndSave(p: SharedPreferences): Boolean {
      val name = p.str("w_user_name")
      val base = p.str("w_sb_url")
      val key = p.str("w_sb_key")
      return try {
        var r = countAll(base, key, name)
        var team = false
        if (r[0] == 0 && r[1] == 0) {
          r = countAll(base, key, null)
          team = true
        }
        // 그 사이 로그아웃·다른 사람 로그인이면 덮어쓰지 않는다.
        if (!loggedIn(p) || p.str("w_user_name") != name) return false
        p.edit()
            .putString("w_scope", if (team) "team" else "mine")
            .putString("w_open_total", r[0].toString())
            .putString("w_uncalled", r[1].toString())
            .putString("w_follow_today", r[2].toString())
            .putString("w_intake_today", r[3].toString())
            .putString("w_updated_at", System.currentTimeMillis().toString())
            .apply()
        true
      } catch (_: Exception) {
        false
      }
    }
  }
}
