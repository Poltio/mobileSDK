import Foundation

/// Main entry point for the Poltio iOS SDK.
public final class PoltioSDK {
    /// Shared singleton instance of `PoltioSDK`.
    public static let shared = PoltioSDK()

    private var _clientKey: String?
    private var _isInitialized: Bool = false
    private var _sdkId: String?
    private var _puid: String?
    private var _puidLoaded: Bool = false
    private var _currentViewRequestId: UInt64 = 0

    private var _activeWidgetTask: URLSessionDataTask?
    private let _widgetCache = PoltioWidgetCache()

    private let queue = DispatchQueue(label: "com.poltio.sdk", attributes: .concurrent)

    private static let sdkIdStorageKey = "com.poltio.sdk.sdk_id"
    private static let puidStorageKey = "com.poltio.sdk.puid"

    /// The semantic version of this SDK build (e.g. "1.0.0"). Also sent to the Poltio API with
    /// every request so the backend can tell SDK releases apart.
    public static var version: String {
        PoltioSDKInfo.version
    }

    /// The active log level for the SDK.
    public static var logLevel: PoltioLogLevel {
        get { PoltioLogger.logLevel }
        set { PoltioLogger.logLevel = newValue }
    }

    /// Time-to-live in seconds for widget resolution in-memory cache (default: 300 seconds / 5 minutes).
    public static var cacheTTL: TimeInterval {
        get { shared.cacheTTL }
        set { shared.cacheTTL = newValue }
    }

    /// Instance property for cache TTL.
    var cacheTTL: TimeInterval {
        get { _widgetCache.defaultTTL }
        set { _widgetCache.defaultTTL = newValue }
    }

    /// Maximum number of widget responses retained in the in-memory cache (default: 100).
    public static var cacheLimit: Int {
        get { shared.cacheLimit }
        set { shared.cacheLimit = newValue }
    }

    /// Instance property for cache item limit.
    var cacheLimit: Int {
        get { _widgetCache.countLimit }
        set { _widgetCache.countLimit = newValue }
    }

    /// Clears the in-memory widget resolution cache.
    public static func clearCache() {
        shared.clearCache()
    }

    /// Instance method to clear the in-memory widget cache.
    func clearCache() {
        _widgetCache.clear()
    }

    /// Internal access to the widget cache (for unit testing).
    var widgetCache: PoltioWidgetCache {
        _widgetCache
    }

    /// The client key configured for this SDK session.
    public var clientKey: String? {
        queue.sync { _clientKey }
    }

    /// Indicates whether the SDK has been configured.
    public var isInitialized: Bool {
        queue.sync { _isInitialized }
    }

    /// SDK-generated unique identifier (source of truth for device tracking).
    /// Generated automatically on first access and persisted in local storage.
    public var sdkId: String {
        if let existingId = queue.sync(execute: { _sdkId }) {
            return existingId
        }

        return queue.sync(flags: .barrier) {
            if let existingId = self._sdkId {
                return existingId
            }

            if let persistedId = UserDefaults.standard.string(forKey: PoltioSDK.sdkIdStorageKey), !persistedId.isEmpty {
                self._sdkId = persistedId
                return persistedId
            }

            let newId = UUID().uuidString
            UserDefaults.standard.set(newId, forKey: PoltioSDK.sdkIdStorageKey)
            self._sdkId = newId
            return newId
        }
    }

    /// Developer-provided optional user identifier (PUID).
    public var puid: String? {
        let (loaded, cached) = queue.sync { (self._puidLoaded, self._puid) }
        if loaded {
            return cached
        }

        return queue.sync(flags: .barrier) {
            if self._puidLoaded {
                return self._puid
            }

            let persisted = UserDefaults.standard.string(forKey: PoltioSDK.puidStorageKey)
            self._puid = persisted
            self._puidLoaded = true
            return persisted
        }
    }

    private var _apiClient: PoltioAPIClient?

