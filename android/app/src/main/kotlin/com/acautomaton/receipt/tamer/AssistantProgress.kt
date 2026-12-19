package com.acautomaton.receipt.tamer

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** All entry points run on the main looper. Only Dart owns file processing. */
internal object AssistantProgress {
    private const val permissionCode = 43018
    private val handler = Handler(Looper.getMainLooper())
    private val cards = mutableMapOf<String, ProgressCard>()
    private val dismissed = mutableMapOf<String, Long>()
    private val interrupted = mutableSetOf<String>()
    private var channel: MethodChannel? = null
    private var permission: MethodChannel.Result? = null
    private var ready = false
    private lateinit var app: Context
    private lateinit var prefs: SharedPreferences
    private lateinit var notifications: AssistantNotifications
    private var owner: ProgressCard? = null
    private var service: AssistantFileService? = null
    var visible = false

    // Store only enough opaque metadata to validate explicit PendingIntents
    // after process death. This file is excluded from backup and transfer.
    private fun initialize(context: Context) {
        if (::notifications.isInitialized) return
        app = context.applicationContext
        prefs = app.getSharedPreferences("assistant_progress", Context.MODE_PRIVATE)
        notifications = AssistantNotifications(app)
        for ((id, value) in prefs.all) {
            if (id.startsWith("action.")) continue
            runCatching {
                val fields = (value as String).split('|')
                val status = AssistantStatus(
                    id, fields[0].toLong(), fields[1].toLong(), fields[2], 0, 0, false, false
                )
                cards[id] = ProgressCard(status, fields[3].toInt(), fields[4])
                if (status.running) interrupted.add(id)
            }
        }
    }

    private fun remember(card: ProgressCard) {
        val s = card.status
        prefs.edit().putString(
            s.id, "${s.generation}|${s.sequence}|${s.phase}|${card.number}|${card.token}"
        ).apply()
    }

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        initialize(activity)
        ready = false
        channel = MethodChannel(messenger, "${app.packageName}/progress").apply {
            setMethodCallHandler { call, result ->
                try {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                    when (call.method) {
                        "permission" -> {
                            requestPermission(activity, args["request"] == true, result)
                            return@setMethodCallHandler
                        }
                        "openSettings" -> {
                            result.success(visible && notifications.openSettings(activity))
                            return@setMethodCallHandler
                        }
                        "listen" -> {
                            ready = true
                            for (card in cards.values.toList()) {
                                val id = card.status.id
                                val pending = prefs.getString("action.$id", null)
                                if (pending != null) dispatch(card, pending)
                                // A previous process cannot still own the file worker.
                                // Consume a cold tap first, then retire its stale controls.
                                if (interrupted.remove(id) && card.status.running) dismiss(card)
                            }
                        }
                        "publish" -> AssistantStatus.parse(args)?.let(::publish)
                        "dismiss" -> cards[args["id"] as? String]?.let {
                            if (it.status.generation == (args["generation"] as? Number)?.toLong()) dismiss(it)
                        }
                        "clear" -> cards.values.toList().forEach(::dismiss)
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                } catch (_: Exception) {
                    result.error("notification_unavailable", "系统通知不可用", null)
                }
            }
        }
    }

    fun detach() {
        ready = false
        channel?.setMethodCallHandler(null)
        channel = null
        permission?.success(false)
        permission = null
        // FlutterActivity owns the engine. There is no independent executor
        // left after destruction. Ordinary onStop does not end a live job.
        cards.values.filter { it.status.running }.forEach { dismiss(it) }
    }

