package com.acautomaton.receipt.tamer

import android.app.Notification
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/** Keeps the existing, user-started Flutter file worker in the foreground.
 * Nothing here can launch Flutter, replay a batch, or write to the ledger. */
class AssistantFileService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!AssistantProgress.startService(this)) stopSelfResult(startId)
        return START_NOT_STICKY
    }

    internal fun promote(number: Int, notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(number, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(number, notification)
        }
    }

    internal fun finish() {
        stopForeground(STOP_FOREGROUND_DETACH)
        stopSelf()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Android 15+ requires stopSelf within seconds. Never wait for Dart.
        finish()
        AssistantProgress.serviceEnded(this, timeout = true)
    }

    override fun onDestroy() {
        AssistantProgress.serviceEnded(this, timeout = false)
        super.onDestroy()
    }
}

class AssistantActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        AssistantProgress.receive(context, intent)
    }
}