    /// The API client instance used for backend requests.
    var apiClient: PoltioAPIClient {
        get {
            if let existing = queue.sync(execute: { _apiClient }) {
                return existing
            }
            return queue.sync(flags: .barrier) {
                if let existing = self._apiClient {
                    return existing
                }
                let client = PoltioAPIClient()
                self._apiClient = client
                return client
            }
        }
        set {
            queue.sync(flags: .barrier) {
                _apiClient = newValue
            }
        }
    }

    init() {}

    #if DEBUG
        /// Resets the SDK state. Used exclusively for unit testing to prevent state pollution.
        func reset() {
            queue.sync(flags: .barrier) {
                self._clientKey = nil
                self._isInitialized = false
                self._puid = nil
                self._puidLoaded = false
                self._sdkId = nil
                self._apiClient = nil
                self._activeWidgetTask?.cancel()
                self._activeWidgetTask = nil
                self._currentViewRequestId = 0
                self._widgetCache.clear()
                self._widgetCache.defaultTTL = 300.0
                self._widgetCache.countLimit = 100
                UserDefaults.standard.removeObject(forKey: PoltioSDK.sdkIdStorageKey)
                UserDefaults.standard.removeObject(forKey: PoltioSDK.puidStorageKey)
                PoltioSDK.onWidgetEvent = nil
                PoltioSDK.onOpenURL = nil
                PoltioSDK.onAddToCart = nil
                #if canImport(UIKit)
                    PoltioSDK.onProductCard = nil
                #endif
            }
            PoltioLogger.logLevel = .warning
        }
    #endif

    // MARK: - Public Configuration API

    /// Configures the Poltio SDK with your publishable client key and optional log level.
    /// - Parameters:
    ///   - clientKey: Poltio client key (e.g. "poltio_test_pk...")
    ///   - useStage: Forces the stage (`true`) or production (`false`) API endpoint. Defaults to `nil`,
    ///     which auto-detects the environment from the app's build configuration: Debug builds resolve
    ///     to stage, Release builds (including TestFlight/App Store) resolve to production. Pass an
    ///     explicit value to override this detection.
    ///   - logLevel: Verbosity level of console logging (defaults to `.warning`). Use `.debug` during
    ///     integration to inspect requests, responses, and identifiers.
    /// - Returns: The configured shared instance.
    @discardableResult
    public static func configure(
        clientKey: String,
        useStage: Bool? = nil,
        logLevel: PoltioLogLevel = .warning
    ) -> PoltioSDK {
        shared.configure(clientKey: clientKey, useStage: useStage, logLevel: logLevel)
    }

    /// Instance method to configure the SDK.
    @discardableResult
    func configure(
        clientKey: String,
        useStage: Bool? = nil,
        logLevel: PoltioLogLevel = .warning
    ) -> PoltioSDK {
        let trimmedKey = clientKey.trimmingCharacters(in: .whitespacesAndNewlines)
        PoltioLogger.logLevel = logLevel

        guard !trimmedKey.isEmpty else {
            PoltioLogger.error("Client key cannot be empty.")
            return self
        }

        let environment = PoltioEnvironment.resolve(useStage: useStage)

        queue.sync(flags: .barrier) {
            self._clientKey = trimmedKey
            self._isInitialized = true
            self._apiClient = PoltioAPIClient(baseURL: environment.baseURL)
        }

        if environment == .stage {
            PoltioLogger.info("Using STAGE API endpoint (\(environment.baseURL)). Pass useStage: false to configure(clientKey:) once you're ready to point at production.")
        }

        PoltioLogger.info("Configured successfully (SDK version \(PoltioSDKInfo.version)).")
        PoltioLogger.debug("SDK ID: \(sdkId)")
        return self
    }

    // MARK: - Public User Identification API

    /// Identifies the user with an optional developer-provided user identifier (PUID).
    /// - Parameter puid: Optional developer-provided unique user identifier (pass nil or empty string to clear).
    public static func identify(puid: String?) {
        shared.identify(puid: puid)
    }

