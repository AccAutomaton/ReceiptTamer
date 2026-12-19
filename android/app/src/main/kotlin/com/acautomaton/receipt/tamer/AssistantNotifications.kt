package com.acautomaton.receipt.tamer

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

internal class AssistantNotifications(private val context: Context) {
    private val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
    private val compat = NotificationManagerCompat.from(context)
    private val channel = "assistant_progress"

    init {
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                channel, "助手任务", NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "单据处理进度、停止操作与核对提醒"
                setShowBadge(false)
            })
        }
    }

    fun allowed(): Boolean =
        (Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(
            context, Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED) &&
        compat.areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 26 ||
            manager.getNotificationChannel(channel)?.importance != NotificationManager.IMPORTANCE_NONE)

    fun openSettings(activity: Activity): Boolean {
        fun launch(intent: Intent) = runCatching { activity.startActivity(intent) }.isSuccess
        if (Build.VERSION.SDK_INT >= 26) {
            if (compat.areNotificationsEnabled() &&
                manager.getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE &&
                launch(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, channel))) return true
            if (launch(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))) return true
        }
        return launch(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null)))
    }

    fun cancel(card: ProgressCard) = manager.cancel(card.number)

    @SuppressLint("MissingPermission") // allowed() checks permission and channel.
    fun show(card: ProgressCard) {
        if (!card.hidden && allowed()) manager.notify(card.number, build(card))
    }

    private fun target(card: ProgressCard, action: String): PendingIntent {
        val open = action == "open"
        val intent = Intent(context, if (open) MainActivity::class.java else AssistantActionReceiver::class.java)
            .setAction("${context.packageName}.progress.$action")
            .putExtra("id", card.status.id)
            .putExtra("generation", card.status.generation)
            .putExtra("token", card.token)
        // Notification ID is stable across retries. The action identity is per
        // attempt: an old immutable button can never be retargeted to a new run.
        val code = card.token.hashCode()
        val flags = PendingIntent.FLAG_IMMUTABLE
        return if (open) {
            intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            PendingIntent.getActivity(context, code, intent, flags)
        } else {
            PendingIntent.getBroadcast(context, code, intent, flags)
        }
    }

    fun build(card: ProgressCard): Notification {
        val s = card.status
        val running = s.running
        val public = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_assistant_status)
            .setContentTitle("ReceiptTamer")
            .setContentText("解锁后查看助手任务")
            .build()
        val builder = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_assistant_status)
            .setContentTitle(s.title)
            .setContentText(when {
                s.total > 0 -> "已处理 ${s.done}/${s.total} 项"
                running -> "点按返回助手查看进度"
                else -> "点按返回助手"
            })
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOnlyAlertOnce(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(target(card, "open"))
            .setDeleteIntent(target(card, "hide"))
            .setOngoing(running)
            .setAutoCancel(!running)
        if (running) {
            builder.setWhen(card.started)
                .setUsesChronometer(s.total == 0)
                .setProgress(s.total, s.done, s.total == 0)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .addAction(android.R.drawable.ic_media_pause, "停止", target(card, "stop"))
            if (Build.VERSION.SDK_INT >= 36 && s.live && !card.demoted &&
                compat.canPostPromotedNotifications()) {
                builder.setShortCriticalText(
                    if (s.total > 0) "${s.done * 100L / s.total}%" else "处理中"
                ).setRequestPromotedOngoing(true)
                val candidate = builder.build()
                if (candidate.hasPromotableCharacteristics()) return candidate
                builder.setRequestPromotedOngoing(false)
            }
        }
        return builder.build()
    }

    /** Read what the system actually posted. Never try to override demotion. */
    fun checkPromotion(card: ProgressCard) {
        if (Build.VERSION.SDK_INT < 36 || !card.status.live || card.hidden) return
        val actual = manager.activeNotifications.firstOrNull { it.id == card.number } ?: return
        val promoted = actual.notification.flags and Notification.FLAG_PROMOTED_ONGOING != 0
        if (card.wasPromoted && !promoted) card.demoted = true
        card.wasPromoted = promoted
    }
}
