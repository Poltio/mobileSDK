package com.poltio.sdk

import android.view.Gravity
import androidx.annotation.ColorInt
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder

/** Represents the response payload from `/sdk/mobile/v1/widget`. */
internal data class PoltioWidgetResponse(
    /** The unique public identifier of the Poltio widget. */
    val publicId: String,
    /** The overlay and trigger configuration options. */
    val overlayOptions: PoltioOverlayOptions,
    /** Optional scheduling start timestamp. */
    val startsAt: String? = null,
    /** Optional scheduling end timestamp. */
    val endsAt: String? = null,
    /**
     * Numeric widget identifier, reported as `widget_id` when the trigger is displayed
     * (`/sdk/mobile/v1/cta-view`). Distinct from [publicId]: under A/B testing, arms can share a
     * `publicId`, so the backend needs this to attribute an impression to a specific arm.
     */
    val widgetId: Int? = null,
) {
    companion object {
        fun fromJson(json: JSONObject): PoltioWidgetResponse {
            val publicId = json.optString("public_id", "")
            val overlayOptionsJson = json.optJSONObject("overlay_options") ?: JSONObject()
            return PoltioWidgetResponse(
                publicId = publicId,
                overlayOptions = PoltioOverlayOptions.fromJson(overlayOptionsJson),
                startsAt = json.optStringOrNull("starts_at"),
                endsAt = json.optStringOrNull("ends_at"),
                widgetId = json.optIntOrNull("id"),
            )
        }
    }
}

private fun JSONObject.optStringOrNull(key: String): String? =
    if (has(key) && !isNull(key)) getString(key) else null

private fun JSONObject.optIntOrNull(key: String): Int? =
    if (has(key) && !isNull(key)) {
        when (val value = opt(key)) {
            is Number -> value.toInt()
            is String -> value.toIntOrNull()
            else -> null
        }
    } else {
        null
    }

/**
 * Overlay presentation and style options for native triggers.
 *
 * Backed by a single normalized `Map<String, String>` (`fields`) rather than one stored property
 * per parameter — the mobile widget parameter surface (see `WIDGET_PARAMS.md`) is 60+ entries and
 * mirrors the web SDK's `data-poltio-*` attributes almost 1:1, so a per-field stored property with
 * duplicated mobile-override lookup logic doesn't scale. Every key (top-level and inside the
 * `mobile` override object) is normalized to kebab-case (`_` -> `-`) and merged into one map, with
 * `mobile` entries winning — that merge happens once at parse time instead of on every access.
 */
internal class PoltioOverlayOptions private constructor(private val fields: Map<String, String>) {

    override fun equals(other: Any?): Boolean = other is PoltioOverlayOptions && other.fields == fields
    override fun hashCode(): Int = fields.hashCode()

    // MARK: - Key normalization & lookup

    private fun field(vararg keys: String): String? {
        for (key in keys) {
            fields[key]?.let { return it }
        }
        return null
    }

    companion object {
        private const val CARD_DESIGN_TYPE_2025 = "2025-01"

        private fun normalizeKey(raw: String): String = raw.replace('_', '-').lowercase()

        private fun stringify(value: Any?): String? = when (value) {
            null, JSONObject.NULL -> null
            is String -> value
            is Int -> value.toString()
            is Long -> value.toString()
            is Double -> if (value == value.toLong().toDouble()) value.toLong().toString() else value.toString()
            is Boolean -> if (value) "true" else "false"
            else -> null
        }

        private fun boolValue(raw: String?, default: Boolean): Boolean {
            val normalized = raw?.trim()?.lowercase()
            if (normalized.isNullOrEmpty()) return default
            return normalized == "true" || normalized == "1"
        }

        private fun numericValue(raw: String?): Double? {
            val trimmed = raw?.trim()
            if (trimmed.isNullOrEmpty()) return null
            return trimmed.toDoubleOrNull()
        }

        /**
         * Merges the top-level object and its nested `mobile` override object (mobile wins) into
         * one normalized-key map.
         */
        private fun buildFields(raw: JSONObject): Map<String, String> {
            val result = LinkedHashMap<String, String>()
            val keys = raw.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                if (key == "mobile") continue
                stringify(raw.opt(key))?.let { result[normalizeKey(key)] = it }
            }

            raw.optJSONObject("mobile")?.let { mobile ->
                val mobileKeys = mobile.keys()
                while (mobileKeys.hasNext()) {
                    val key = mobileKeys.next()
                    stringify(mobile.opt(key))?.let { result[normalizeKey(key)] = it }
                }
            }
            return result
        }

