package com.travelplaner.nativepreview

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.ViewCompat
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice

/** Wait for navigation and focus before sending edits to a newly composed field. */
internal fun AndroidComposeTestRule<*, MainActivity>.waitForTag(tag: String) {
    waitUntil(10_000) { onAllNodesWithTag(tag).fetchSemanticsNodes().size == 1 }
}

internal fun SemanticsNodeInteraction.replaceField(value: String) {
    performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.RequestFocus)
    assertIsFocused()
    performTextReplacement(value)
    assertTextContains(value)
}

/** Text entry can change the viewport while the keyboard is opening. Scroll the updated layout. */
internal fun AndroidComposeTestRule<*, MainActivity>.scrollAndSave(tag: String) {
    // Dismiss the keyboard as a user would before scrolling down to a save button.
    val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    fun keyboardOpen() = runOnUiThread {
        ViewCompat.getRootWindowInsets(activity.window.decorView)?.isVisible(WindowInsetsCompat.Type.ime()) == true
    }
    device.waitForIdle(1_500)
    if (keyboardOpen()) {
        device.pressBack()
        waitUntil(5_000) { !keyboardOpen() }
    }
    waitForIdle()
    val button = onNodeWithTag(tag)
    // During the IME transition the first visible frame can still be moving.
    // Wait for the button to remain in the same place before injecting a tap.
    var previous: androidx.compose.ui.geometry.Rect? = null
    waitUntil(10_000) {
        if (keyboardOpen()) {
            runOnUiThread {
                androidx.core.view.WindowCompat.getInsetsController(activity.window, activity.window.decorView)
                    .hide(WindowInsetsCompat.Type.ime())
            }
            previous = null
            false
        } else {
            button.performScrollTo()
            waitForIdle()
            val current = button.fetchSemanticsNode().boundsInRoot
            val stable = current == previous && button.isDisplayed()
            previous = current
            stable
        }
    }
    button.assertIsEnabled().assertIsDisplayed().performClick()
}