    /// Instance method to set or clear developer-provided PUID.
    func identify(puid: String?) {
        let trimmedPuid = puid?.trimmingCharacters(in: .whitespacesAndNewlines)

        queue.sync(flags: .barrier) {
            if let validPuid = trimmedPuid, !validPuid.isEmpty {
                self._puid = validPuid
                UserDefaults.standard.set(validPuid, forKey: PoltioSDK.puidStorageKey)
                PoltioLogger.debug("Identified user with PUID: '\(validPuid)'.")
            } else {
                self._puid = nil
                UserDefaults.standard.removeObject(forKey: PoltioSDK.puidStorageKey)
                PoltioLogger.debug("Cleared PUID.")
            }
            self._puidLoaded = true
        }
    }

    // MARK: - Public Event Tracking API

    /// Tracks an in-app event with optional parameters.
    ///
    /// Screen views (`"view"`, `"viewContent"`, `"view_content"`, case-insensitive) are the events
    /// that drive the SDK: each one resolves the widget configured for the screen's `url` (or
    /// `screen`/`page`) param via `/sdk/mobile/v1/widget` and shows or hides its floating trigger.
    /// Other event names are currently accepted and logged locally only — they are **not** sent to
    /// the Poltio API. To report a purchase for conversion attribution, use `recordPurchase(...)`.
    /// - Parameters:
    ///   - event: The event name (e.g. "view").
    ///   - params: Dictionary of event properties (e.g. ["url": "myapp://products/123"]).
    public static func track(event: String, params: [String: Any]? = nil) {
        shared.track(event: event, params: params)
    }

    /// Instance method to track an in-app event.
    func track(event: String, params: [String: Any]? = nil) {
        let trimmedEvent = event.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEvent.isEmpty else {
            PoltioLogger.error("Event name cannot be empty.")
            return
        }

        guard isInitialized, let key = clientKey else {
            PoltioLogger.warning("track called before configuration. Call PoltioSDK.configure(clientKey:) first.")
            return
        }

        var enrichedParams: [String: Any] = params ?? [:]
        let currentSdkId = sdkId
        enrichedParams["sdk_id"] = currentSdkId
        if let currentPuid = puid {
            enrichedParams["puid"] = currentPuid
        }

        PoltioLogger.debug("Event tracked: '\(trimmedEvent)', params: \(enrichedParams)")

        if isViewEvent(trimmedEvent) {
            let rawUrl: String = if let value = params?["url"] ?? params?["screen"] ?? params?["page"] {
                (value as? String) ?? (value as? URL)?.absoluteString ?? ""
            } else {
                ""
            }
            let targetURL = PoltioSDK.sanitizeOrFormatURL(rawUrl)
            let activePuid = puid

            // Check in-memory cache first
            if let cachedResult = _widgetCache.get(for: targetURL) {
                queue.sync(flags: .barrier) {
                    self._activeWidgetTask?.cancel()
                    self._activeWidgetTask = nil
                    self._currentViewRequestId &+= 1
                }

                switch cachedResult {
                case let .widget(widgetResponse):
                    PoltioLogger.debug("Using cached widget response for '\(targetURL)' (public_id: \(widgetResponse.publicId)).")
                    #if canImport(UIKit)
                        PoltioOverlayManager.shared.showTrigger(widget: widgetResponse, puid: activePuid)
                    #endif
                    deliverProductCard(for: widgetResponse, puid: activePuid)
                case .noWidget:
                    PoltioLogger.debug("Using cached negative widget resolution for '\(targetURL)' (no widget).")
                    #if canImport(UIKit)
                        PoltioOverlayManager.shared.hideTrigger()
                    #endif
                    deliverProductCard(for: nil, puid: nil)
                }
                return
            }

            // Cancel any in-flight widget resolution task for previous screen. The new request id is
            // captured inside the same barrier that increments it, so two concurrent `track` calls
            // can never end up sharing an id.
            let thisRequestId: UInt64 = queue.sync(flags: .barrier) {
                self._activeWidgetTask?.cancel()
                self._activeWidgetTask = nil
                self._currentViewRequestId &+= 1
                return self._currentViewRequestId
            }

            let task = apiClient.resolveMobileWidget(
                clientKey: key,
                deviceId: currentSdkId,
                targetURL: targetURL
            ) { [weak self] result in
                guard let self else { return }

                let isLatest: Bool = queue.sync {
                    thisRequestId == self._currentViewRequestId
                }

                guard isLatest else {
                    PoltioLogger.debug("Ignoring outdated widget resolution result for '\(targetURL)' (newer screen was already requested).")
                    return
                }

                switch result {
                case let .success(widgetResponse):
                    _widgetCache.set(result: .widget(widgetResponse), for: targetURL)
                    #if canImport(UIKit)
                        PoltioOverlayManager.shared.showTrigger(widget: widgetResponse, puid: activePuid)
                    #endif
                    deliverProductCard(for: widgetResponse, puid: activePuid)
                case let .failure(error):
                    #if canImport(UIKit)
                        PoltioOverlayManager.shared.hideTrigger()
                    #endif
                    deliverProductCard(for: nil, puid: nil)

                    if (error as? URLError)?.code == .resourceUnavailable {
                        _widgetCache.set(result: .noWidget, for: targetURL)
                    }

                    if (error as? URLError)?.code != .cancelled, (error as NSError).code != NSURLErrorCancelled {
                        PoltioLogger.warning("Widget resolution skipped/failed for '\(targetURL)': \(error.localizedDescription)")
                    }
                }
            }

            queue.sync(flags: .barrier) {
                if thisRequestId == self._currentViewRequestId {
                    self._activeWidgetTask = task
                } else {
                    // A newer screen already superseded this request before it could be stored;
                    // cancel it explicitly instead of letting it run to completion unused.
                    task?.cancel()
                }
            }
        }
    }

