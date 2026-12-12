package com.acautomaton.receipt.tamer

import java.util.UUID

/** No text from a document, chat, model or exception can become a notification. */
internal data class AssistantStatus(
    val id: String,
    val generation: Long,
    val sequence: Long,
    val phase: String,
    val done: Int,
    val total: Int,
    val fileWork: Boolean,
    val promote: Boolean
) {
    val running get() = phase in active
    val usesService get() = running && phase != "chat" && fileWork
    val live get() = usesService && promote
    val title get() = titles.getValue(phase)

    fun accepts(next: AssistantStatus) = id == next.id &&
        (next.generation > generation ||
            (running && generation == next.generation && next.sequence > sequence))

    companion object {
        private val active = setOf("preparing", "reading", "checking", "chat")
        private val titles = mapOf(
            "preparing" to "正在准备附件", "reading" to "正在读取单据",
            "checking" to "正在核对单据", "chat" to "助手正在回复",
            "waiting" to "等待你核对", "completed" to "处理完成",
            "failed" to "处理未完成", "stopped" to "已停止处理"
        )

        fun parse(args: Map<*, *>): AssistantStatus? {
            val id = args["id"] as? String ?: return null
            if (runCatching { UUID.fromString(id).toString() }.getOrNull() != id) return null
            fun count(key: String) = (args[key] as? Number)?.toLong() ?: -1L
            val generation = count("generation")
            val sequence = count("sequence")
            val phase = args["phase"] as? String ?: return null
            val done = count("done")
            val total = count("total")
            if (generation < 0 || sequence < 0 || phase !in titles ||
                total !in 0..Int.MAX_VALUE.toLong() || done !in 0..total) return null
            return AssistantStatus(
                id, generation, sequence, phase, done.toInt(), total.toInt(),
                args["fileWork"] == true, args["promote"] == true
            )
        }
    }
}

internal class ProgressCard(
    var status: AssistantStatus,
    val number: Int,
    val token: String = UUID.randomUUID().toString()
) {
    val started = System.currentTimeMillis()
    var hidden = false
    var pending: Runnable? = null
    var serviceRequested = false
    var wasPromoted = false
    var demoted = false

    fun permits(action: String, generation: Long, token: String?) =
        !hidden && generation == status.generation && token == this.token &&
            (action == "open" || action == "hide" || action == "stop" && status.running)
}
