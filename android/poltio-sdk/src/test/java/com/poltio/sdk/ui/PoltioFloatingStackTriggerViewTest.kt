package com.poltio.sdk.ui

import android.app.Activity
import android.app.Application
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import com.poltio.sdk.PoltioOverlayOptions
import com.poltio.sdk.PoltioTriggerDismissalStore
import com.poltio.sdk.PoltioWidgetResponse
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import kotlin.math.abs

@RunWith(RobolectricTestRunner::class)
class PoltioFloatingStackTriggerViewTest {
    private val application = ApplicationProvider.getApplicationContext<Application>()

    @After
    fun tearDown() {
        PoltioTriggerDismissalStore.reset(application)
        PoltioOverlayManager.hideTrigger()
        idleMain()
    }

    private fun idleMain() = shadowOf(Looper.getMainLooper()).idle()

    private fun stackWidget(cards: String = CARDS, position: String = "bottom-right", initialPosition: String? = null, pillButton: String? = null) = PoltioWidgetResponse(
        publicId = "content_a",
        overlayOptions = PoltioOverlayOptions.fromJson(
            JSONObject()
                .put("trigger-type", "stack")
                .put("floating-position", position)
                .put("floating-stack-cards", cards)
                .apply { initialPosition?.let { put("floating-initial-position", it) } }
                .apply { pillButton?.let { put("floating-stack-pill-button", it) } },
        ),
        widgetId = 77,
    )

    private fun stackView(widget: PoltioWidgetResponse = stackWidget(), onOpen: (String) -> Unit = {}): PoltioFloatingStackTriggerView {
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        return PoltioFloatingStackTriggerView(activity, widget, widget.overlayOptions.stackCards!!) { onOpen(it.content) }
    }

    private fun shownTrigger(activity: Activity): View? {
        val contentRoot = activity.findViewById<FrameLayout>(android.R.id.content)
        val container = (0 until contentRoot.childCount).map(contentRoot::getChildAt).lastOrNull() as? ViewGroup ?: return null
        return (0 until container.childCount).map(container::getChildAt).firstOrNull { it is PoltioTriggerPresentable }
    }

    @Test
    fun `the overlay draws a stack, opens a back card's own content, and skips an unreadable card list`() {
        PoltioOverlayManager.attach(application)
        val controller = Robolectric.buildActivity(Activity::class.java).create().start().resume()
        val activity = controller.get()
        val reported = mutableListOf<String>()
        val original = PoltioOverlayManager.ctaViewReporter
        PoltioOverlayManager.ctaViewReporter = { reported += it.publicId }
        try {
            PoltioOverlayManager.showTrigger(stackWidget(), puid = "user_1")
            idleMain()
            val stack = shownTrigger(activity) as PoltioFloatingStackTriggerView
            assertEquals(listOf("content_a"), reported)

            stack.cardViews[2].performClick()
            idleMain()
            val intent = shadowOf(activity).nextStartedActivity
            assertEquals("content_c", intent.getStringExtra("com.poltio.sdk.extra.PUBLIC_ID"))
            assertEquals("77", intent.getStringExtra("com.poltio.sdk.extra.WIDGET_ID"))

            PoltioOverlayManager.hideTrigger()
            idleMain()
            PoltioOverlayManager.showTrigger(stackWidget(cards = "[]"), puid = null)
            idleMain()
            assertNull(shownTrigger(activity))
            assertEquals("an unreadable stack is never counted", listOf("content_a"), reported)
        } finally {
            PoltioOverlayManager.ctaViewReporter = original
            controller.destroy()
        }
    }

    @Test
    fun `every card is an accessible button and opens its own content`() {
        val opened = mutableListOf<String>()
        val view = stackView { opened += it }

        assertEquals(PoltioFloatingStackTriggerView.TriggerState.FANNED, view.state)
        view.cardViews[1].performClick()
        view.cardViews[0].performClick()
        assertEquals(listOf("content_b", "content_a"), opened)
        assertTrue("the light sweep stops once a card is opened", view.cardViews.none { it.isGlowing })
        view.cardViews.forEach { card ->
            assertTrue(card.isClickable)
            assertTrue(card.contentDescription.contains(card.card.title))
        }
        assertEquals("Close", view.closeButton.contentDescription)
        assertTrue("the × draws over the front card", view.closeButton.elevation > view.cardViews[0].elevation)
    }

    @Test
    fun `the fan leans toward the middle of the screen`() {
        fun backCardShift(position: String, index: Int = 1): Pair<Float, Float> {
            val view = stackView(stackWidget(position = position))
            val probe = View(view.context)
            view.applyFanPose(probe, index)
            assertTrue("back cards stand upright", probe.rotation == 0f && probe.rotationY == 0f)
            return probe.translationX to probe.translationY
        }
        backCardShift("bottom-right").let { (x, y) -> assertTrue(x < 0 && y < 0) }
        backCardShift("bottom-left").let { (x, y) -> assertTrue(x > 0 && y < 0) }
        assertTrue(backCardShift("top-right").second > 0)

        // Odd back cards peek past the front card's top edge, even ones past its side.
        backCardShift("bottom-right").let { (x, y) -> assertTrue(abs(y) > abs(x)) }
        backCardShift("bottom-right", index = 2).let { (x, y) -> assertTrue(abs(x) > abs(y)) }
        assertEquals(
            listOf(PoltioStackCardView.Style.CARD, PoltioStackCardView.Style.UP, PoltioStackCardView.Style.SIDE),
            stackView().cardViews.map { it.style },
        )
    }

