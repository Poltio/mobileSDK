package com.poltio.sdk.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import android.widget.FrameLayout
import android.widget.ImageView
import com.poltio.sdk.PoltioExecutors
import com.poltio.sdk.PoltioOverlayOptions
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Future

/**
 * Loads a remote SVG or raster image (`floatingSvg`/`floatingImg`) into an icon-sized slot, used
 * by triggers that show an optional custom icon in place of their default sparkle mark. SVGs
 * render via a lightweight, JS-disabled `WebView` (there's no first-party SVG renderer on
 * Android either); it's created on demand since most triggers never load one.
 */
internal class PoltioTriggerIconLoader(
    private val container: ViewGroup,
    private val sizeDp: Float,
    private val scaleType: ImageView.ScaleType = ImageView.ScaleType.FIT_CENTER,
) {
    private var imageView: ImageView? = null
    private var svgWebView: WebView? = null
    private var inFlight: Future<*>? = null

    fun dispose() {
        inFlight?.cancel(true)
        svgWebView?.let { webView ->
            PoltioExecutors.runOnMain {
                webView.stopLoading()
                container.removeView(webView)
                webView.destroy()
            }
        }
        svgWebView = null
        imageView = null
    }

    /**
     * Attempts to load [overlayOptions]'s custom icon, overlaid exactly on [anchor]'s position.
     * Calls [onLoaded] (main thread) once an image/SVG successfully renders; the caller is
     * responsible for hiding its fallback icon there. A no-op if no icon URL is configured or the
     * download/decode fails.
     */
    fun load(overlayOptions: PoltioOverlayOptions, anchor: View, onLoaded: () -> Unit) {
        val urlString = overlayOptions.resolvedImageUrl() ?: return
        load(urlString, svgHint = !overlayOptions.floatingSvg?.trim().isNullOrEmpty(), anchor, onLoaded)
    }

    /** Loads the image or SVG at [urlString]; [svgHint] treats it as SVG whatever its extension. */
    fun load(urlString: String, svgHint: Boolean, anchor: View, onLoaded: () -> Unit) {
        val isSvgFile = urlString.substringAfterLast('.', "").lowercase() == "svg" || svgHint

        inFlight?.cancel(true)
        inFlight = PoltioExecutors.io.submit {
            val bytes = try {
                downloadBytes(urlString)
            } catch (error: Exception) {
                null
            } ?: return@submit

            val text = runCatching { String(bytes, Charsets.UTF_8) }.getOrNull()
            val isSvgContent = isSvgFile || (text?.contains("<svg") == true)

            // No `isAttachedToWindow` gate here: `load()` is called from the trigger views'
            // constructors, before `anchor` is attached to the overlay — a fast response would
            // otherwise have its result silently dropped. Rendering into an image/WebView that
            // isn't attached yet is safe; it displays correctly once actually laid out.
            if (isSvgContent && text != null) {
                PoltioExecutors.runOnMain { showSvg(text, anchor, onLoaded) }
            } else {
                val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                if (bitmap != null) {
                    PoltioExecutors.runOnMain { showImage(bitmap, anchor, onLoaded) }
                }
            }
        }
    }

    private fun showImage(bitmap: Bitmap, anchor: View, onLoaded: () -> Unit) {
        val iv = ensureImageView(anchor)
        iv.setImageBitmap(bitmap)
        iv.visibility = View.VISIBLE
        svgWebView?.visibility = View.GONE
        onLoaded()
    }

    private fun showSvg(svgMarkup: String, anchor: View, onLoaded: () -> Unit) {
        val webView = ensureSvgWebView(anchor)
        val sizePx = container.context.dp(sizeDp)
        val html = """
            <!DOCTYPE html>
            <html>
            <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
            <style>
            * { margin: 0; padding: 0; box-sizing: border-box; }
            html, body {
                background: transparent;
                width: 100%;
                height: 100%;
                display: flex;
                align-items: center;
                justify-content: center;
                overflow: hidden;
            }
            svg {
                width: 100%;
                height: 100%;
                max-width: ${sizePx}px;
                max-height: ${sizePx}px;
            }
            </style>
            </head>
            <body>
            $svgMarkup
            </body>
            </html>
        """.trimIndent()
        webView.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
        webView.visibility = View.VISIBLE
        imageView?.visibility = View.GONE
        onLoaded()
    }

    private fun overlayParamsMatching(anchor: View): FrameLayout.LayoutParams {
        val anchorParams = anchor.layoutParams as? FrameLayout.LayoutParams
            ?: FrameLayout.LayoutParams(anchor.width, anchor.height)
        return FrameLayout.LayoutParams(anchorParams)
    }

    private fun ensureImageView(anchor: View): ImageView {
        imageView?.let { return it }
        val iv = ImageView(container.context).apply {
            scaleType = this@PoltioTriggerIconLoader.scaleType
            clipToOutline = true
        }
        container.addView(iv, overlayParamsMatching(anchor))
        imageView = iv
        return iv
    }

    private fun ensureSvgWebView(anchor: View): WebView {
        svgWebView?.let { return it }
        val webView = PoltioNonInteractiveWebView(container.context).apply {
            setBackgroundColor(android.graphics.Color.TRANSPARENT)
            settings.javaScriptEnabled = false
            isVerticalScrollBarEnabled = false
            isHorizontalScrollBarEnabled = false
            isClickable = false
            isFocusable = false
            // Purely decorative — the trigger it sits on already carries the spoken label.
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        }
        container.addView(webView, overlayParamsMatching(anchor))
        svgWebView = webView
        return webView
    }
}

/**
 * A `WebView` that never takes part in touch handling, used purely to paint an SVG icon. A plain
 * `WebView` consumes every touch in `onTouchEvent` even with `isClickable = false`, so an icon
 * rendered on top of a trigger (e.g. the collapsed pill, where it covers most of the tap target)
 * would swallow the tap/swipe meant for the trigger. Reporting touches as unhandled lets them fall
 * through to the trigger underneath — the Android analogue of iOS's `isUserInteractionEnabled = false`.
 */
internal class PoltioNonInteractiveWebView(context: Context) : WebView(context) {
    @android.annotation.SuppressLint("ClickableViewAccessibility")
    override fun dispatchTouchEvent(event: MotionEvent): Boolean = false

    @android.annotation.SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean = false
}

/** Fetches [urlString]'s body, or `null` for a non-2xx answer. Blocking: call off the main thread. */
internal fun downloadBytes(urlString: String): ByteArray? {
    val connection = URL(urlString).openConnection() as HttpURLConnection
    return try {
        connection.connectTimeout = 15_000
        connection.readTimeout = 15_000
        if (connection.responseCode !in 200..299) return null
        connection.inputStream.use { it.readBytes() }
    } finally {
        connection.disconnect()
    }
}
