package org.koitharu.kotatsu.core.security

import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import org.koitharu.kotatsu.R
import org.koitharu.kotatsu.widget.recent.RecentWidgetProvider
import org.koitharu.kotatsu.widget.shelf.ShelfWidgetProvider
import org.koitharu.kotatsu.tracker.work.TrackerNotificationHelper

object ChildProtectionWidgetUpdater {

	fun refresh(context: Context, protectionEnabled: Boolean) {
		val manager = AppWidgetManager.getInstance(context)
		manager.notifyAppWidgetViewDataChanged(
			manager.getAppWidgetIds(ComponentName(context, RecentWidgetProvider::class.java)),
			R.id.stackView,
		)
		manager.notifyAppWidgetViewDataChanged(
			manager.getAppWidgetIds(ComponentName(context, ShelfWidgetProvider::class.java)),
			R.id.gridView,
		)
		if (protectionEnabled) {
			val notifications = context.getSystemService(NotificationManager::class.java)
			notifications.activeNotifications
				.filter { it.notification.group == TrackerNotificationHelper.GROUP_NEW_CHAPTERS }
				.forEach { notifications.cancel(it.tag, it.id) }
		}
	}
}