        fun fromJson(raw: JSONObject): PoltioOverlayOptions = PoltioOverlayOptions(buildFields(raw))

        /** Resolves a stored image [path] against [cdnPrefix]; an absolute `http(s)` URL is returned as is. */
        fun resolvedImageUrl(path: String?, cdnPrefix: String): String? {
            val trimmed = path?.trim()
            if (trimmed.isNullOrEmpty()) return null
            if (trimmed.startsWith("http://", ignoreCase = true) || trimmed.startsWith("https://", ignoreCase = true)) return trimmed
            return "${cdnPrefix.trim('/')}/${trimmed.trim('/')}"
        }

        /** Resolves a raw color string, falling back to a caller-provided default. */
        @ColorInt
        fun resolvedColor(raw: String?, @ColorInt fallback: Int): Int = PoltioColorParser.parse(raw) ?: fallback

        /**
         * Parses a CSS length string (`"1.75em"`, `"1rem"`, `"16px"`, `"16"`) into dp.
         * `em`/`rem` are resolved against a 16dp base, matching typical browser defaults.
         */
        fun cssLength(raw: String?, default: Float): Float {
            val trimmed = raw?.trim()?.lowercase()
            if (trimmed.isNullOrEmpty()) return default
            return when {
                trimmed.endsWith("rem") -> trimmed.dropLast(3).toFloatOrNull()?.times(16f) ?: default
                trimmed.endsWith("em") -> trimmed.dropLast(2).toFloatOrNull()?.times(16f) ?: default
                trimmed.endsWith("px") -> trimmed.dropLast(2).toFloatOrNull() ?: default
                else -> trimmed.toFloatOrNull() ?: default
            }
        }

        /** Maps a CSS numeric font-weight string (`"400"`...`"900"`) to a bold/regular flag. */
        fun isBoldWeight(raw: String?, default: Boolean): Boolean {
            val value = numericValue(raw) ?: return default
            return value >= 600.0
        }