    @Test
    fun `the fold is remembered for 48 hours without hiding the trigger`() {
        val view = stackView()
        view.closeButton.performClick()
        assertEquals(PoltioFloatingStackTriggerView.TriggerState.FOLDED, view.state)
        assertTrue(view.cardViews.none { it.isGlowing })

        val key = PoltioFloatingStackTriggerView.foldKey("content_a")
        val now = System.currentTimeMillis()
        assertTrue(PoltioTriggerDismissalStore.isDismissed(application, key, now + 47 * 3_600_000L))
        assertFalse(PoltioTriggerDismissalStore.isDismissed(application, key, now + 49 * 3_600_000L))
        assertFalse("a fold keeps the trigger on screen", PoltioTriggerDismissalStore.isDismissed(application, "content_a"))

        // Later screens start folded; the pill fans the cards out again.
        val next = stackView()
        assertEquals(PoltioFloatingStackTriggerView.TriggerState.FOLDED, next.state)
        next.pillView.performClick()
        assertEquals(PoltioFloatingStackTriggerView.TriggerState.FANNED, next.state)
        assertFalse(PoltioTriggerDismissalStore.isDismissed(application, key))
        assertEquals("reopening the cards forgets the fold", PoltioFloatingStackTriggerView.TriggerState.FANNED, stackView().state)
    }

    @Test
    fun `text follows the font scale only up to what the fixed cards hold`() {
        fun View.texts(): List<TextView> = when (this) {
            is TextView -> listOf(this)
            is ViewGroup -> (0 until childCount).flatMap { getChildAt(it).texts() }
            else -> emptyList()
        }
        RuntimeEnvironment.setFontScale(2f)
        try {
            val title = stackView().cardViews[0].texts().first { it.text == "Skincare" }
            val density = application.resources.displayMetrics.density
            assertEquals(1.05f * 13f * density * STACK_MAX_FONT_SCALE, title.textSize, 0.01f)
        } finally {
            RuntimeEnvironment.setFontScale(1f)
        }
    }

    @Test
    fun `a centred stack centres its front card, as on iOS`() {
        PoltioOverlayManager.attach(application)
        val controller = Robolectric.buildActivity(Activity::class.java).create().start().resume()
        val original = PoltioOverlayManager.ctaViewReporter
        PoltioOverlayManager.ctaViewReporter = {}
        try {
            PoltioOverlayManager.showTrigger(stackWidget(position = "center-right"), puid = null)
            idleMain()
            val stack = shownTrigger(controller.get()) as PoltioFloatingStackTriggerView
            val inset = stack.context.resources.displayMetrics.density * 24f
            assertTrue(stack.centerShift > 0)
            assertEquals(-inset - stack.centerShift, stack.translationY, 1f)
        } finally {
            PoltioOverlayManager.ctaViewReporter = original
            controller.destroy()
        }
    }

    @Test
    fun `a bottom stack clears the app's bottom navigation bar, like the box`() {
        PoltioOverlayManager.attach(application)
        val controller = Robolectric.buildActivity(Activity::class.java).create().start().resume()
        val original = PoltioOverlayManager.ctaViewReporter
        PoltioOverlayManager.ctaViewReporter = {}
        try {
            PoltioOverlayManager.showTrigger(stackWidget(position = "bottom-right"), puid = null)
            idleMain()
            val stack = shownTrigger(controller.get())!!
            val params = stack.layoutParams as FrameLayout.LayoutParams
            assertEquals(stack.context.resources.displayMetrics.density * 88f, params.bottomMargin.toFloat(), 1f)
        } finally {
            PoltioOverlayManager.ctaViewReporter = original
            controller.destroy()
        }
    }

    @Test
    fun `a collapsed start shows the pill`() {
        assertEquals(PoltioFloatingStackTriggerView.TriggerState.FOLDED, stackView(stackWidget(initialPosition = "collapsed")).state)
    }

    @Test
    fun `the pill's label holds its button text`() {
        val pill = stackView(stackWidget(initialPosition = "collapsed", pillButton = "View")).pillView
        assertEquals("Skincare Let's find your routine View. Shows all cards.", pill.contentDescription)
    }

    private companion object {
        const val CARDS = """[{"content":"content_a","title":"Skincare","desc":"Let's find your routine","bg":"#f2a38f","opacity":"80"},{"content":"content_b","title":"Hair Care"},{"content":"content_c","title":"Sun Care"}]"""
    }
}
