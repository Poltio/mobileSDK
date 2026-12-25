package com.poltio.sdk.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.view.View
import com.poltio.sdk.PoltioColorParser
import com.poltio.sdk.PoltioExecutors
import com.poltio.sdk.PoltioLogger
import com.poltio.sdk.PoltioProductCard
import java.lang.ref.WeakReference

/**
 * The product card tile. With `floating-product-fit-row` it fills the size the host gives it
 * (cover or contain over the background colour); without, it takes the image's own ratio.
 */
internal class PoltioProductCardView(context: Context, private val card: PoltioProductCard) : View(context) {
    private val options = card.widget.overlayOptions
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val imageRect = RectF()
    private val contain = !options.productFitRow || options.productImageFitContain
    private val anchor = if (options.productFitRow) options.productImageAnchor else 0.5f to 0.5f
    private var bitmap: Bitmap? = card.bitmap

    init {
        if (options.productFitRow) PoltioColorParser.parse(options.productBgColor)?.let { setBackgroundColor(it) }
        setOnClickListener { card.openWidget() }
        PoltioTriggerAccessibility.configureAsButton(this, PoltioTriggerAccessibility.label(options.floatingTitle))
        if (bitmap == null) loadImage()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        card.tileDidAppear()
    }

    override fun setPressed(pressed: Boolean) {
        super.setPressed(pressed)
        alpha = if (pressed) 0.85f else 1f
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val image = bitmap
        if (options.productFitRow || image == null || image.width <= 0 || MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY) {
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
            return
        }
        val width = MeasureSpec.getSize(widthMeasureSpec)
        setMeasuredDimension(width, resolveSize(width * image.height / image.width, heightMeasureSpec))
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val image = bitmap ?: return
        fitImage(image.width.toFloat(), image.height.toFloat(), width.toFloat(), height.toFloat(), contain, anchor, imageRect)
        canvas.save()
        canvas.clipRect(0, 0, width, height)
        canvas.drawBitmap(image, null, imageRect, paint)
        canvas.restore()
    }

    private fun loadImage() {
        val url = options.resolvedProductImageUrl ?: return
        val maxPx = resources.displayMetrics.widthPixels
        // A download can outlive the screen: hold the view (and its Activity) weakly until it lands.
        val viewRef = WeakReference(this)
        val tileCard = card
        PoltioExecutors.io.execute {
            val loaded = runCatching { downloadBytes(url)?.let { decodeSampled(it, maxPx) } }.getOrNull()
            if (loaded == null) {
                PoltioLogger.warning { "Product card image failed to load from '$url'." }
                return@execute
            }
            tileCard.bitmap = loaded
            PoltioExecutors.runOnMain {
                val view = viewRef.get() ?: return@runOnMain
                view.bitmap = loaded
                view.requestLayout()
                view.invalidate()
            }
        }
    }

    internal companion object {
        /**
         * Where an image goes in a [width] x [height] box, scaled to cover or fit inside it, with the
         * free space split by [anchor] like CSS `object-position`.
         */
        fun fitImage(
            imageWidth: Float,
            imageHeight: Float,
            width: Float,
            height: Float,
            contain: Boolean,
            anchor: Pair<Float, Float>,
            into: RectF,
        ): RectF {
            if (imageWidth <= 0f || imageHeight <= 0f) return into.apply { set(0f, 0f, width, height) }
            val scale = if (contain) minOf(width / imageWidth, height / imageHeight) else maxOf(width / imageWidth, height / imageHeight)
            val left = (width - imageWidth * scale) * anchor.first
            val top = (height - imageHeight * scale) * anchor.second
            return into.apply { set(left, top, left + imageWidth * scale, top + imageHeight * scale) }
        }

        /** Decodes [bytes] at no more than about [maxPx] on the long side: a tile never needs a camera-sized bitmap. */
        fun decodeSampled(bytes: ByteArray, maxPx: Int): Bitmap? {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            val limit = maxPx.coerceAtLeast(1)
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= limit) sample *= 2
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
        }
    }
}