    // MARK: - Public Conversion Tracking API

    /// Records a completed purchase for conversion attribution ("recordMobilePurchase").
    /// Books the purchase against the Poltio session already recorded for this device (via
    /// `track(event: "view", ...)`), crediting revenue back to the recommendation that led to it.
    /// Fire-and-forget: performs the request on a background queue, suppresses all errors, and
    /// never blocks or throws — safe to call from a checkout-success handler.
    /// - Parameters:
    ///   - orderId: Unique order/transaction identifier. Used by the backend as a deduplication
    ///     key — retrying with the same `orderId` records the purchase once. Reusing an `orderId`
    ///     across distinct purchases silently drops revenue, so always pass a fresh one per order.
    ///   - value: Total monetary value of the purchase. Must be greater than zero.
    ///   - url: The checkout/success screen URL or deep link (e.g. "myapp://checkout/complete").
    ///     Must include a scheme and host.
    ///   - currency: Optional ISO 4217 currency code (e.g. "USD").
    ///   - items: Optional line items included in the purchase.
    ///   - eventTime: Optional time the purchase actually occurred (defaults to receipt time server-side when omitted).
    public static func recordPurchase(
        orderId: String,
        value: Double,
        url: String,
        currency: String? = nil,
        items: [PoltioPurchaseItem] = [],
        eventTime: Date? = nil
    ) {
        shared.recordPurchase(orderId: orderId, value: value, url: url, currency: currency, items: items, eventTime: eventTime)
    }