        /** Maps a CSS flexbox alignment keyword (`flex-start`/`center`/`flex-end`, or `left`/`right`) to a `Gravity` constant. */
        fun textAlignment(raw: String?, default: Int): Int {
            val value = raw?.trim()?.lowercase()
            if (value.isNullOrEmpty()) return default
            return when (value) {
                "flex-start", "left", "start" -> Gravity.START
                "center" -> Gravity.CENTER_HORIZONTAL
                "flex-end", "right", "end" -> Gravity.END
                else -> default
            }
        }
    }

    // MARK: - Trigger type resolution

    /** Resolved trigger type string, ignoring the `isCardTrigger` heuristic fallback (used internally). */
    private val rawTriggerType: String?
        get() = field("trigger-type")?.trim()?.lowercase()

    /** The resolved trigger type (e.g. "box", "pill", "card"), respecting mobile overrides if present. */
    val triggerType: String?
        get() = rawTriggerType ?: if (isCardTrigger) "card" else null

    /** Convenience check for box trigger type. */
    val isBoxTrigger: Boolean get() = rawTriggerType == "box"

    /** Convenience check for pill trigger type. */
    val isPillTrigger: Boolean get() = rawTriggerType == "pill"

    /** Convenience check for the stack ("Multi") trigger type: 2–5 glass cards, each opening its own content. */
    val isStackTrigger: Boolean get() = rawTriggerType == "stack"

    /** `product_card`: no floating trigger, an image tile the host places in its own grid ([PoltioSDK.onProductCard]). */
    val isProductCardTrigger: Boolean get() = rawTriggerType == "product_card"

    /** Convenience check for card trigger type (rounded slideover/card trigger). */
    val isCardTrigger: Boolean
        get() {
            if (isBoxTrigger || isPillTrigger || isStackTrigger || isProductCardTrigger) return false
            val raw = rawTriggerType
            if (raw == "card" || raw == "slideover" || raw == CARD_DESIGN_TYPE_2025) return true
            val designType = floatingDesignType?.trim()?.lowercase()
            if (designType == CARD_DESIGN_TYPE_2025 || designType == "card" || designType == "slideover") return true
            val displayType = floatingDisplayType?.trim()?.lowercase()
            if (displayType == "slideover" || displayType == "card") return true
            if (floatingTitle != null || floatingDesc != null) return true
            return false
        }

    /** Convenience check whether initial state should be active (auto-expand then auto-collapse). */
    val isInitialActive: Boolean
        get() = floatingInitialPosition?.trim()?.lowercase() == "active"

    /**
     * Convenience check whether the trigger should start in its expanded state at all
     * (`active`, which also auto-collapses, or `expanded`, which stays open).
     */
    val isInitialExpanded: Boolean
        get() {
            val value = floatingInitialPosition?.trim()?.lowercase()
            return value == "active" || value == "expanded"
        }

    // MARK: - identity / iframe query params (passed through to the WebView URL)

    val content: String? get() = field("widget-content")
    val customId: String? get() = field("widget-custom-id")
    val loc: String? get() = field("widget-loc")
    val resultfit: String? get() = field("widget-resultfit")
    val disclaimer: String? get() = field("widget-disclaimer")

    // MARK: - common

    val floatingDesignType: String? get() = field("floating-design-type")
    val floatingDisplayType: String? get() = field("floating-display-type")
    val floatingBgColor: String? get() = field("floating-bgcolor", "floating-bg-color")
    val widgetBg: String? get() = field("widget-bgcolor")
    val widgetBgImage: String? get() = field("widget-bg-image")
    val floatingTitle: String? get() = field("floating-title")
    val floatingDesc: String? get() = field("floating-desc")
    val floatingZindexRaw: String? get() = field("floating-zindex")
    val floatingZindex: Double get() = numericValue(floatingZindexRaw) ?: 100.0

    /**
     * Custom font family name, respecting mobile overrides. Decoded for parity only: unlike
     * iOS's `UIFont(name:)`, Android has no API to resolve an arbitrary font family name to a
     * `Typeface` the host app registered elsewhere, so triggers always render with the system font.
     */
    val floatingFontFamily: String? get() = field("floating-font-family")
    val floatingMobileTopBorderRadius: String? get() = field("floating-mobile-top-border-radius")
    val hideButton: Boolean get() = boolValue(field("floating-hide-button"), false)
    val floatingPosition: String? get() = field("floating-position")

    /** Vertical component of `floatingPosition` (`top`/`center`/`bottom`), default `bottom`. */
    val verticalPosition: String
        get() = (floatingPosition ?: "bottom-right").split("-", limit = 2).firstOrNull() ?: "bottom"

    /** Horizontal component of `floatingPosition` (`left`/`right`), default `right`. */
    val horizontalPosition: String
        get() {
            val parts = (floatingPosition ?: "bottom-right").split("-", limit = 2)
            return if (parts.size > 1) parts[1] else "right"
        }

    /** Whether the trigger docks on the left screen edge; anything else docks on the right. */
    val isLeftDocked: Boolean get() = horizontalPosition == "left"

    val floatingInitialPosition: String? get() = field("floating-initial-position")

    /** Scroll offset (px) at which the JS SDK reveals the trigger. No native equivalent; decoded for parity only. */
    val floatingScrollThreshold: Double get() = numericValue(field("floating-scroll-threshold")) ?: 300.0

    val floatingSvg: String? get() = field("floating-svg")

    /** Whether a card, pill or box trigger also comes with a product card tile. */
    val productCardEnabled: Boolean get() = boolValue(field("floating-product-card-enabled"), false)

    // MARK: - card

    val floatingButtonText: String? get() = field("floating-buttontext", "floating-button-text", "floating-bar-text-button")
    val floatingTextColor: String? get() = field("floating-textcolor", "floating-text-color")
    val floatingIconColor: String? get() = field("floating-icon-color", "floating-widget-icon-color")

    /** Whether the Poltio branding mark is shown in the expanded card (default true), respecting mobile overrides. */
    val showLogo: Boolean get() = boolValue(field("floating-show-logo"), true)

    // MARK: - pill

    val textFirst: String? get() = field("floating-text-first")
    val textSecond: String? get() = field("floating-text-second")
    val textThird: String? get() = field("floating-text-third")
    val textColorFirst: String? get() = field("floating-text-color-first")
    val textColorSecond: String? get() = field("floating-text-color-second")
    val textColorThird: String? get() = field("floating-text-color-third")
    val pulsateColor: String? get() = field("floating-pulsate-color")
    val showPulsate: Boolean get() = boolValue(field("floating-show-pulsate"), true)
    val pillStartMode: String? get() = field("floating-pill-start-mode")
    val pillShowCloseButton: Boolean get() = boolValue(field("floating-pill-show-close-button"), false)
    val pillCloseRememberDuration: Double get() = numericValue(field("floating-pill-close-remember-duration")) ?: 48.0

    // MARK: - stack

    /**
     * The stack trigger's cards (`floating-stack-cards`, a JSON string of 2–5 cards), in panel order
     * with the front card first. `null` when the field is missing, unreadable, out of range, or a card
     * lacks its content or title, so the trigger is skipped rather than half drawn.
     */
    val stackCards: List<PoltioStackCard>?
        get() {
            val raw = field("floating-stack-cards") ?: return null
            val cards = try {
                val array = JSONArray(raw)
                List(array.length()) { PoltioStackCard.fromJson(array.getJSONObject(it)) }
            } catch (error: Exception) {
                return null
            }
            if (cards.size !in 2..5 || cards.any { it.content.isBlank() || it.title.isBlank() }) return null
            return cards
        }

    /** The contents a stack reports an impression for besides the widget's own [publicId]: every other
     * card's content, once each, in card order. Empty for any other trigger. */
    fun otherStackContents(publicId: String): List<String> =
        if (isStackTrigger) stackCards.orEmpty().map { it.content }.distinct() - publicId else emptyList()

    /** Whether the stack draws its fan as small pills (`floating-stack-format` `compact`) instead of vertical cards (`expanded`, the default). */
    val isStackCompact: Boolean get() = field("floating-stack-format")?.trim()?.lowercase() == "compact"

    /** The folded pill's button text (`floating-stack-pill-button`); empty shows a chevron. */
    val stackPillButton: String get() = field("floating-stack-pill-button")?.trim().orEmpty()

    /** A stack text size (`floating-stack-<name>-size`, px at web's 16px desktop scale, 10–20) in the
     * trigger's em, so it scales like web's; null keeps the built-in size. */
    fun stackTextSize(name: String): Float? =
        field("floating-stack-$name-size")?.trim()?.toFloatOrNull()?.takeIf { it in 10f..20f }?.let { it / 16f }

    // MARK: - box

    val floatingImg: String? get() = field("floating-img")
    val floatingBoxTextFirst: String? get() = field("floating-box-text-first")
    val floatingBoxTextSecond: String? get() = field("floating-box-text-second")
    val boxTextColorFirst: String? get() = field("floating-box-text-color-first")
    val boxTextColorSecond: String? get() = field("floating-box-text-color-second")
    val boxBgColorFirst: String? get() = field("floating-box-bg-color-first")
    val boxBgColorSecond: String? get() = field("floating-box-bg-color-second")
    val boxTextFirstFontSizeRaw: String? get() = field("floating-box-text-first-font-size")
    val boxTextFirstFontWeightRaw: String? get() = field("floating-box-text-first-font-weight")
    val boxTextSecondFontSizeRaw: String? get() = field("floating-box-text-second-font-size")
    val boxTextSecondFontWeightRaw: String? get() = field("floating-box-text-second-font-weight")
    val boxTextAlignFirstRaw: String? get() = field("floating-box-text-align-first")
    val boxTextAlignSecondRaw: String? get() = field("floating-box-text-align-second")
    val boxStartMode: String? get() = field("floating-box-start-mode")

    /** Whether the box should auto-expand on host scroll (default true). No generic host-scroll hook is available natively; decoded for parity only. */
    val boxOpenOnScroll: Boolean get() = boolValue(field("floating-box-open-on-scroll"), true)

    /** Milliseconds after which the box auto-expands once, if set. `null` disables auto-expand. */
    val boxOpenOnTime: Double? get() = numericValue(field("floating-box-open-on-time"))
    val boxShowCloseButton: Boolean get() = boolValue(field("floating-box-show-close-button"), false)
    val boxCloseRememberDuration: Double get() = numericValue(field("floating-box-close-remember-duration")) ?: 48.0

    /** Uniform scale factor applied to the box trigger's dimensions (default 1), clamped by callers to a sane range. */
    val boxResize: Double get() = numericValue(field("floating-box-resize")) ?: 1.0
    val boxFullImageMode: Boolean get() = boolValue(field("floating-box-full-image-mode"), false)

    // MARK: - product_card

    val productChildNumber: String? get() = field("floating-product-child-number")
    val productImage: String? get() = field("floating-product-image")

    /** The tile fills the cell the host gives it; off, it keeps the image's own ratio. */
    val productFitRow: Boolean get() = boolValue(field("floating-product-fit-row"), false)

    /** `floating-product-image-fit: contain`; anything else is `cover`, as on the web. */
    val productImageFitContain: Boolean get() = field("floating-product-image-fit")?.trim()?.lowercase() == "contain"
    val productImagePosition: String? get() = field("floating-product-image-position")
    val productBgColor: String? get() = field("floating-product-bg-color")

    /**
     * `floating-product-image-position` (CSS `object-position`) as the share of the free space left
     * of and above the image: keywords and percentages; anything else is the centre.
     */
    val productImageAnchor: Pair<Float, Float>
        get() {
            fun fraction(token: String): Float = when (token) {
                "left", "top" -> 0f
                "right", "bottom" -> 1f
                else -> if (token.endsWith("%")) token.dropLast(1).toFloatOrNull()?.div(100f) ?: 0.5f else 0.5f
            }
            val vertical = listOf("top", "bottom")
            var tokens = productImagePosition.orEmpty().lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }.take(2)
            tokens = when {
                tokens.isEmpty() -> return 0.5f to 0.5f
                tokens.size == 1 -> if (tokens[0] in vertical) listOf("center", tokens[0]) else listOf(tokens[0], "center")
                tokens[0] in vertical || tokens[1] in listOf("left", "right") -> tokens.reversed()
                else -> tokens
            }
            return fraction(tokens[0]) to fraction(tokens[1])
        }

    /**
     * The tile image. The dashboard stores a path in the `poltio` bucket (its own preview loads it
     * from there); a full URL is used as is.
     */
    val resolvedProductImageUrl: String?
        get() {
            val raw = productImage?.trim()
            if (raw.isNullOrEmpty()) return null
            if (raw.startsWith("http://") || raw.startsWith("https://")) return raw
            val path = raw.trim('/')
            // Decoded first so a path already written with `%28` isn't encoded twice (a stray `%` keeps
            // the raw path); URI then encodes a space or non-ASCII name, as iOS does.
            val decoded = runCatching { URLDecoder.decode(path.replace("+", "%2B"), "UTF-8") }.getOrDefault(path)
            return runCatching {
                URI("https", "storage.googleapis.com", "/poltio/$decoded", null).toASCIIString()
            }.getOrNull()
        }

    // Web-only: CSS selectors that place the tile in the page, with no native meaning.
    val productParent: String? get() = field("floating-product-parent")
    val productParentNumber: String? get() = field("floating-product-parent-number")
    val productSibling: String? get() = field("floating-product-sibling")

    // MARK: - iframe (decoded for parity; DOM-embedding only, no native equivalent)

    val parentId: String? get() = field("floating-parent-id")
    val parentClassName: String? get() = field("floating-parent-class-name")
    val parentHeight: String? get() = field("floating-parent-height")

    // MARK: - Resolved (Android) values

    /** Resolved background color with fallback to Poltio vibrant blue (`#00A3FF`). */
    @get:ColorInt
    val resolvedBgColor: Int get() = PoltioColorParser.parse(floatingBgColor) ?: PoltioColorParser.parse("#00A3FF")!!

    /** Resolved text color with fallback to white. */
    @get:ColorInt
    val resolvedTextColor: Int get() = PoltioColorParser.parse(floatingTextColor) ?: android.graphics.Color.WHITE

    /** Resolved icon/accent color with fallback to deep navy (`#1E3D54`). */
    @get:ColorInt
    val resolvedIconColor: Int get() = PoltioColorParser.parse(floatingIconColor) ?: PoltioColorParser.parse("#1E3D54")!!

    /** Resolved widget/panel background color with fallback to white. */
    @get:ColorInt
    val resolvedWidgetBgColor: Int get() = PoltioColorParser.parse(widgetBg) ?: android.graphics.Color.WHITE

    /** Parsed box header font size in dp (default 16dp / "1rem"). */
    val boxTextFirstFontSize: Float get() = cssLength(boxTextFirstFontSizeRaw, 16f)

    /** Parsed box header font weight (default bold / "700"). */
    val boxTextFirstFontWeight: Boolean get() = isBoldWeight(boxTextFirstFontWeightRaw, true)

    /** Parsed box footer font size in dp (default 20dp / "1.25rem"). */
    val boxTextSecondFontSize: Float get() = cssLength(boxTextSecondFontSizeRaw, 20f)

    /** Parsed box footer font weight (default bold / "700"). */
    val boxTextSecondFontWeight: Boolean get() = isBoldWeight(boxTextSecondFontWeightRaw, true)

    /** Parsed box header text alignment (default `Gravity.START` / "flex-start"). */
    val boxTextAlignFirst: Int get() = textAlignment(boxTextAlignFirstRaw, Gravity.START)

    /** Parsed box footer text alignment (default `Gravity.START` / "flex-start"). */
    val boxTextAlignSecond: Int get() = textAlignment(boxTextAlignSecondRaw, Gravity.START)

    /** Parsed top-corner radius in dp (default 28dp / "1.75em"). */
    val resolvedMobileTopBorderRadius: Float get() = cssLength(floatingMobileTopBorderRadius, 28f)

    /**
     * Resolves the full URL for `floatingImg` or `floatingSvg`.
     * If `floatingImg`/`floatingSvg` is an absolute URL (`http://` or `https://`), it is returned directly.
     * If it is a relative path (e.g. `widget/1787042301.079.svg`), it is resolved using the CDN prefix:
     * - For pill triggers / `floatingSvg`: `https://cdn.poltio.com/40x40/`
     * - For box triggers: `https://cdn.poltio.com/240x120/`
     */
    fun resolvedImageUrl(cdnPrefix: String? = null): String? {
        val rawImgPath = listOfNotNull(floatingSvg, floatingImg)
            .map { it.trim() }
            .firstOrNull { it.isNotEmpty() } ?: return null

        val cleanPath = rawImgPath.trim('/')
        val hasValidSvg = !(floatingSvg?.trim().isNullOrEmpty())
        val defaultPrefix = if (isPillTrigger || hasValidSvg || cleanPath.endsWith(".svg")) {
            "https://cdn.poltio.com/40x40"
        } else {
            "https://cdn.poltio.com/240x120"
        }
        return resolvedImageUrl(rawImgPath, cdnPrefix ?: defaultPrefix)
    }
}

