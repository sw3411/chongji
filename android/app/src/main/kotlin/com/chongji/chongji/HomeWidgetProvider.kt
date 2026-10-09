package com.chongji.chongji

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/// 桌面小组件：读取 Dart 侧写入的数据并填充视图；点任意处打开 App。
class HomeWidgetProvider : HomeWidgetProvider() {
  override fun onUpdate(
      context: Context,
      appWidgetManager: AppWidgetManager,
      appWidgetIds: IntArray,
      widgetData: SharedPreferences,
  ) {
    val views = RemoteViews(context.packageName, R.layout.widget_home)
    views.setTextViewText(
        R.id.widget_title,
        widgetData.getString("title", "宠迹 · 今日提醒") ?: "宠迹 · 今日提醒")
    views.setTextViewText(
        R.id.widget_line1, widgetData.getString("line1", "打开宠迹查看今天") ?: "")
    views.setTextViewText(
        R.id.widget_line2, widgetData.getString("line2", "") ?: "")
    views.setTextViewText(
        R.id.widget_line3, widgetData.getString("line3", "") ?: "")

    // 点小组件任意位置 → 打开 App 主界面（回到已有任务栈）。
    val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
    if (launch != null) {
      launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
      val pending = PendingIntent.getActivity(
          context,
          0,
          launch,
          PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
      )
      views.setOnClickPendingIntent(R.id.widget_root, pending)
    }

    appWidgetIds.forEach { id -> appWidgetManager.updateAppWidget(id, views) }
  }
}
