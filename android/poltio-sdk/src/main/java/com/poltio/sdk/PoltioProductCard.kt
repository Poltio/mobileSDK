package com.poltio.sdk

import android.content.Context
import android.graphics.Bitmap
import android.view.View
import com.poltio.sdk.ui.PoltioOverlayManager
import com.poltio.sdk.ui.PoltioProductCardView

/**
 * The `product_card` tile for the screen just tracked, handed to [PoltioSDK.onProductCard].
 *
 * On the web the SDK inserts the tile into the page's product grid. An app's grid (`RecyclerView`,
 * `LazyVerticalGrid`) belongs to the app's own adapter, so the app places the tile and the SDK
 * supplies the view.
 */
class PoltioProductCard internal constructor(
    internal val widget: PoltioWidgetResponse,
    internal val puid: String?,
) {
    /**
     * The tile's 1-based position among the grid's items, set on the dashboard
     * (`floating-product-child-number`, default 1). Past the end of the grid, append it.
     */
    val position: Int = (widget.overlayOptions.productChildNumber?.trim()?.toIntOrNull() ?: 1).coerceAtLeast(1)

    /**
     * A standalone `product_card` reports its impression from the tile. Alongside a card, pill or
     * box trigger, the floating trigger reports it instead, as on the web, unless
     * `floating-hide-button` hides that trigger, which then never reports.
     */
    internal var needsImpression: Boolean =
        widget.overlayOptions.isProductCardTrigger || widget.overlayOptions.hideButton
        private set

    /** The downloaded image, kept so a recycled grid cell doesn't fetch it again. */
    @Volatile
    internal var bitmap: Bitmap? = null

    /**
     * A new tile view: the dashboard image, which opens the widget when tapped. Call on the main
     * thread. Wrap it in an `AndroidView` for Compose.
     */
    fun makeView(context: Context): View = PoltioProductCardView(context, this)

    /** Reports the impression once for this screen, however many views show the tile. */
    internal fun tileDidAppear() {
        if (!needsImpression) return
        needsImpression = false
        PoltioSDK.reportCtaView(widget)
    }

    internal fun openWidget() {
        PoltioOverlayManager.presentWidgetWebView(widget.publicId, widget.widgetId, puid, widget.overlayOptions)
    }

    internal companion object {
        /**
         * `null` unless [widget] is a `product_card`, or a card, pill or box with
         * `floating-product-card-enabled`, and has an image to show.
         */
        fun from(widget: PoltioWidgetResponse, puid: String?): PoltioProductCard? {
            val options = widget.overlayOptions
            val hasFloatingTrigger = options.isBoxTrigger || options.isPillTrigger || options.isCardTrigger
            if (!options.isProductCardTrigger && !(hasFloatingTrigger && options.productCardEnabled)) return null
            if (options.resolvedProductImageUrl == null) return null
            return PoltioProductCard(widget, puid)
        }
    }
}