/** One card of the stack trigger, from the `floating-stack-cards` JSON. [content] and [title] are
 * required; everything else falls back to a default when missing. */
internal data class PoltioStackCard(
    /** Public id of the Poltio content this card opens. */
    val content: String,
    val title: String,
    /** Stored image path or URL for the round image; the round area shows the card color without one. */
    val image: String? = null,
    val desc: String? = null,
    val button: String? = null,
    val textColor: String? = null,
    val bg: String? = null,
    val buttonBg: String? = null,
    /** Card opacity in percent, 40–100. */
    val opacity: Double? = null,
) {
    /** The card image, resolved like the trigger icon, sized for the round slot. */
    val imageUrl: String? get() = PoltioOverlayOptions.resolvedImageUrl(image, "https://cdn.poltio.com/160x160")

    /** [opacity] as an alpha, clamped to the panel's 40–100 range (default 80). */
    val alpha: Float get() = ((opacity ?: 80.0).coerceIn(40.0, 100.0) / 100.0).toFloat()

    companion object {
        fun fromJson(json: JSONObject) = PoltioStackCard(
            content = json.getString("content").trim(),
            title = json.getString("title"),
            image = json.optStringOrNull("image"),
            desc = json.optStringOrNull("desc"),
            button = json.optStringOrNull("button"),
            textColor = json.optStringOrNull("text_color"),
            bg = json.optStringOrNull("bg"),
            buttonBg = json.optStringOrNull("button_bg"),
            // The panel sends opacity as a string ("80"); a number is read too.
            opacity = json.opt("opacity").let { (it as? Number)?.toDouble() ?: (it as? String)?.trim()?.toDoubleOrNull() },
        )
    }
}