    /// Instance method to record a purchase.
    func recordPurchase(
        orderId: String,
        value: Double,
        url: String,
        currency: String? = nil,
        items: [PoltioPurchaseItem] = [],
        eventTime: Date? = nil
    ) {
        let trimmedOrderId = orderId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOrderId.isEmpty else {
            PoltioLogger.error("recordPurchase requires a non-empty orderId.")
            return
        }
        guard value > 0, value.isFinite else {
            PoltioLogger.error("recordPurchase requires a positive, finite value (received \(value)).")
            return
        }
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PoltioSDK.isValidConversionURL(trimmedURL) else {
            PoltioLogger.error("recordPurchase requires a valid url with a scheme and host (e.g. 'myapp://checkout/complete'); received '\(url)'.")
            return
        }
        guard isInitialized, let key = clientKey else {
            PoltioLogger.warning("recordPurchase called before configuration. Call PoltioSDK.configure(clientKey:) first.")
            return
        }

        let validItems = items.filter { item in
            let hasValidId = !item.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasValidValue = item.value.map { $0.isFinite && $0 >= 0 } ?? true
            let hasValidQuantity = item.quantity.map { $0 > 0 } ?? true
            let isValid = hasValidId && hasValidValue && hasValidQuantity
            if !isValid {
                PoltioLogger.warning("recordPurchase ignoring invalid item '\(item.id)' for order '\(trimmedOrderId)'.")
            }
            return isValid
        }

        apiClient.recordPurchase(
            clientKey: key,
            deviceId: sdkId,
            url: trimmedURL,
            orderId: trimmedOrderId,
            value: value,
            currency: currency,
            eventTime: eventTime,
            items: validItems
        )
    }

    // MARK: - Internal Impression Reporting

    /// Reports a widget impression ("cta-view") to the backend. Called exactly once by
    /// `PoltioOverlayManager` each time a floating trigger is actually displayed on screen (including
    /// when the widget came from cache), or by a standalone product card tile when it first appears —
    /// never on resolution alone, and never for a trigger that's suppressed (`floating-hide-button`,
    /// within its close-remember window, or an unsupported type).
    /// Fire-and-forget and safe to call before configuration; never blocks or throws.
    func reportCtaView(widget: PoltioWidgetResponse) {
        guard isInitialized, let key = clientKey else {
            PoltioLogger.debug("reportCtaView skipped — SDK not configured.")
            return
        }
        apiClient.reportCtaView(clientKey: key, deviceId: sdkId, publicId: widget.publicId, widgetId: widget.widgetId)
        // A stack's other cards each count an impression for their own content, without `widget_id`:
        // the backend counts a widget view only when it's sent, so the widget still gets one per display.
        for content in widget.overlayOptions.otherStackContents(excluding: widget.publicId) {
            apiClient.reportCtaView(clientKey: key, deviceId: sdkId, publicId: content, widgetId: nil)
        }
    }

    // MARK: - Public Trigger Control

    /// Hides the floating trigger currently on screen, if any (e.g. while the host app shows its own
    /// full-screen flow). The next `track(event: "view", ...)` resolves and shows triggers as usual.
    public static func hideTrigger() {
        #if canImport(UIKit)
            PoltioOverlayManager.shared.hideTrigger()
        #endif
    }

    // MARK: - Public Widget Event Bridge

    /// Optional callback invoked when the widget WebView emits a bridge event (e.g. "close", "complete",
    /// "leadSubmit"). The widget page communicates via
    /// `window.webkit.messageHandlers.poltioNative.postMessage({ event: "...", data: { ... } })`.
    /// Delivered on the main thread. Set this once, e.g. alongside `configure(clientKey:)`.
    public static var onWidgetEvent: ((_ event: String, _ data: [String: Any]?) -> Void)?

    /// Optional handler for links the widget would otherwise open outside the app — e.g. the product
    /// link on a result page. When set, the widget closes first, then this is called on the main
    /// thread: return `true` if your app handled `url`, or `false` to let the SDK hand it to the
    /// system as usual (Safari, or whichever app owns it). iOS never routes an app's own Universal
    /// Links back into it when the app opens them itself, so this is how product links land on your
    /// own screens.
    public static var onOpenURL: ((_ url: URL) -> Bool)?

    /// Optional handler for the widget's add-to-cart button — the in-app counterpart of the
    /// site-specific cart script the widget runs on the web. Called on the main thread with the widget
    /// still open: return `true` once you've added the item, or `false` to have the SDK open
    /// `item.url` like a tapped product link instead (through `onOpenURL`; also what happens when no
    /// handler is set).
    public static var onAddToCart: ((_ item: PoltioCartItem) -> Bool)?

