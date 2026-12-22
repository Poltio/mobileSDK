package com.poltio.sdk

import android.app.Application
import android.graphics.RectF
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import com.poltio.sdk.ui.PoltioProductCardView
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import java.util.concurrent.CompletableFuture

@RunWith(RobolectricTestRunner::class)
class PoltioProductCardTest {
    private val application = ApplicationProvider.getApplicationContext<Application>()
    private val image = "http://127.0.0.1:9/tile.jpg"

    @After
    fun tearDown() {
        PoltioSDK.reset()
    }

    private fun options(json: String) = PoltioOverlayOptions.fromJson(JSONObject(json))

    private fun card(json: String) = PoltioProductCard.from(PoltioWidgetResponse("pc_1", options(json), widgetId = 7), puid = null)

    @Test
    fun `decodes the product card trigger and its fields`() {
        val options = options(
            """
            {
              "trigger-type": "product_card",
              "floating-title": "Find your phone",
              "floating-product-image": "/widget/tile.jpg",
              "floating-product-child-number": 3,
              "floating-product-fit-row": "true",
              "floating-product-image-fit": "contain",
              "floating-product-image-position": "top",
              "floating-product-bg-color": "#ffffff",
              "mobile": { "floating-product-image-fit": "cover" }
            }
            """,
        )

        assertTrue(options.isProductCardTrigger)
        assertFalse("A title must not turn a product card into a card trigger", options.isCardTrigger)
        assertEquals("product_card", options.triggerType)
        assertTrue(options.productFitRow)
        assertFalse("The mobile override wins", options.productImageFitContain)
        assertEquals(0f, options.productImageAnchor.second, 0f)
        assertEquals("#ffffff", options.productBgColor)
        assertEquals("3", options.productChildNumber)
        assertEquals("https://storage.googleapis.com/poltio/widget/tile.jpg", options.resolvedProductImageUrl)
    }

    @Test
    fun `product image defaults and full URLs`() {
        val options = options("""{"floating-product-image": "https://cdn.example.com/a.png"}""")
        assertFalse(options.productFitRow)
        assertFalse(options.productImageFitContain)
        assertEquals("https://cdn.example.com/a.png", options.resolvedProductImageUrl)
        assertNull(options("""{"floating-product-image": "  "}""").resolvedProductImageUrl)
        val bucket = "https://storage.googleapis.com/poltio/"
        assertEquals("${bucket}widget/summer%20sale.jpg", options("""{"floating-product-image": "widget/summer sale.jpg"}""").resolvedProductImageUrl)
        assertEquals("Not encoded twice", "${bucket}widget/summer%20sale.jpg", options("""{"floating-product-image": "widget/summer%20sale.jpg"}""").resolvedProductImageUrl)
        assertEquals("${bucket}content/photo(1).jpg", options("""{"floating-product-image": "content/photo%281%29.jpg"}""").resolvedProductImageUrl)
    }

    @Test
    fun `image anchor reads CSS object-position`() {
        val cases = listOf(
            null to (0.5f to 0.5f), "center" to (0.5f to 0.5f), "left" to (0f to 0.5f), "top" to (0.5f to 0f),
            "bottom right" to (1f to 1f), "right top" to (1f to 0f), "top left" to (0f to 0f), "center bottom" to (0.5f to 1f),
            "25% 75%" to (0.25f to 0.75f), "30%" to (0.3f to 0.5f), "10px 20px" to (0.5f to 0.5f),
        )
        for ((raw, expected) in cases) {
            val json = JSONObject().apply { raw?.let { put("floating-product-image-position", it) } }
            val anchor = PoltioOverlayOptions.fromJson(json).productImageAnchor
            assertEquals("$raw x", expected.first, anchor.first, 0.0001f)
            assertEquals("$raw y", expected.second, anchor.second, 0.0001f)
        }
    }

    @Test
    fun `a tile only for a product card or an enabled floating trigger`() {
        assertEquals(4, card("""{"trigger-type":"product_card","floating-product-child-number":"4","floating-product-image":"$image"}""")?.position)
        assertEquals(1, card("""{"trigger-type":"product_card","floating-product-image":"$image"}""")?.position)
        assertEquals(1, card("""{"trigger-type":"product_card","floating-product-child-number":"0","floating-product-image":"$image"}""")?.position)
        assertNull("No image, no tile", card("""{"trigger-type":"product_card"}"""))
        assertNotNull(card("""{"trigger-type":"pill","floating-product-card-enabled":"true","floating-product-image":"$image"}"""))
        assertNull(card("""{"trigger-type":"box","floating-product-image":"$image"}"""))
    }

    @Test
    fun `the tile reports when no floating trigger will, once`() {
        val standalone = card("""{"trigger-type":"product_card","floating-product-image":"$image"}""")!!
        assertTrue(standalone.needsImpression)
        standalone.tileDidAppear()
        assertFalse(standalone.needsImpression)

        val alongsidePill = card("""{"trigger-type":"pill","floating-product-card-enabled":"true","floating-product-image":"$image"}""")!!
        assertFalse("The pill reports the impression", alongsidePill.needsImpression)

        val besideHiddenBox = card("""{"trigger-type":"box","floating-hide-button":"true","floating-product-card-enabled":"true","floating-product-image":"$image"}""")!!
        assertTrue("A hidden box never reports, so the tile does", besideHiddenBox.needsImpression)
    }

    @Test
    fun `the image covers or fits its box at the anchor`() {
        val fit = { contain: Boolean, anchor: Pair<Float, Float> ->
            PoltioProductCardView.fitImage(200f, 100f, 100f, 100f, contain, anchor, RectF())
        }
        assertEquals(RectF(0f, 0f, 200f, 100f), fit(false, 0f to 0.5f))
        assertEquals(RectF(-100f, 0f, 100f, 100f), fit(false, 1f to 0.5f))
        assertEquals(RectF(0f, 50f, 100f, 100f), fit(true, 0.5f to 1f))
    }

    @Test
    fun `a screen without a widget hands the listener null on the main thread`() {
        val (port, _) = startCapturingServer(responseStatusLine = "HTTP/1.1 404 Not Found")
        PoltioSDK.configure(application, clientKey = "poltio_test_pk_123")
        PoltioSDK.apiClient = PoltioAPIClient(baseURL = "http://127.0.0.1:$port")
        val received = CompletableFuture<Pair<PoltioProductCard?, Boolean>>()
        PoltioSDK.onProductCard = PoltioProductCardListener { card ->
            received.complete(card to (Looper.myLooper() == Looper.getMainLooper()))
        }

        PoltioSDK.track("view", mapOf("url" to "myapp://plp/phones"))
        val deadline = System.currentTimeMillis() + 3_000
        while (!received.isDone && System.currentTimeMillis() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(10)
        }

        val (card, onMain) = received.getNow(null) ?: error("onProductCard was not called")
        assertNull(card)
        assertTrue(onMain)
    }
}
