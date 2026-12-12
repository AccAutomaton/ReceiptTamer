package com.acautomaton.receipt.tamer

import org.junit.Assert.*
import org.junit.Test

class AssistantProgressTest {
    private val first = AssistantStatus(
        "3614dff4-0cba-4b8c-94de-30368f56835e", 2, 3, "reading", 1, 5, true, true
    )

    @Test fun onlyNewerEventsAdvanceAnActiveGeneration() {
        assertTrue(first.accepts(first.copy(sequence = 4)))
        assertFalse(first.accepts(first.copy(sequence = 2)))
        assertFalse(first.accepts(first.copy(generation = 1, sequence = 9)))
        assertFalse(first.accepts(first.copy(id = "other", sequence = 4)))
        for (phase in listOf("waiting", "failed", "completed", "stopped")) {
            val ended = first.copy(phase = phase)
            assertFalse(ended.accepts(first.copy(sequence = 4)))
            assertTrue(ended.accepts(first.copy(generation = 3, sequence = 1)))
            assertFalse(ended.usesService)
            assertFalse(ended.live)
        }
    }

    @Test fun aSwipeIsNotAStopAndStaleButtonsNeverControlANewRun() {
        val card = ProgressCard(first, 100)
        assertTrue(card.permits("stop", 2, card.token))
        assertFalse(card.permits("open", 1, card.token))
        assertFalse(card.permits("stop", 2, "forged"))
        val retry = ProgressCard(first.copy(generation = 3), 100)
        assertFalse(retry.permits("stop", 3, card.token))
        card.hidden = true
        assertTrue(card.status.running)
        assertFalse(card.permits("stop", 2, card.token))
        retry.status = retry.status.copy(phase = "waiting")
        assertTrue(retry.permits("open", 3, retry.token))
        assertFalse(retry.permits("stop", 3, retry.token))
    }

    @Test fun invalidMessagesAndChatCannotPromoteAService() {
        val args = mapOf("id" to first.id, "phase" to "reading", "generation" to 1,
            "sequence" to 2L, "done" to 1, "total" to 4, "fileWork" to true, "promote" to true)
        assertTrue(AssistantStatus.parse(args)!!.live)
        val chat = AssistantStatus.parse(args + ("phase" to "chat"))!!
        assertFalse(chat.live)
        assertFalse(chat.usesService)
        assertNull(AssistantStatus.parse(args + ("phase" to "private-text")))
        assertNull(AssistantStatus.parse(args + ("id" to "/private/path")))
        assertNull(AssistantStatus.parse(args + ("done" to 9)))
        assertNull(AssistantStatus.parse(args + ("generation" to -1)))
    }
}
