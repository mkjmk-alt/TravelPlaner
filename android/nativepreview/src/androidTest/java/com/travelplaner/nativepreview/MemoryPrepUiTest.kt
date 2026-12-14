package com.travelplaner.nativepreview

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import org.junit.Rule
import org.junit.Test
import java.util.UUID

/** Route smoke test: each memory/preparation feature is a child of More, not a global tab. */
class MemoryPrepUiTest {
    @get:Rule val rule = createAndroidComposeRule<MainActivity>()

    @Test fun moreChildRoutesReturnToMore() {
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("tab-trips").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("tab-trips").performClick()
        rule.waitForTag("trip-list")
        rule.onNodeWithTag("trip-list").performScrollToNode(hasTestTag("trip-create"))
        rule.onNodeWithTag("trip-create").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithTag("trip-name").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("trip-name").replaceField("Memory QA ${UUID.randomUUID().toString().take(6)}")
        rule.scrollAndSave("trip-save")
        rule.waitUntil(15_000) { rule.onAllNodesWithTag("trip-detail-title").fetchSemanticsNodes().isNotEmpty() }

        rule.onNodeWithTag("tab-more").performClick()
        rule.onNodeWithTag("openMemory").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("memory-title").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("memory-title").assertExists()
        rule.onNodeWithTag("trip-back").performClick()
        rule.onNodeWithTag("openPrep").performClick()
        rule.onNodeWithTag("checklist-input").assertExists()
        rule.onNodeWithTag("trip-back").performClick()
        rule.onNodeWithTag("openDetails").performClick()
        rule.onNodeWithTag("travel-details-departure").assertExists()
        rule.onNodeWithTag("trip-back").performClick()
        rule.onNodeWithTag("tab-more").assertIsSelected()
    }

    @Test fun memoryRecordCanEditAndConfirmDelete() {
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("tab-trips").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("tab-trips").performClick()
        rule.waitForTag("trip-list")
        rule.onNodeWithTag("trip-list").performScrollToNode(hasTestTag("trip-create"))
        rule.onNodeWithTag("trip-create").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithTag("trip-name").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("trip-name").replaceField("Memory Edit QA ${UUID.randomUUID().toString().take(6)}")
        rule.scrollAndSave("trip-save")
        rule.waitUntil(15_000) { rule.onAllNodesWithTag("trip-detail-title").fetchSemanticsNodes().isNotEmpty() }

        rule.onNodeWithTag("tab-more").performClick()
        rule.onNodeWithTag("openMemory").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("memory-title").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("memory-title").replaceField("Original Memory")
        rule.scrollAndSave("memory-save")
        rule.waitUntil(5_000) { rule.onAllNodesWithTag("memory-row-0").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithText("Original Memory").assertIsDisplayed()
        rule.onNodeWithTag("memory-edit-0").performClick()
        rule.onNodeWithTag("memory-title").performTextClearance()
        rule.onNodeWithTag("memory-title").replaceField("Edited Memory")
        rule.scrollAndSave("memory-edit-save")
        rule.waitUntil(5_000) { rule.onAllNodesWithTag("memory-row-0").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithText("Edited Memory").assertIsDisplayed()
        rule.onNodeWithTag("memory-list").performScrollToNode(hasTestTag("memory-title"))
        rule.onNodeWithTag("memory-title").replaceField("Keep my draft")
        rule.onNodeWithTag("memory-list").performScrollToNode(hasTestTag("memory-edit-0"))
        rule.onNodeWithTag("memory-edit-0").performClick()
        rule.onNodeWithText("작성 중인 기록을 버릴까요?").assertIsDisplayed()
        rule.onNodeWithText("취소").performClick()
        rule.onNodeWithTag("memory-list").performScrollToNode(hasTestTag("memory-delete-0"))
        rule.onNodeWithTag("memory-delete-0").performClick()
        rule.onNodeWithTag("memory-delete-confirm").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithTag("memory-row-0").fetchSemanticsNodes().isEmpty() }
        rule.onNodeWithTag("memory-row-0").assertDoesNotExist()
        rule.onNodeWithTag("trip-back").performClick()
        rule.onNodeWithTag("openMemory").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("memory-title").fetchSemanticsNodes().isNotEmpty() }
        rule.waitUntil(5000) { rule.onAllNodesWithText("Keep my draft").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("memory-title").assertTextContains("Keep my draft")
    }

    @Test fun memoryDraftRestoresAfterLeavingAndReentering() {
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("tab-trips").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("tab-trips").performClick()
        rule.waitForTag("trip-list")
        rule.onNodeWithTag("trip-list").performScrollToNode(hasTestTag("trip-create"))
        rule.onNodeWithTag("trip-create").performClick()
        rule.waitUntil(5_000) { rule.onAllNodesWithTag("trip-name").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("trip-name").replaceField("Memory Draft QA ${UUID.randomUUID().toString().take(6)}")
        rule.scrollAndSave("trip-save")
        rule.waitUntil(15_000) { rule.onAllNodesWithTag("trip-detail-title").fetchSemanticsNodes().isNotEmpty() }

        rule.onNodeWithTag("tab-more").performClick()
        rule.onNodeWithTag("openMemory").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("memory-title").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("memory-title").replaceField("Restored Memory Draft")
        rule.waitForIdle()
        rule.onNodeWithTag("trip-back").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("memory-title").fetchSemanticsNodes().isEmpty() }
        rule.waitForTag("openMemory")
        rule.onNodeWithTag("openMemory").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("memory-title").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("memory-title").assertTextContains("Restored Memory Draft")
    }
}