    private fun requestPermission(activity: Activity, ask: Boolean, result: MethodChannel.Result) {
        if (ask && visible && permission == null && Build.VERSION.SDK_INT >= 33 &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            permission = result
            try {
                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), permissionCode)
            } catch (_: Exception) {
                permission = null
                result.success(false)
            }
        } else result.success(notifications.allowed())
    }

    fun permissionResult(code: Int): Boolean {
        if (code != permissionCode) return false
        val result = permission
        permission = null
        result?.success(runCatching { notifications.allowed() }.getOrDefault(false))
        return true
    }

    private fun publish(next: AssistantStatus) {
        val previous = cards[next.id]
        if (next.generation <= (dismissed[next.id] ?: -1L) || previous?.status?.accepts(next) == false) return
        val changed = previous?.status?.phase != next.phase ||
            previous?.status?.usesService != next.usesService || previous?.status?.live != next.live
        val card = if (previous != null && previous.status.generation == next.generation) {
            previous.apply { status = next }
        } else {
            if (previous != null) dismiss(previous)
            var number = previous?.number ?: (UUID.fromString(next.id).hashCode() and Int.MAX_VALUE)
            while (number == 0 || cards.values.any { it.number == number }) {
                number = UUID.randomUUID().hashCode() and Int.MAX_VALUE
            }
            ProgressCard(next, number).also { cards[next.id] = it }
        }

        if (!next.usesService) endService(card)
        if (card.hidden) return
        if (changed || card !== previous) {
            cancelUpdate(card)
            remember(card)
            render(card)
        } else if (card.pending == null) {
            val pending = Runnable {
                card.pending = null
                if (cards[next.id] === card && !card.hidden) render(card)
            }
            card.pending = pending
            handler.postDelayed(pending, 400)
        }
    }

    private fun render(card: ProgressCard) {
        runCatching {
            if (!notifications.allowed()) {
                endService(card)
                return
            }
            if (card.status.usesService && visible && owner == null && !card.serviceRequested) {
                owner = card
                card.serviceRequested = true
                try {
                    ContextCompat.startForegroundService(app, Intent(app, AssistantFileService::class.java))
                    return
                } catch (_: RuntimeException) {
                    owner = null // Background launch restriction or exhausted system quota.
                }
            }
            notifications.show(card)
            checkPromotion(card)
        }
    }

    private fun checkPromotion(card: ProgressCard) {
        if (Build.VERSION.SDK_INT >= 36 && card.status.live) {
            handler.postDelayed({
                if (cards[card.status.id] === card) runCatching { notifications.checkPromotion(card) }
            }, 250)
        }
    }

    fun startService(instance: AssistantFileService): Boolean {
        val card = owner ?: return false
        if (card.hidden || !card.status.usesService) return false
        return try {
            instance.promote(card.number, notifications.build(card))
            service = instance
            checkPromotion(card)
            true
        } catch (_: RuntimeException) {
            owner = null
            render(card)
            false
        }
    }

    private fun endService(card: ProgressCard) {
        if (owner !== card) return
        owner = null
        val instance = service
        service = null
        if (instance != null) instance.finish()
        else app.stopService(Intent(app, AssistantFileService::class.java))
    }

    fun serviceEnded(instance: AssistantFileService, timeout: Boolean) {
        if (service !== instance) return
        val card = owner
        service = null
        owner = null
        if (timeout && card != null) stop(card)
    }

    private fun cancelUpdate(card: ProgressCard) {
        card.pending?.let(handler::removeCallbacks)
        card.pending = null
    }

    private fun dismiss(card: ProgressCard) {
        val s = card.status
        interrupted.remove(s.id)
        cancelUpdate(card)
        endService(card)
        cards.remove(s.id)
        dismissed[s.id] = s.generation
        prefs.edit().remove(s.id).remove("action.${s.id}").apply()
        notifications.cancel(card)
    }

    private fun matching(intent: Intent, action: String): ProgressCard? {
        val card = cards[intent.getStringExtra("id")] ?: return null
        return card.takeIf { it.permits(
            action, intent.getLongExtra("generation", -1L), intent.getStringExtra("token")
        ) }
    }

    fun consumeOpen(context: Context, intent: Intent?) {
        if (intent?.action != "${context.packageName}.progress.open") return
        try {
            if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
            initialize(context)
            matching(intent, "open")?.let { dispatch(it, "open") }
        } catch (_: Exception) {
            // Never trust extras from an exported launcher activity.
        } finally {
            intent.action = Intent.ACTION_MAIN
            intent.replaceExtras(null as android.os.Bundle?)
        }
    }

    fun receive(context: Context, intent: Intent) {
        initialize(context)
        val action = when (intent.action) {
            "${app.packageName}.progress.stop" -> "stop"
            "${app.packageName}.progress.hide" -> "hide"
            else -> return
        }
        val card = matching(intent, action) ?: return
        if (action == "stop") stop(card)
        else {
            // Swiping away the notification never cancels the underlying work.
            card.hidden = true
            cancelUpdate(card)
            prefs.edit().remove(card.status.id).apply()
        }
    }

    private fun stop(card: ProgressCard) {
        if (!card.status.running) return
        cancelUpdate(card)
        endService(card)
        card.status = card.status.copy(phase = "stopped")
        if (!card.hidden) {
            remember(card)
            render(card)
        }
        dispatch(card, "stop")
    }

    private fun dispatch(card: ProgressCard, action: String) {
        val s = card.status
        val key = "action.${s.id}"
        if (!ready) {
            prefs.edit().putString(key, action).apply()
            return
        }
        prefs.edit().remove(key).apply()
        channel?.invokeMethod("action", mapOf(
            "id" to s.id, "generation" to s.generation, "action" to action
        ))
        if (action == "open" && !s.running) dismiss(card)
    }
}