    #if canImport(UIKit)
        /// Optional handler for the `product_card` trigger: an image tile your app places in its own
        /// product grid. Called on the main thread after each tracked screen resolves, with that
        /// screen's tile, or `nil` when it has none (remove any tile you placed earlier). Put
        /// `card.makeView()` at `card.position`.
        @available(iOSApplicationExtension, unavailable)
        public static var onProductCard: ((_ card: PoltioProductCard?) -> Void)?
    #endif

    // MARK: - Internal Helpers

    /// Hands the tracked screen's product card tile, or `nil`, to `onProductCard` on the main thread.
    private func deliverProductCard(for widget: PoltioWidgetResponse?, puid: String?) {
        #if canImport(UIKit)
            let card = widget.flatMap { PoltioProductCard(widget: $0, puid: puid) }
            DispatchQueue.main.async {
                PoltioSDK.onProductCard?(card)
            }
        #endif
    }

    /// Checks whether an event name corresponds to a view event.
    func isViewEvent(_ eventName: String) -> Bool {
        let lower = eventName.lowercased()
        return lower == "view" || lower == "viewcontent" || lower == "view_content"
    }

    /// Validates a purchase/conversion URL: must include a scheme and host. Unlike
    /// `sanitizeOrFormatURL`, this never substitutes a fallback domain — an invalid purchase URL
    /// is rejected outright so conversions are never silently misattributed to a synthesized address.
    static func isValidConversionURL(_ rawInput: String) -> Bool {
        guard let parsed = URL(string: rawInput) else {
            return false
        }
        return parsed.scheme != nil && parsed.host != nil
    }

    /// Sanitizes or formats a raw URL string to guarantee it contains a scheme and host required by the API.
    static func sanitizeOrFormatURL(_ rawInput: String) -> String {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "https://app.poltio.com/default"
        }

        if trimmed.contains("://") {
            // Decide whether encoding is needed by inspecting the actual characters present, not by
            // trusting `URL(string:)` to reject invalid input — Foundation's URL parser is lenient enough
            // to happily parse raw, unescaped spaces, so a "does it parse?" check can't distinguish
            // "already valid" from "needs encoding". '%' is deliberately NOT in the allowed set: any
            // percent sign — valid escape or stray/invalid one — routes through the normalization pass
            // below instead of being trusted as-is.
            let needsEncoding = trimmed.rangeOfCharacter(from: CharacterSet.poltioURLAllowed.inverted) != nil
            guard needsEncoding else {
                // No percent signs and nothing else needs escaping — already well-formed.
                return trimmed
            }

            // Normalize by decoding any existing percent-escapes back to raw characters first, then
            // re-encoding the whole thing from scratch. This handles literal unescaped characters
            // (spaces, etc.) and stray/invalid '%' signs (e.g. "50%off" -> "50%25off") consistently,
            // without double-encoding already-valid sequences (e.g. "%20" staying "%20", not "%2520").
            let decoded = trimmed.removingPercentEncoding ?? trimmed
            if let encoded = decoded.addingPercentEncoding(withAllowedCharacters: .poltioURLAllowed),
               let parsed = URL(string: encoded), parsed.scheme != nil, parsed.host != nil
            {
                return encoded
            }
            return trimmed
        }

        if let parsed = URL(string: trimmed), parsed.scheme != nil, parsed.host != nil {
            return trimmed
        }

        let cleanPath = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "https://app.poltio.com/\(cleanPath)"
    }
}

private extension CharacterSet {
    /// Broader than `.urlQueryAllowed`: covers the set of characters that are valid, unescaped,
    /// anywhere in a URL (scheme, path, query, or fragment), so an encoding pass doesn't escape
    /// delimiters like ':', '/', '#', '?'. '%' is intentionally excluded — after decoding, any
    /// remaining literal '%' should always be re-escaped to '%25' rather than treated as a
    /// pre-existing (and possibly invalid) escape prefix.
    static let poltioURLAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~:/?#[]@!$&'()*+,;=")
        return set
    }()
}
