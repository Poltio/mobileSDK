@testable import PoltioSDK
import XCTest
#if canImport(UIKit)
    import WebKit
#endif

/// Helper mock URLProtocol for testing network requests without hitting live servers.
final class MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var _requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data?))?

    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data?))? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _requestHandler
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _requestHandler = newValue
        }
    }

    private var isStopped = false

    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard !isStopped else { return }

        guard let handler = MockURLProtocol.requestHandler else {
            client?.urlProtocol(
                self,
                didFailWithError: NSError(
                    domain: NSURLErrorDomain,
                    code: NSURLErrorCancelled,
                    userInfo: [NSLocalizedDescriptionKey: "Handler is not set."]
                )
            )
            return
        }

        do {
            let (response, data) = try handler(request)
            guard !isStopped else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let data {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            guard !isStopped else { return }
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        isStopped = true
    }
}

final class PoltioSDKTests: XCTestCase {
    private var activeSessions: [URLSession] = []

    override func tearDown() {
        super.tearDown()
        PoltioSDK.shared.reset()
        PoltioTriggerDismissalStore.reset()
        MockURLProtocol.requestHandler = nil
        for session in activeSessions {
            session.invalidateAndCancel()
        }
        activeSessions.removeAll()
    }

    private func createMockSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        activeSessions.append(session)
        return session
    }

    func testConfigureWithValidKey() {
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "poltio_test_pk_12345")

        XCTAssertTrue(sdk.isInitialized)
        XCTAssertEqual(sdk.clientKey, "poltio_test_pk_12345")
        XCTAssertFalse(sdk.sdkId.isEmpty)
    }

    func testConfigureAutoDetectsEnvironmentMatchingBuildConfiguration() {
        // With no `useStage` override, the resolved base URL must match automatic detection for
        // whatever build configuration is executing this test (Debug vs. Release).
        let sdk = PoltioSDK()
        sdk.configure(clientKey: "pk_test_auto_env")

        #if DEBUG
            XCTAssertEqual(sdk.apiClient.baseURLForTesting, PoltioAPIClient.stageBaseURL)
        #else
            XCTAssertEqual(sdk.apiClient.baseURLForTesting, PoltioAPIClient.productionBaseURL)
        #endif
    }

    func testConfigureWithUseStageFalseForcesProduction() {
        let sdk = PoltioSDK()
        sdk.configure(clientKey: "pk_test_force_prod", useStage: false)

        XCTAssertEqual(sdk.apiClient.baseURLForTesting, PoltioAPIClient.productionBaseURL)
    }

    func testConfigureWithUseStageTrueForcesStage() {
        let sdk = PoltioSDK()
        sdk.configure(clientKey: "pk_test_force_stage", useStage: true)

        XCTAssertEqual(sdk.apiClient.baseURLForTesting, PoltioAPIClient.stageBaseURL)
    }

    func testConfigureWithEmptyKeyFails() {
        let sdk = PoltioSDK()
        sdk.configure(clientKey: "   ")

        XCTAssertFalse(sdk.isInitialized)
        XCTAssertNil(sdk.clientKey)
    }

    func testSDKIdIsGeneratedAndPersisted() {
        let sdk = PoltioSDK.shared
        let generatedId = sdk.sdkId

        XCTAssertFalse(generatedId.isEmpty)
        XCTAssertEqual(sdk.sdkId, generatedId, "sdkId should remain consistent across calls")
    }

    func testIdentifySetsAndClearsPuid() {
        let sdk = PoltioSDK.shared

        XCTAssertNil(sdk.puid)

        PoltioSDK.identify(puid: "user_puid_98765")
        XCTAssertEqual(sdk.puid, "user_puid_98765")

        PoltioSDK.identify(puid: "   user_puid_54321   ")
        XCTAssertEqual(sdk.puid, "user_puid_54321")

        PoltioSDK.identify(puid: "")
        XCTAssertNil(sdk.puid)

        PoltioSDK.identify(puid: "user_puid_123")
        XCTAssertEqual(sdk.puid, "user_puid_123")

        PoltioSDK.identify(puid: nil)
        XCTAssertNil(sdk.puid)
    }

    func testIsViewEventDetection() {
        let sdk = PoltioSDK.shared
        XCTAssertTrue(sdk.isViewEvent("view"))
        XCTAssertTrue(sdk.isViewEvent("VIEW"))
        XCTAssertTrue(sdk.isViewEvent("ViewContent"))
        XCTAssertTrue(sdk.isViewEvent("view_content"))
        XCTAssertFalse(sdk.isViewEvent("TrackConversion"))
        XCTAssertFalse(sdk.isViewEvent("purchase"))
    }

    func testSanitizeOrFormatURL() {
        // Full URLs with scheme and host should remain intact
        let fullURL = "https://www.poltio.com/products/sneakers?color=black"
        XCTAssertEqual(PoltioSDK.sanitizeOrFormatURL(fullURL), fullURL)

        let deepLink = "app://pdp/123"
        XCTAssertEqual(PoltioSDK.sanitizeOrFormatURL(deepLink), deepLink)

        // Absolute URIs with unencoded spaces or query parameters should be percent-encoded rather than prepended
        let urlWithSpaces = "https://example.com/pdp?name=foo bar"
        XCTAssertEqual(PoltioSDK.sanitizeOrFormatURL(urlWithSpaces), "https://example.com/pdp?name=foo%20bar")

        // Bare paths or names should be formatted with scheme and host
        XCTAssertEqual(PoltioSDK.sanitizeOrFormatURL("pdp"), "https://app.poltio.com/pdp")
        XCTAssertEqual(PoltioSDK.sanitizeOrFormatURL("/home/screen/"), "https://app.poltio.com/home/screen")
        XCTAssertEqual(PoltioSDK.sanitizeOrFormatURL(""), "https://app.poltio.com/default")
    }

    func testTrackViewEventWithFoundationURLObject() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_url_obj")

        let client = PoltioAPIClient(session: mockSession)
        sdk.apiClient = client

        let expectation = expectation(description: "Foundation URL object converted to string in API call")

        MockURLProtocol.requestHandler = { request in
            if let bodyData = request.httpBody ?? request.httpBodyStreamData(),
               let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: String]
            {
                XCTAssertEqual(json["url"], "https://www.poltio.com/checkout")
            } else {
                XCTFail("Failed to parse request body")
            }
            expectation.fulfill()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let dummyWidgetJSON = """
            {"public_id":"dummy_1","overlay_options":{"trigger-type":"box"}}
            """
            return (response, Data(dummyWidgetJSON.utf8))
        }

        guard let urlObj = URL(string: "https://www.poltio.com/checkout") else {
            XCTFail("Invalid URL")
            return
        }

        PoltioSDK.track(event: "view", params: ["url": urlObj])
        waitForExpectations(timeout: 2.0)
    }

    func testResolveMobileWidgetAPIClientRequestFormatting() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let expectation = expectation(description: "Network request completion")

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Poltio-SDK-Key"), "pk_test_key_123")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(request.url?.absoluteString, "https://sdk-stage.poltio.com/sdk/mobile/v1/widget")

            if let bodyData = request.httpBody ?? request.httpBodyStreamData(),
               let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: String]
            {
                XCTAssertEqual(json["url"], "https://www.poltio.com/pdp")
                XCTAssertEqual(json["device_id"], "device_abc_123")
            } else {
                XCTFail("Failed to parse request body")
            }

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let jsonString = """
            {
              "public_id": "6c964c1d-6eb4-4c19-ad16-342bd59bdac3",
              "overlay_options": {
                "trigger-type": "box",
                "floating-box-text-first": "Product Finder",
                "floating-box-text-second": "Product Finder",
                "floating-img": "widget/box-default.png",
                "floating-initial-position": "active"
              }
            }
            """
            return (response, Data(jsonString.utf8))
        }

        client.resolveMobileWidget(
            clientKey: "pk_test_key_123",
            deviceId: "device_abc_123",
            targetURL: "https://www.poltio.com/pdp"
        ) { result in
            if case let .success(widget) = result {
                XCTAssertEqual(widget.publicId, "6c964c1d-6eb4-4c19-ad16-342bd59bdac3")
                XCTAssertEqual(widget.overlayOptions.triggerType, "box")
                XCTAssertEqual(widget.overlayOptions.floatingBoxTextFirst, "Product Finder")
                XCTAssertEqual(widget.overlayOptions.floatingBoxTextSecond, "Product Finder")
                XCTAssertEqual(widget.overlayOptions.floatingImg, "widget/box-default.png")
                XCTAssertTrue(widget.overlayOptions.isBoxTrigger)
                XCTAssertTrue(widget.overlayOptions.isInitialActive)
            } else {
                XCTFail("Expected success but got failure")
            }
            expectation.fulfill()
        }

        waitForExpectations(timeout: 2.0)
    }

    func testReportCtaViewRequestFormattingWithWidgetId() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let requestExpectation = expectation(description: "cta-view network request fired")

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Poltio-SDK-Key"), "pk_test_cta")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(request.url?.absoluteString, "https://sdk-stage.poltio.com/sdk/mobile/v1/cta-view")

            if let bodyData = request.httpBody ?? request.httpBodyStreamData(),
               let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            {
                XCTAssertEqual(json["public_id"] as? String, "widget_public_123")
                XCTAssertEqual(json["device_id"] as? String, "device_cta_123")
                XCTAssertEqual(json["widget_id"] as? Int, 8802)
            } else {
                XCTFail("Failed to parse request body")
            }

            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            requestExpectation.fulfill()
            return (response, nil)
        }

        client.reportCtaView(
            clientKey: "pk_test_cta",
            deviceId: "device_cta_123",
            publicId: "widget_public_123",
            widgetId: 8802
        )

        waitForExpectations(timeout: 2.0)
    }

    func testReportCtaViewOmitsWidgetIdWhenNil() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let requestExpectation = expectation(description: "cta-view network request fired")

        MockURLProtocol.requestHandler = { request in
            if let bodyData = request.httpBody ?? request.httpBodyStreamData(),
               let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            {
                XCTAssertEqual(json["public_id"] as? String, "widget_public_no_id")
                XCTAssertEqual(json["device_id"] as? String, "device_cta_456")
                XCTAssertNil(json["widget_id"], "widget_id should be omitted, not sent as null")
            } else {
                XCTFail("Failed to parse request body")
            }

            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            requestExpectation.fulfill()
            return (response, nil)
        }

        client.reportCtaView(
            clientKey: "pk_test_cta",
            deviceId: "device_cta_456",
            publicId: "widget_public_no_id",
            widgetId: nil
        )

        waitForExpectations(timeout: 2.0)
    }

    func testReportCtaViewDoesNotCrashOnServerError() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let requestExpectation = expectation(description: "cta-view network request fired despite server error")

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            requestExpectation.fulfill()
            return (response, nil)
        }

        client.reportCtaView(clientKey: "pk_test_cta", deviceId: "device_cta_err", publicId: "widget_err", widgetId: nil)

        waitForExpectations(timeout: 2.0)
    }

    func testIsValidConversionURL() {
        XCTAssertTrue(PoltioSDK.isValidConversionURL("https://www.poltio.com/checkout/complete"))
        XCTAssertTrue(PoltioSDK.isValidConversionURL("myapp://checkout/complete"))
        XCTAssertTrue(PoltioSDK.isValidConversionURL("myapp://checkout"))
        XCTAssertFalse(PoltioSDK.isValidConversionURL(""))
        XCTAssertFalse(PoltioSDK.isValidConversionURL("checkout/complete"))
        XCTAssertFalse(PoltioSDK.isValidConversionURL("/checkout/complete"))
    }

    func testRecordPurchaseAPIClientRequestFormattingWithFullPayload() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let expectation = expectation(description: "purchase network request fired")

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Poltio-SDK-Key"), "pk_test_purchase")
            XCTAssertEqual(request.url?.absoluteString, "https://sdk-stage.poltio.com/sdk/mobile/v1/purchase")

            guard let bodyData = request.httpBody ?? request.httpBodyStreamData(),
                  let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            else {
                XCTFail("Failed to parse request body")
                let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (response, nil)
            }

            XCTAssertEqual(json["url"] as? String, "myapp://checkout/complete")
            XCTAssertEqual(json["device_id"] as? String, "device_purchase_1")
            XCTAssertEqual(json["order_id"] as? String, "ORD-1")
            XCTAssertEqual(json["value"] as? Double, 249.9)
            XCTAssertEqual(json["currency"] as? String, "TRY")
            XCTAssertEqual(json["event_time"] as? Int, 1_700_000_000)

            guard let contents = json["contents"] as? [[String: Any]], let firstItem = contents.first else {
                XCTFail("Expected contents array")
                let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (response, nil)
            }
            XCTAssertEqual(firstItem["id"] as? String, "SKU-1")
            XCTAssertEqual(firstItem["name"] as? String, "Running Shoe")
            XCTAssertEqual(firstItem["productName"] as? String, "Running Shoe")
            XCTAssertEqual(firstItem["category"] as? String, "footwear")
            XCTAssertEqual(firstItem["quantity"] as? Int, 2)
            XCTAssertEqual(firstItem["value"] as? Double, 124.95)
            XCTAssertEqual(firstItem["price"] as? Double, 124.95)

            expectation.fulfill()
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            return (response, nil)
        }

        client.recordPurchase(
            clientKey: "pk_test_purchase",
            deviceId: "device_purchase_1",
            url: "myapp://checkout/complete",
            orderId: "ORD-1",
            value: 249.9,
            currency: "TRY",
            eventTime: Date(timeIntervalSince1970: 1_700_000_000),
            items: [PoltioPurchaseItem(id: "SKU-1", name: "Running Shoe", category: "footwear", quantity: 2, value: 124.95)]
        )

        waitForExpectations(timeout: 2.0)
    }

    func testRecordPurchaseAPIClientOmitsOptionalFieldsWhenNotProvided() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let expectation = expectation(description: "minimal purchase network request fired")

        MockURLProtocol.requestHandler = { request in
            guard let bodyData = request.httpBody ?? request.httpBodyStreamData(),
                  let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            else {
                XCTFail("Failed to parse request body")
                let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (response, nil)
            }
            XCTAssertNil(json["currency"])
            XCTAssertNil(json["event_time"])
            XCTAssertNil(json["contents"])
            expectation.fulfill()
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            return (response, nil)
        }

        client.recordPurchase(
            clientKey: "pk_test_purchase",
            deviceId: "device_purchase_2",
            url: "myapp://checkout/complete",
            orderId: "ORD-2",
            value: 10.0,
            currency: nil,
            eventTime: nil,
            items: []
        )

        waitForExpectations(timeout: 2.0)
    }

    func testRecordPurchaseAPIClientDoesNotCrashOnServerError() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let expectation = expectation(description: "purchase request fired despite server error")

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            expectation.fulfill()
            return (response, nil)
        }

        client.recordPurchase(
            clientKey: "pk_test_purchase",
            deviceId: "device_purchase_3",
            url: "myapp://checkout/complete",
            orderId: "ORD-3",
            value: 10.0,
            currency: nil,
            eventTime: nil,
            items: []
        )

        waitForExpectations(timeout: 2.0)
    }

    func testSDKRecordPurchaseSkipsNetworkCallWhenNotConfigured() {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("No network request should be made before configuration")
            throw URLError(.badURL)
        }

        let sdk = PoltioSDK()
        sdk.recordPurchase(orderId: "ORD-unconfigured", value: 10.0, url: "myapp://checkout/complete")
        // No expectation to wait on: assert synchronously that nothing was scheduled.
    }

    func testSDKRecordPurchaseRejectsBlankOrderId() {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("No network request should be made for a blank orderId")
            throw URLError(.badURL)
        }

        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_purchase_guard")
        sdk.recordPurchase(orderId: "   ", value: 10.0, url: "myapp://checkout/complete")
    }

    func testSDKRecordPurchaseRejectsNonPositiveValue() {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("No network request should be made for a non-positive value")
            throw URLError(.badURL)
        }

        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_purchase_guard")
        sdk.recordPurchase(orderId: "ORD-zero", value: 0, url: "myapp://checkout/complete")
        sdk.recordPurchase(orderId: "ORD-negative", value: -5.0, url: "myapp://checkout/complete")
    }

    func testSDKRecordPurchaseRejectsNonFiniteValue() {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("No network request should be made for a non-finite value")
            throw URLError(.badURL)
        }

        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_purchase_guard")
        sdk.recordPurchase(orderId: "ORD-nan", value: .nan, url: "myapp://checkout/complete")
        sdk.recordPurchase(orderId: "ORD-infinite", value: .infinity, url: "myapp://checkout/complete")
    }

    func testSDKRecordPurchaseRejectsInvalidURL() {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("No network request should be made for an invalid url")
            throw URLError(.badURL)
        }

        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_purchase_guard")
        sdk.recordPurchase(orderId: "ORD-bad-url", value: 10.0, url: "checkout/complete")
    }

    func testSDKRecordPurchaseSendsDeviceIdAndClientKeyWhenConfigured() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_purchase_sdk")
        sdk.apiClient = PoltioAPIClient(session: mockSession)

        let requestExpectation = expectation(description: "purchase request reflects configured sdk_id/clientKey")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Poltio-SDK-Key"), "pk_test_purchase_sdk")
            if let bodyData = request.httpBody ?? request.httpBodyStreamData(),
               let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            {
                XCTAssertEqual(json["device_id"] as? String, sdk.sdkId)
                XCTAssertEqual(json["order_id"] as? String, "ORD-sdk-1")
                XCTAssertEqual(json["value"] as? Double, 42.5)
            } else {
                XCTFail("Failed to parse request body")
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            requestExpectation.fulfill()
            return (response, nil)
        }

        sdk.recordPurchase(orderId: "ORD-sdk-1", value: 42.5, url: "myapp://checkout/complete")

        waitForExpectations(timeout: 2.0)
    }

    func testSDKRecordPurchaseFiltersOutInvalidItemsInsteadOfDroppingWholePurchase() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_purchase_items")
        sdk.apiClient = PoltioAPIClient(session: mockSession)

        let requestExpectation = expectation(description: "purchase request sent with only valid items")
        MockURLProtocol.requestHandler = { request in
            guard let bodyData = request.httpBody ?? request.httpBodyStreamData(),
                  let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                  let contents = json["contents"] as? [[String: Any]]
            else {
                XCTFail("Failed to parse request body")
                let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (response, nil)
            }
            XCTAssertEqual(contents.count, 1)
            XCTAssertEqual(contents.first?["id"] as? String, "SKU-valid")
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            requestExpectation.fulfill()
            return (response, nil)
        }

        sdk.recordPurchase(
            orderId: "ORD-mixed-items",
            value: 42.5,
            url: "myapp://checkout/complete",
            items: [
                PoltioPurchaseItem(id: "SKU-valid", quantity: 1, value: 10.0),
                PoltioPurchaseItem(id: "", quantity: 1, value: 10.0),
                PoltioPurchaseItem(id: "SKU-nan-value", value: .nan),
                PoltioPurchaseItem(id: "SKU-negative-quantity", quantity: -1),
            ]
        )

        waitForExpectations(timeout: 2.0)
    }

    func testSDKReportCtaViewSkipsNetworkCallWhenNotConfigured() {
        let sdk = PoltioSDK()
        MockURLProtocol.requestHandler = { _ in
            XCTFail("No network request should be made before configuration")
            throw URLError(.badURL)
        }

        let widget = PoltioWidgetResponse(publicId: "unconfigured_widget", overlayOptions: PoltioOverlayOptions())
        sdk.reportCtaView(widget: widget)
        // No expectation to wait on: assert synchronously that nothing was scheduled.
    }

    func testSDKReportCtaViewSendsWidgetIdWhenConfigured() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_sdk_cta")
        sdk.apiClient = PoltioAPIClient(session: mockSession)

        let requestExpectation = expectation(description: "cta-view request reflects configured sdk_id/clientKey")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Poltio-SDK-Key"), "pk_test_sdk_cta")
            if let bodyData = request.httpBody ?? request.httpBodyStreamData(),
               let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            {
                XCTAssertEqual(json["public_id"] as? String, "sdk_widget_1")
                XCTAssertEqual(json["device_id"] as? String, sdk.sdkId)
                XCTAssertEqual(json["widget_id"] as? Int, 42)
            } else {
                XCTFail("Failed to parse request body")
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
            requestExpectation.fulfill()
            return (response, nil)
        }

        let widget = PoltioWidgetResponse(publicId: "sdk_widget_1", overlayOptions: PoltioOverlayOptions(), widgetId: 42)
        sdk.reportCtaView(widget: widget)

        waitForExpectations(timeout: 2.0)
    }

    func testPoltioWidgetResponseModelDecoding() throws {
        let json = """
        {
          "id": 8801,
          "public_id": "test-uuid-12345",
          "overlay_options": {
            "trigger-type": "box",
            "floating-box-text-first": "Quiz Time",
            "floating-box-text-second": "Start Quiz",
            "floating-img": "https://cdn.poltio.com/banner.png",
            "floating-initial-position": "active",
            "mobile": {
              "floating-box-text-first": "Mobile Quiz"
            }
          }
        }
        """
        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(PoltioWidgetResponse.self, from: data)

        XCTAssertEqual(decoded.publicId, "test-uuid-12345")
        XCTAssertEqual(decoded.widgetId, 8801)
        XCTAssertEqual(decoded.overlayOptions.triggerType, "box")
        XCTAssertTrue(decoded.overlayOptions.isBoxTrigger)
        XCTAssertEqual(decoded.overlayOptions.floatingBoxTextFirst, "Mobile Quiz", "Mobile override should take precedence")
        XCTAssertEqual(decoded.overlayOptions.floatingBoxTextSecond, "Start Quiz")
        XCTAssertEqual(decoded.overlayOptions.floatingImg, "https://cdn.poltio.com/banner.png")
        XCTAssertTrue(decoded.overlayOptions.isInitialActive)
        XCTAssertEqual(decoded.overlayOptions.resolvedImageUrl()?.absoluteString, "https://cdn.poltio.com/banner.png")
    }

    func testPoltioWidgetResponseModelDecodingWithoutIdLeavesWidgetIdNil() throws {
        let json = """
        {
          "public_id": "test-uuid-no-id",
          "overlay_options": {
            "trigger-type": "pill"
          }
        }
        """
        let decoded = try JSONDecoder().decode(PoltioWidgetResponse.self, from: Data(json.utf8))
        XCTAssertNil(decoded.widgetId)
    }

    func testResolvedImageUrlForRelativeAndAbsolutePaths() {
        let relativeOptions = PoltioOverlayOptions(floatingImg: "widget/box-default.png")
        XCTAssertEqual(
            relativeOptions.resolvedImageUrl()?.absoluteString,
            "https://cdn.poltio.com/240x120/widget/box-default.png"
        )

        let leadingSlashOptions = PoltioOverlayOptions(floatingImg: "/custom/img.png")
        XCTAssertEqual(
            leadingSlashOptions.resolvedImageUrl()?.absoluteString,
            "https://cdn.poltio.com/240x120/custom/img.png"
        )

        let absoluteOptions = PoltioOverlayOptions(floatingImg: "https://example.com/image.jpg")
        XCTAssertEqual(
            absoluteOptions.resolvedImageUrl()?.absoluteString,
            "https://example.com/image.jpg"
        )
        XCTAssertEqual(
            PoltioOverlayOptions(floatingImg: "HTTPS://example.com/image.jpg").resolvedImageUrl()?.absoluteString,
            "HTTPS://example.com/image.jpg",
            "a scheme in capitals is still absolute"
        )

        let emptySvgFallbackOptions = PoltioOverlayOptions(
            floatingImg: "widget/box-default.png",
            floatingSvg: ""
        )
        XCTAssertEqual(
            emptySvgFallbackOptions.resolvedImageUrl()?.absoluteString,
            "https://cdn.poltio.com/240x120/widget/box-default.png"
        )

        let whitespaceSvgFallbackOptions = PoltioOverlayOptions(
            floatingImg: "widget/box-default.png",
            floatingSvg: "   "
        )
        XCTAssertEqual(
            whitespaceSvgFallbackOptions.resolvedImageUrl()?.absoluteString,
            "https://cdn.poltio.com/240x120/widget/box-default.png"
        )

        let emptyOptions = PoltioOverlayOptions(floatingImg: "")
        XCTAssertNil(emptyOptions.resolvedImageUrl())

        let nilOptions = PoltioOverlayOptions(floatingImg: nil)
        XCTAssertNil(nilOptions.resolvedImageUrl())
    }

    func testTrackViewEventTriggersAPIWithoutCrashingOnServerError() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_key_999")

        let client = PoltioAPIClient(session: mockSession)
        sdk.apiClient = client

        let expectation = expectation(description: "API call handled safely on 500 error")

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 500,
                httpVersion: nil,
                headerFields: nil
            )!
            expectation.fulfill()
            return (response, Data("Internal Server Error".utf8))
        }

        // Tracking view event should trigger API call and handle 500 error gracefully
        PoltioSDK.track(event: "view", params: ["url": "pdp"])

        waitForExpectations(timeout: 2.0)
    }

    func testConcurrentAPIClientAccess() {
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_concurrent")

        let group = DispatchGroup()
        for i in 0 ..< 50 {
            group.enter()
            DispatchQueue.global().async {
                if i % 2 == 0 {
                    _ = sdk.apiClient
                } else {
                    sdk.apiClient = PoltioAPIClient()
                }
                group.leave()
            }
        }

        let result = group.wait(timeout: .now() + 3.0)
        XCTAssertEqual(result, .success, "Concurrent access to apiClient should finish without deadlocking or racing")
    }

    func testPoltioWidgetResponsePillTriggerWithSvgDecoding() throws {
        let json = """
        {
          "public_id": "6c964c1d-6eb4-4c19-ad16-342bd59bdac3",
          "overlay_options": {
            "trigger-type": "pill",
            "floating-initial-position": "active",
            "floating-svg": "widget/PoltioSpark.svg"
          }
        }
        """
        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(PoltioWidgetResponse.self, from: data)

        XCTAssertEqual(decoded.publicId, "6c964c1d-6eb4-4c19-ad16-342bd59bdac3")
        XCTAssertEqual(decoded.overlayOptions.triggerType, "pill")
        XCTAssertTrue(decoded.overlayOptions.isPillTrigger)
        XCTAssertFalse(decoded.overlayOptions.isBoxTrigger)
        XCTAssertEqual(decoded.overlayOptions.floatingSvg, "widget/PoltioSpark.svg")
        XCTAssertTrue(decoded.overlayOptions.isInitialActive)
        XCTAssertEqual(
            decoded.overlayOptions.resolvedImageUrl()?.absoluteString,
            "https://cdn.poltio.com/40x40/widget/PoltioSpark.svg"
        )
    }

    func testRequestsCarrySDKVersionAndPlatformHeaders() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)
        let requestExpectation = expectation(description: "Widget request captured")
        var capturedHeaders: [String: String] = [:]

        MockURLProtocol.requestHandler = { request in
            capturedHeaders = request.allHTTPHeaderFields ?? [:]
            requestExpectation.fulfill()
            let response = HTTPURLResponse(url: request.url ?? URL(fileURLWithPath: "/"), statusCode: 404, httpVersion: nil, headerFields: nil)
            return (response ?? HTTPURLResponse(), Data())
        }

        client.resolveMobileWidget(clientKey: "pk_headers", deviceId: "device-1", targetURL: "example://headers")
        wait(for: [requestExpectation], timeout: 5.0)

        XCTAssertEqual(capturedHeaders["X-Poltio-SDK-Key"], "pk_headers")
        XCTAssertEqual(capturedHeaders["X-Poltio-SDK-Version"], PoltioSDK.version)
        XCTAssertEqual(capturedHeaders["X-Poltio-SDK-Platform"], "ios")
    }

    func testSDKVersionIsSemantic() {
        let parts = PoltioSDK.version.split(separator: ".")
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(parts.allSatisfy { Int($0) != nil })
    }

    func testDefaultLogLevelIsWarning() {
        PoltioSDK.configure(clientKey: "pk_default_log_level")
        XCTAssertEqual(PoltioSDK.logLevel, .warning)
    }

    func testDynamicWidgetResolutionWithMockSession() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)

        let homeExpectation = expectation(description: "Mock resolves Box for home")
        let phonesExpectation = expectation(description: "Mock resolves Pill for phones")
        let tvsExpectation = expectation(description: "Mock returns 404 for TVs")

        MockURLProtocol.requestHandler = { request in
            guard let bodyData = request.httpBody ?? request.httpBodyStreamData(),
                  let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: String],
                  let targetURL = json["url"]
            else {
                let response = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
                return (response, Data())
            }

            if targetURL == "example://home" {
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let body = """
                {
                  "public_id": "6c964c1d-6eb4-4c19-ad16-342bd59bdac3",
                  "overlay_options": {
                    "trigger-type": "box",
                    "floating-box-text-first": "Product Finder",
                    "floating-box-text-second": "Product Finder",
                    "floating-img": "widget/box-default.png",
                    "floating-initial-position": "active"
                  }
                }
                """
                return (response, Data(body.utf8))
            } else if targetURL == "example://plp/phones" {
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let body = """
                {
                  "public_id": "6c964c1d-6eb4-4c19-ad16-342bd59bdac3",
                  "overlay_options": {
                    "trigger-type": "pill",
                    "floating-svg": "widget/1787042301.079.svg",
                    "floating-initial-position": "active"
                  }
                }
                """
                return (response, Data(body.utf8))
            } else {
                let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (response, Data("Not Found".utf8))
            }
        }

        client.resolveMobileWidget(
            clientKey: "pk_live_test_123",
            deviceId: "demo_device",
            targetURL: "example://home"
        ) { result in
            if case let .success(widget) = result {
                XCTAssertTrue(widget.overlayOptions.isBoxTrigger)
                XCTAssertEqual(widget.overlayOptions.floatingBoxTextFirst, "Product Finder")
            } else {
                XCTFail("Expected box widget for example://home")
            }
            homeExpectation.fulfill()
        }

        client.resolveMobileWidget(
            clientKey: "pk_live_test_123",
            deviceId: "demo_device",
            targetURL: "example://plp/phones"
        ) { result in
            if case let .success(widget) = result {
                XCTAssertTrue(widget.overlayOptions.isPillTrigger)
                XCTAssertEqual(widget.overlayOptions.floatingSvg, "widget/1787042301.079.svg")
                XCTAssertTrue(widget.overlayOptions.isInitialActive)
            } else {
                XCTFail("Expected pill widget for example://plp/phones")
            }
            phonesExpectation.fulfill()
        }

        client.resolveMobileWidget(
            clientKey: "pk_live_test_123",
            deviceId: "demo_device",
            targetURL: "example://plp/tvs"
        ) { result in
            if case .failure = result {
                // Expected 404
            } else {
                XCTFail("Expected failure/404 for unconfigured URL example://plp/tvs")
            }
            tvsExpectation.fulfill()
        }

        waitForExpectations(timeout: 2.0)
    }

    func testTriggerDismissalStoreRecordAndExpire() {
        XCTAssertFalse(PoltioTriggerDismissalStore.isDismissed(publicId: "widget_a"))

        let now = Date()
        PoltioTriggerDismissalStore.recordDismissal(publicId: "widget_a", hours: 48, now: now)
        XCTAssertTrue(PoltioTriggerDismissalStore.isDismissed(publicId: "widget_a", now: now))
        XCTAssertTrue(PoltioTriggerDismissalStore.isDismissed(publicId: "widget_a", now: now.addingTimeInterval(47 * 3600)))
        XCTAssertFalse(PoltioTriggerDismissalStore.isDismissed(publicId: "widget_a", now: now.addingTimeInterval(49 * 3600)))

        // A different widget is unaffected.
        XCTAssertFalse(PoltioTriggerDismissalStore.isDismissed(publicId: "widget_b", now: now))

        // A non-positive hours value is a no-op.
        PoltioTriggerDismissalStore.recordDismissal(publicId: "widget_c", hours: 0, now: now)
        XCTAssertFalse(PoltioTriggerDismissalStore.isDismissed(publicId: "widget_c", now: now))
    }

    func testPillTriggerResponseDecodingWithFullPayload() throws {
        let json = """
        {
          "public_id": "pill-widget-001",
          "overlay_options": {
            "trigger-type": "pill",
            "floating-text-first": "Try our",
            "floating-text-second": "PRODUCT",
            "floating-text-third": "FINDER",
            "floating-text-color-first": "white",
            "floating-text-color-second": "#CA9B6F",
            "floating-text-color-third": "#CA9B6F",
            "floating-pulsate-color": "white",
            "floating-show-pulsate": "true",
            "floating-pill-start-mode": "closed",
            "floating-pill-show-close-button": "true",
            "floating-pill-close-remember-duration": "24"
          }
        }
        """
        let decoded = try JSONDecoder().decode(PoltioWidgetResponse.self, from: Data(json.utf8))

        XCTAssertTrue(decoded.overlayOptions.isPillTrigger)
        XCTAssertEqual(decoded.overlayOptions.textFirst, "Try our")
        XCTAssertEqual(decoded.overlayOptions.textSecond, "PRODUCT")
        XCTAssertEqual(decoded.overlayOptions.textThird, "FINDER")
        XCTAssertEqual(decoded.overlayOptions.textColorFirst, "white")
        XCTAssertEqual(decoded.overlayOptions.textColorSecond, "#CA9B6F")
        XCTAssertEqual(decoded.overlayOptions.textColorThird, "#CA9B6F")
        XCTAssertEqual(decoded.overlayOptions.pulsateColor, "white")
        XCTAssertTrue(decoded.overlayOptions.showPulsate)
        XCTAssertEqual(decoded.overlayOptions.pillStartMode, "closed")
        XCTAssertTrue(decoded.overlayOptions.pillShowCloseButton)
        XCTAssertEqual(decoded.overlayOptions.pillCloseRememberDuration, 24)
    }

    func testCartItemsAreParsedDefensively() throws {
        XCTAssertNil(PoltioCartItem(data: [:]))
        XCTAssertNil(PoltioCartItem(data: ["productId": " ", "url": "javascript:alert(1)"]))

        let item = try XCTUnwrap(PoltioCartItem(data: ["productId": " p1 ", "url": "myapp://cart", "quantity": 0]))
        XCTAssertEqual(item.productId, "p1")
        XCTAssertNil(item.url)
        XCTAssertEqual(item.quantity, 1)

        // Same rules as Android: all whitespace trimmed, numeric-string quantities, host-less URLs dropped.
        let padded = try XCTUnwrap(PoltioCartItem(data: ["productId": "42\n", "url": "https://shop.example.com/p/42\n", "quantity": "3"]))
        XCTAssertEqual(padded.productId, "42")
        XCTAssertEqual(padded.url?.absoluteString, "https://shop.example.com/p/42")
        XCTAssertEqual(padded.quantity, 3)
        XCTAssertNil(PoltioCartItem(data: ["url": "https://"]))

        // WebKit bridges every JS number as a double-backed NSNumber: whole ones still become ids.
        XCTAssertEqual(PoltioCartItem(data: ["productId": NSNumber(value: 42.0)])?.productId, "42")
    }

    #if canImport(UIKit)
        func testBuildWidgetURLWithAndWithoutPUID() {
            let urlWithoutPuid = PoltioWebViewController.buildWidgetURL(publicId: "6c964c1d-6eb4-4c19-ad16-342bd59bdac3", puid: nil)
            XCTAssertEqual(urlWithoutPuid?.absoluteString, "https://www.poltio.com/widget/6c964c1d-6eb4-4c19-ad16-342bd59bdac3?disclaimer=off&session_source=mobilesdk&sdk_platform=ios&sdk_version=\(PoltioSDKInfo.version)")

            let urlWithEmptyPuid = PoltioWebViewController.buildWidgetURL(publicId: "6c964c1d-6eb4-4c19-ad16-342bd59bdac3", puid: "   ")
            XCTAssertEqual(urlWithEmptyPuid?.absoluteString, "https://www.poltio.com/widget/6c964c1d-6eb4-4c19-ad16-342bd59bdac3?disclaimer=off&session_source=mobilesdk&sdk_platform=ios&sdk_version=\(PoltioSDKInfo.version)")

            let urlWithPuid = PoltioWebViewController.buildWidgetURL(publicId: "6c964c1d-6eb4-4c19-ad16-342bd59bdac3", puid: "usr_123")
            XCTAssertEqual(urlWithPuid?.absoluteString, "https://www.poltio.com/widget/6c964c1d-6eb4-4c19-ad16-342bd59bdac3?puid=usr_123&disclaimer=off&session_source=mobilesdk&sdk_platform=ios&sdk_version=\(PoltioSDKInfo.version)")
        }

        func testWidgetNavigationPolicyTrustsOnlyPoltioDomains() throws {
            let trusted = [
                "https://www.poltio.com/widget/abc",
                "https://poltio.com/x",
                "https://cdn.POLTIO.com/img.png",
                "about:blank",
            ]
            for raw in trusted {
                XCTAssertTrue(try PoltioWebViewController.isTrustedWidgetURL(XCTUnwrap(URL(string: raw))), raw)
            }

            let untrusted = [
                "https://shop.example.com/product/1",
                "https://poltio.com.evil.example/phish",
                "https://evilpoltio.com/",
                "myapp://checkout",
                "tel:+15555555555",
                "mailto:hello@example.com",
                "data:text/html,<script>alert(1)</script>",
                "blob:https://www.poltio.com/1234",
                "about:srcdoc",
                "http://www.poltio.com/widget/abc",
            ]
            for raw in untrusted {
                XCTAssertFalse(try PoltioWebViewController.isTrustedWidgetURL(XCTUnwrap(URL(string: raw))), raw)
            }

            // Hosts with characters outside plain DNS names are rejected even when they end in
            // ".poltio.com" (guards against Foundation/WebKit parser differentials). Foundation may
            // refuse to parse some of these at all, which is equally safe.
            for raw in ["https://evil.com\\.poltio.com/", "https://evil.com%5C.poltio.com/"] {
                if let url = URL(string: raw) {
                    XCTAssertFalse(PoltioWebViewController.isTrustedWidgetURL(url), raw)
                }
            }
        }

        func testExternalURLIsOfferedToHostHandlerFirst() throws {
            // A new-window request (`target="_blank"`): `targetFrame` is nil.
            final class NewWindowAction: WKNavigationAction {
                let stubRequest: URLRequest
                init(url: URL) {
                    stubRequest = URLRequest(url: url)
                    super.init()
                }

                override var request: URLRequest {
                    stubRequest
                }

                override var targetFrame: WKFrameInfo? {
                    nil
                }
            }

            let productURL = try XCTUnwrap(URL(string: "https://shop.example.com/product/1"))
            let controller = PoltioWebViewController(publicId: "abc")
            var handledURLs: [URL] = []
            PoltioSDK.onOpenURL = { url in
                handledURLs.append(url)
                return true
            }

            var policy: WKNavigationActionPolicy?
            controller.webView(WKWebView(), decidePolicyFor: NewWindowAction(url: productURL)) { policy = $0 }

            XCTAssertEqual(policy, .cancel)
            XCTAssertEqual(handledURLs, [productURL])
        }

        func testWidgetFillsTheSheetUnderAFloatingCloseButton() throws {
            let controller = PoltioWebViewController(publicId: "abc")
            controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
            controller.view.layoutIfNeeded()

            let webView = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? WKWebView }.first)
            XCTAssertEqual(webView.frame, controller.view.bounds)

            // Added last, so it sits above the widget rather than in a bar of its own.
            let closeButton = try XCTUnwrap(controller.view.subviews.last as? UIButton)
            XCTAssertEqual(closeButton.accessibilityLabel, "Close")
            XCTAssertTrue(webView.frame.contains(closeButton.frame))
            XCTAssertEqual(closeButton.frame.size, CGSize(width: 44, height: 44))
        }

        func testAddToCartIsOnlyTrustedFromPoltioFrames() {
            XCTAssertTrue(PoltioWebViewController.isTrustedBridgeOrigin(protocol: "https", host: "www.poltio.com"))
            XCTAssertTrue(PoltioWebViewController.isTrustedBridgeOrigin(protocol: "https", host: "poltio.com"))
            XCTAssertFalse(PoltioWebViewController.isTrustedBridgeOrigin(protocol: "http", host: "www.poltio.com"))
            XCTAssertFalse(PoltioWebViewController.isTrustedBridgeOrigin(protocol: "https", host: "evil.com"))
            XCTAssertFalse(PoltioWebViewController.isTrustedBridgeOrigin(protocol: "https", host: "poltio.com.evil.com"))
            XCTAssertFalse(PoltioWebViewController.isTrustedBridgeOrigin(protocol: "https", host: ""))
        }

        func testAddToCartGoesToHostHandlerAndKeepsWidgetOpen() throws {
            let controller = PoltioWebViewController(publicId: "abc")
            var added: [PoltioCartItem] = []
            var openedURLs: [URL] = []
            PoltioSDK.onAddToCart = { item in
                added.append(item)
                return true
            }
            PoltioSDK.onOpenURL = { url in
                openedURLs.append(url)
                return true
            }

            controller.addToCart(["productId": 42, "url": "https://shop.example.com/p/42", "quantity": 2, "sku": "SKU-42"])

            let item = try XCTUnwrap(added.first)
            XCTAssertEqual(item.productId, "42")
            XCTAssertEqual(item.quantity, 2)
            XCTAssertEqual(item.data["sku"] as? String, "SKU-42")
            XCTAssertEqual(openedURLs, [])
        }

        func testAddToCartFallsBackToProductLinkWhenHostDeclinesOrHasNoHandler() throws {
            let productURL = try XCTUnwrap(URL(string: "https://shop.example.com/p/42"))
            var openedURLs: [URL] = []
            PoltioSDK.onOpenURL = { url in
                openedURLs.append(url)
                return true
            }

            PoltioSDK.onAddToCart = { _ in false }
            PoltioWebViewController(publicId: "abc").addToCart(["productId": "42", "url": productURL.absoluteString])
            PoltioSDK.onAddToCart = nil
            PoltioWebViewController(publicId: "abc").addToCart(["url": productURL.absoluteString])

            XCTAssertEqual(openedURLs, [productURL, productURL])
        }

        func testBuildWidgetURLWithWidgetId() {
            let urlWithWidgetId = PoltioWebViewController.buildWidgetURL(publicId: "6c964c1d-6eb4-4c19-ad16-342bd59bdac3", widgetId: 42, puid: nil)
            XCTAssertEqual(urlWithWidgetId?.absoluteString, "https://www.poltio.com/widget/6c964c1d-6eb4-4c19-ad16-342bd59bdac3?widget_id=42&disclaimer=off&session_source=mobilesdk&sdk_platform=ios&sdk_version=\(PoltioSDKInfo.version)")

            let urlWithoutWidgetId = PoltioWebViewController.buildWidgetURL(publicId: "6c964c1d-6eb4-4c19-ad16-342bd59bdac3", widgetId: nil, puid: nil)
            XCTAssertEqual(urlWithoutWidgetId?.absoluteString, "https://www.poltio.com/widget/6c964c1d-6eb4-4c19-ad16-342bd59bdac3?disclaimer=off&session_source=mobilesdk&sdk_platform=ios&sdk_version=\(PoltioSDKInfo.version)")
        }

        func testBuildWidgetURLWithPassThroughParams() {
            let url = PoltioWebViewController.buildWidgetURL(
                publicId: "6c964c1d-6eb4-4c19-ad16-342bd59bdac3",
                puid: "usr_123",
                disclaimer: "on",
                content: "landing",
                customId: "abc-123",
                loc: "header",
                resultfit: "fit"
            )
            XCTAssertEqual(
                url?.absoluteString,
                "https://www.poltio.com/widget/6c964c1d-6eb4-4c19-ad16-342bd59bdac3?puid=usr_123&content=landing&custom_id=abc-123&loc=header&resultfit=fit&disclaimer=on&session_source=mobilesdk&sdk_platform=ios&sdk_version=\(PoltioSDKInfo.version)"
            )
        }

        func testFloatingPillTriggerViewLifecycleAndStateTransitions() {
            let widget = PoltioWidgetResponse(
                publicId: "test-pill-widget",
                overlayOptions: PoltioOverlayOptions(
                    triggerType: "pill",
                    floatingBoxTextFirst: "Try our",
                    floatingBoxTextSecond: "PRODUCT FINDER",
                    floatingInitialPosition: "collapsed"
                )
            )

            var didOpenWidget = false
            let pillView = PoltioFloatingPillTriggerView(widget: widget) {
                didOpenWidget = true
            }

            XCTAssertEqual(pillView.currentState, .collapsed)

            // Test transition to expanded
            pillView.setState(.expanded, animated: false)
            XCTAssertEqual(pillView.currentState, .expanded)

            // Test resetToCollapsed
            pillView.resetToCollapsed(animated: false)
            XCTAssertEqual(pillView.currentState, .collapsed)
            XCTAssertFalse(didOpenWidget)
        }

        func testFloatingPillTriggerInitialActiveState() {
            let widget = PoltioWidgetResponse(
                publicId: "test-pill-active-widget",
                overlayOptions: PoltioOverlayOptions(
                    triggerType: "pill",
                    floatingBoxTextFirst: "Try our",
                    floatingBoxTextSecond: "PRODUCT FINDER",
                    floatingInitialPosition: "active"
                )
            )

            let pillView = PoltioFloatingPillTriggerView(widget: widget) {}
            XCTAssertEqual(pillView.currentState, .expanded)
        }

        func testSparklePathGeneration() {
            let rect = CGRect(x: 0, y: 0, width: 20, height: 20)
            let path = PoltioSparkleIconView.createSparklePath(in: rect)
            XCTAssertFalse(path.isEmpty)
            XCTAssertTrue(path.bounds.width > 0)
            XCTAssertTrue(path.bounds.height > 0)
        }

        func testPassthroughWindowHitTestingAndNotification() {
            let window = PoltioPassthroughWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
            let rootVC = PoltioOverlayRootViewController()
            window.rootViewController = rootVC
            rootVC.view.frame = window.bounds
            window.isHidden = false

            let triggerButton = UIButton(frame: CGRect(x: 200, y: 500, width: 100, height: 50))
            rootVC.view.addSubview(triggerButton)

            var notificationCount = 0
            let observer = NotificationCenter.default.addObserver(
                forName: PoltioFloatingPillTriggerView.didScrollNotification,
                object: nil,
                queue: .main
            ) { _ in
                notificationCount += 1
            }

            // Hit test directly on the trigger button
            let hitTrigger = window.hitTest(CGPoint(x: 250, y: 525), with: nil)
            XCTAssertEqual(hitTrigger, triggerButton)
            XCTAssertEqual(notificationCount, 0)

            // Hit test outside on empty window background (first time)
            let hitOutside = window.hitTest(CGPoint(x: 50, y: 50), with: nil)
            XCTAssertNil(hitOutside)
            XCTAssertEqual(notificationCount, 1)

            // Immediate second hit test outside should be throttled (within 0.1s)
            let hitOutsideRapid = window.hitTest(CGPoint(x: 50, y: 50), with: nil)
            XCTAssertNil(hitOutsideRapid)
            XCTAssertEqual(notificationCount, 1)

            NotificationCenter.default.removeObserver(observer)
        }

        func testPillTriggerSwipeGesturesConfiguration() {
            let widget = PoltioWidgetResponse(
                publicId: "test-pill-swipes",
                overlayOptions: PoltioOverlayOptions(triggerType: "pill")
            )
            let pillView = PoltioFloatingPillTriggerView(widget: widget) {}

            let swipeRecognizers = pillView.subviews
                .flatMap { $0.gestureRecognizers ?? [] }
                .compactMap { $0 as? UISwipeGestureRecognizer }

            XCTAssertEqual(swipeRecognizers.count, 2)
            XCTAssertTrue(swipeRecognizers.contains(where: { $0.direction == .right }))
            XCTAssertTrue(swipeRecognizers.contains(where: { $0.direction == .left }))
        }
    #endif

    func testLogLevelOrderingAndConfiguration() {
        XCTAssertTrue(PoltioLogLevel.none < PoltioLogLevel.error)
        XCTAssertTrue(PoltioLogLevel.error < PoltioLogLevel.warning)
        XCTAssertTrue(PoltioLogLevel.warning < PoltioLogLevel.info)
        XCTAssertTrue(PoltioLogLevel.info < PoltioLogLevel.debug)

        PoltioSDK.configure(clientKey: "pk_test_log_level", logLevel: .error)
        XCTAssertEqual(PoltioSDK.logLevel, .error)

        PoltioSDK.logLevel = .none
        XCTAssertEqual(PoltioSDK.logLevel, .none)

        PoltioSDK.logLevel = .debug
        XCTAssertEqual(PoltioSDK.logLevel, .debug)
    }

    func testInFlightRequestCancellationOnSubsequentView() {
        let mockSession = createMockSession()
        let client = PoltioAPIClient(session: mockSession)

        let cancelExpectation = expectation(description: "First request cancelled")
        let requestStartedExpectation = expectation(description: "Request started loading in mock protocol")
        let cancelSemaphore = DispatchSemaphore(value: 0)

        MockURLProtocol.requestHandler = { _ in
            requestStartedExpectation.fulfill()
            _ = cancelSemaphore.wait(timeout: .now() + 1.0)
            let response = HTTPURLResponse(
                url: URL(string: "https://app.poltio.com/first")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data())
        }

        let task = client.resolveMobileWidget(
            clientKey: "pk_test_cancel",
            deviceId: "dev_123",
            targetURL: "https://app.poltio.com/first"
        ) { result in
            switch result {
            case .success:
                XCTFail("Should have been cancelled")
            case let .failure(error):
                let nsError = error as NSError
                XCTAssertEqual(nsError.code, NSURLErrorCancelled)
                cancelExpectation.fulfill()
            }
        }

        XCTAssertNotNil(task)
        wait(for: [requestStartedExpectation], timeout: 2.0)
        task?.cancel()
        cancelSemaphore.signal()

        wait(for: [cancelExpectation], timeout: 2.0)
    }

    func testWidgetCacheHitAndAvoidsAPIRequest() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_cache_hit")
        sdk.apiClient = PoltioAPIClient(session: mockSession)

        var requestCount = 0
        let requestLock = NSLock()
        let firstExpectation = expectation(description: "First network request fulfilled")

        MockURLProtocol.requestHandler = { request in
            requestLock.lock()
            requestCount += 1
            let count = requestCount
            requestLock.unlock()

            if count == 1 {
                firstExpectation.fulfill()
            }

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let jsonString = """
            {
              "public_id": "cache-test-public-id",
              "overlay_options": {
                "trigger-type": "box",
                "floating-box-text-first": "Cached Widget"
              }
            }
            """
            return (response, Data(jsonString.utf8))
        }

        // First track call -> triggers network request
        PoltioSDK.track(event: "view", params: ["url": "https://example.com/shop/item1"])
        wait(for: [firstExpectation], timeout: 2.0)

        let populatedExp = expectation(description: "Wait for cache populated")
        let startTime = Date()
        func pollCache() {
            if sdk.widgetCache.get(for: "https://example.com/shop/item1") != nil {
                populatedExp.fulfill()
            } else if Date().timeIntervalSince(startTime) < 2.0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
                    pollCache()
                }
            }
        }
        pollCache()
        wait(for: [populatedExp], timeout: 2.0)

        requestLock.lock()
        XCTAssertEqual(requestCount, 1)
        requestLock.unlock()

        // Second track call to same URL -> should hit cache and NOT trigger network request
        PoltioSDK.track(event: "view", params: ["url": "https://example.com/shop/item1"])

        // Small delay to ensure no asynchronous task was dispatched
        let exp = expectation(description: "Wait after second call")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)

        requestLock.lock()
        XCTAssertEqual(requestCount, 1, "Second visit to same URL within 5 minutes must use cache and not make API call")
        requestLock.unlock()
    }

    func testWidgetCacheExpirationTTL() {
        let cache = PoltioWidgetCache(defaultTTL: 0.05, countLimit: 10)
        let response = PoltioWidgetResponse(
            publicId: "expiring-widget",
            overlayOptions: PoltioOverlayOptions(triggerType: "box")
        )

        cache.set(result: .widget(response), for: "https://example.com/expiring")

        // Immediately should be present
        guard case let .widget(cached) = cache.get(for: "https://example.com/expiring") else {
            XCTFail("Expected widget in cache immediately")
            return
        }
        XCTAssertEqual(cached.publicId, "expiring-widget")

        // Wait for TTL (0.05s) to expire
        Thread.sleep(forTimeInterval: 0.07)

        // After TTL expiry, cache lookup should return nil
        XCTAssertNil(cache.get(for: "https://example.com/expiring"), "Expired cache entry should return nil")
    }

    func testWidgetCacheNegativeResult404() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_404_cache")
        sdk.apiClient = PoltioAPIClient(session: mockSession)

        var requestCount = 0
        let requestLock = NSLock()
        let firstExpectation = expectation(description: "First 404 request completed")

        MockURLProtocol.requestHandler = { request in
            requestLock.lock()
            requestCount += 1
            let count = requestCount
            requestLock.unlock()

            if count == 1 {
                firstExpectation.fulfill()
            }

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 404,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data("Not Found".utf8))
        }

        // First track call -> triggers 404 from server
        PoltioSDK.track(event: "view", params: ["url": "https://example.com/no-widget-page"])
        wait(for: [firstExpectation], timeout: 2.0)

        let populated404Exp = expectation(description: "Wait for 404 cache populated")
        let startTime404 = Date()
        func poll404Cache() {
            if sdk.widgetCache.get(for: "https://example.com/no-widget-page") == .noWidget {
                populated404Exp.fulfill()
            } else if Date().timeIntervalSince(startTime404) < 2.0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) {
                    poll404Cache()
                }
            }
        }
        poll404Cache()
        wait(for: [populated404Exp], timeout: 2.0)

        requestLock.lock()
        XCTAssertEqual(requestCount, 1)
        requestLock.unlock()

        // Second track call for same 404 page -> should use cached negative result
        PoltioSDK.track(event: "view", params: ["url": "https://example.com/no-widget-page"])

        let exp = expectation(description: "Wait after second 404 call")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)

        requestLock.lock()
        XCTAssertEqual(requestCount, 1, "Repeated navigation to 404 page within 5 minutes should not re-query server")
        requestLock.unlock()
    }

    func testWidgetCacheCountLimit() {
        let cache = PoltioWidgetCache(defaultTTL: 300.0, countLimit: 2)
        let response1 = PoltioWidgetResponse(
            publicId: "widget-1",
            overlayOptions: PoltioOverlayOptions(triggerType: "box")
        )
        let response2 = PoltioWidgetResponse(
            publicId: "widget-2",
            overlayOptions: PoltioOverlayOptions(triggerType: "box")
        )
        let response3 = PoltioWidgetResponse(
            publicId: "widget-3",
            overlayOptions: PoltioOverlayOptions(triggerType: "box")
        )

        cache.set(result: .widget(response1), for: "https://example.com/1")
        cache.set(result: .widget(response2), for: "https://example.com/2")
        cache.set(result: .widget(response3), for: "https://example.com/3")

        XCTAssertNotNil(cache.get(for: "https://example.com/3"))
    }

    func testWidgetCacheTransientErrorNotCached() {
        let mockSession = createMockSession()
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_500_not_cached")
        sdk.apiClient = PoltioAPIClient(session: mockSession)

        var requestCount = 0
        let requestLock = NSLock()
        let firstExp = expectation(description: "First 500 error completed")
        let secondExp = expectation(description: "Second request completed on retry")

        MockURLProtocol.requestHandler = { request in
            requestLock.lock()
            requestCount += 1
            let count = requestCount
            requestLock.unlock()

            if count == 1 {
                firstExp.fulfill()
                let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
                return (response, Data("Server Error".utf8))
            } else {
                secondExp.fulfill()
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let json = """
                {"public_id":"recovered_id","overlay_options":{"trigger-type":"box"}}
                """
                return (response, Data(json.utf8))
            }
        }

        PoltioSDK.track(event: "view", params: ["url": "https://example.com/flaky"])
        wait(for: [firstExp], timeout: 2.0)

        // Second call should retry because 500 error was NOT cached
        PoltioSDK.track(event: "view", params: ["url": "https://example.com/flaky"])
        wait(for: [secondExp], timeout: 2.0)

        requestLock.lock()
        XCTAssertEqual(requestCount, 2, "Transient 500 server error should not be cached")
        requestLock.unlock()
    }

    func testClearCacheAndCustomTTLAndLimit() {
        let sdk = PoltioSDK.shared
        PoltioSDK.configure(clientKey: "pk_test_cache_config")

        XCTAssertEqual(PoltioSDK.cacheTTL, 300.0)
        XCTAssertEqual(PoltioSDK.cacheLimit, 100)

        PoltioSDK.cacheTTL = 120.0
        XCTAssertEqual(PoltioSDK.cacheTTL, 120.0)

        PoltioSDK.cacheLimit = 50
        XCTAssertEqual(PoltioSDK.cacheLimit, 50)

        PoltioSDK.clearCache()

        // Test with cacheTTL = 0 (disabled cache)
        let mockSession = createMockSession()
        sdk.apiClient = PoltioAPIClient(session: mockSession)
        PoltioSDK.cacheTTL = 0

        var requestCount = 0
        let requestLock = NSLock()
        let req1Exp = expectation(description: "Req 1")
        let req2Exp = expectation(description: "Req 2")

        MockURLProtocol.requestHandler = { request in
            requestLock.lock()
            requestCount += 1
            let count = requestCount
            requestLock.unlock()

            if count == 1 {
                req1Exp.fulfill()
            } else if count == 2 {
                req2Exp.fulfill()
            }

            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("{\"public_id\":\"test\",\"overlay_options\":{}}".utf8))
        }

        PoltioSDK.track(event: "view", params: ["url": "https://example.com/no-cache"])
        wait(for: [req1Exp], timeout: 2.0)

        PoltioSDK.track(event: "view", params: ["url": "https://example.com/no-cache"])
        wait(for: [req2Exp], timeout: 2.0)

        requestLock.lock()
        XCTAssertEqual(requestCount, 2, "When cacheTTL is 0, cache is disabled and every track triggers network request")
        requestLock.unlock()
    }

    func testConcurrentCacheOperations() {
        let cache = PoltioWidgetCache(defaultTTL: 300.0, countLimit: 100)
        let group = DispatchGroup()

        for i in 0 ..< 100 {
            group.enter()
            DispatchQueue.global().async {
                let url = "https://example.com/page/\(i % 10)"
                if i % 3 == 0 {
                    let dummyWidget = PoltioWidgetResponse(
                        publicId: "widget_\(i)",
                        overlayOptions: PoltioOverlayOptions(triggerType: "box")
                    )
                    cache.set(result: .widget(dummyWidget), for: url)
                } else if i % 3 == 1 {
                    cache.set(result: .noWidget, for: url)
                } else {
                    _ = cache.get(for: url)
                }

                if i % 25 == 0 {
                    cache.clear()
                }
                group.leave()
            }
        }

        let result = group.wait(timeout: .now() + 3.0)
        XCTAssertEqual(result, .success, "Concurrent cache operations must finish safely without deadlocking")
    }

    func testCardTriggerResponseDecodingWithLivePayload() throws {
        let json = """
        {
          "id": 401,
          "public_id": "6c964c1d-6eb4-4c19-ad16-342bd59bdac3",
          "overlay_options": {
            "floating-bar-text-button": "Get Started",
            "floating-bar-text-color-button": "black",
            "floating-bar-text-color-first": "white",
            "floating-bar-text-color-second": "white",
            "floating-bar-text-first": "Try Our",
            "floating-bar-text-second": "Product Finder",
            "floating-bgcolor": "rgb(174, 174, 209)",
            "floating-box-bg-color-first": "white",
            "floating-box-bg-color-second": "white",
            "floating-box-close-remember-duration": "48",
            "floating-box-full-image-mode": "false",
            "floating-box-open-on-scroll": "true",
            "floating-box-resize": "1",
            "floating-box-show-close-button": "false",
            "floating-box-start-mode": "closed",
            "floating-box-text-align-first": "flex-start",
            "floating-box-text-align-second": "flex-start",
            "floating-box-text-color-first": "black",
            "floating-box-text-color-second": "black",
            "floating-box-text-first-font-size": "1rem",
            "floating-box-text-first-font-weight": "700",
            "floating-box-text-second-font-size": "1.25rem",
            "floating-box-text-second-font-weight": "700",
            "floating-buttontext": "Start Now",
            "floating-desc": "Let's find your perfect new TV together",
            "floating-design-type": "2025-01",
            "floating-display-type": "slideover",
            "floating-hide-button": "false",
            "floating-icon-color": "#1E3D54",
            "floating-initial-position": "collapsed",
            "floating-mobile-top-border-radius": "1.75em",
            "floating-pill-close-remember-duration": "48",
            "floating-pill-show-close-button": "false",
            "floating-pill-start-mode": "closed",
            "floating-position": "bottom-right",
            "floating-product-card-enabled": "false",
            "floating-pulsate-color": "white",
            "floating-show-pulsate": "true",
            "floating-text-color-first": "white",
            "floating-text-color-second": "white",
            "floating-text-color-third": "#CA9B6F",
            "floating-text-first": "Try our",
            "floating-text-second": "PRODUCT",
            "floating-text-third": "FINDER",
            "floating-textcolor": "white",
            "floating-title": "TV Finder",
            "floating-widget-icon-color": "#1E3D54",
            "floating-zindex": "100",
            "widget-bgcolor": "white",
            "widget-disclaimer": "off"
          }
        }
        """
        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(PoltioWidgetResponse.self, from: data)

        XCTAssertEqual(decoded.publicId, "6c964c1d-6eb4-4c19-ad16-342bd59bdac3")
        XCTAssertTrue(decoded.overlayOptions.isCardTrigger, "Should detect card / slideover trigger")
        XCTAssertFalse(decoded.overlayOptions.isBoxTrigger, "Should not be box trigger")
        XCTAssertFalse(decoded.overlayOptions.isPillTrigger, "Should not be pill trigger")
        XCTAssertEqual(decoded.overlayOptions.triggerType, "card")
        XCTAssertEqual(decoded.overlayOptions.floatingTitle, "TV Finder")
        XCTAssertEqual(decoded.overlayOptions.floatingDesc, "Let's find your perfect new TV together")
        XCTAssertEqual(decoded.overlayOptions.floatingButtonText, "Start Now")
        XCTAssertEqual(decoded.overlayOptions.floatingDesignType, "2025-01")
        XCTAssertEqual(decoded.overlayOptions.floatingDisplayType, "slideover")
        XCTAssertEqual(decoded.overlayOptions.floatingBgColor, "rgb(174, 174, 209)")
        XCTAssertEqual(decoded.overlayOptions.floatingTextColor, "white")
        XCTAssertEqual(decoded.overlayOptions.floatingIconColor, "#1E3D54")
        XCTAssertEqual(decoded.overlayOptions.floatingPosition, "bottom-right")
        XCTAssertEqual(decoded.overlayOptions.floatingMobileTopBorderRadius, "1.75em")
        XCTAssertFalse(decoded.overlayOptions.isInitialActive)
        XCTAssertEqual(decoded.overlayOptions.verticalPosition, "bottom")
        XCTAssertEqual(decoded.overlayOptions.horizontalPosition, "right")
        XCTAssertFalse(decoded.overlayOptions.hideButton)
        XCTAssertEqual(decoded.overlayOptions.floatingZindex, 100)
        XCTAssertEqual(decoded.overlayOptions.widgetBg, "white")
        XCTAssertFalse(decoded.overlayOptions.productCardEnabled)
        XCTAssertEqual(decoded.overlayOptions.textFirst, "Try our")
        XCTAssertEqual(decoded.overlayOptions.textSecond, "PRODUCT")
        XCTAssertEqual(decoded.overlayOptions.textThird, "FINDER")
        XCTAssertEqual(decoded.overlayOptions.pulsateColor, "white")
        XCTAssertTrue(decoded.overlayOptions.showPulsate)
        XCTAssertEqual(decoded.overlayOptions.pillStartMode, "closed")
        XCTAssertFalse(decoded.overlayOptions.pillShowCloseButton)
        XCTAssertEqual(decoded.overlayOptions.pillCloseRememberDuration, 48)
        XCTAssertEqual(decoded.overlayOptions.boxTextColorFirst, "black")
        XCTAssertEqual(decoded.overlayOptions.boxBgColorFirst, "white")
        XCTAssertEqual(decoded.overlayOptions.boxTextFirstFontSizeRaw, "1rem")
        XCTAssertEqual(decoded.overlayOptions.boxTextFirstFontWeightRaw, "700")
        XCTAssertEqual(decoded.overlayOptions.boxTextAlignFirstRaw, "flex-start")
        XCTAssertEqual(decoded.overlayOptions.boxStartMode, "closed")
        XCTAssertTrue(decoded.overlayOptions.boxOpenOnScroll)
        XCTAssertFalse(decoded.overlayOptions.boxShowCloseButton)
        XCTAssertEqual(decoded.overlayOptions.boxCloseRememberDuration, 48)
        XCTAssertEqual(decoded.overlayOptions.boxResize, 1)
        XCTAssertFalse(decoded.overlayOptions.boxFullImageMode)

        #if canImport(UIKit)
            let bgColor = decoded.overlayOptions.resolvedBgColor
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            bgColor.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(round(r * 255), 174)
            XCTAssertEqual(round(g * 255), 174)
            XCTAssertEqual(round(b * 255), 209)

            let iconColor = decoded.overlayOptions.resolvedIconColor
            iconColor.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(round(r * 255), 0x1E)
            XCTAssertEqual(round(g * 255), 0x3D)
            XCTAssertEqual(round(b * 255), 0x54)

            let textColor = decoded.overlayOptions.resolvedTextColor
            textColor.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(round(r * 255), 255)
            XCTAssertEqual(round(g * 255), 255)
            XCTAssertEqual(round(b * 255), 255)
        #endif
    }

    #if canImport(UIKit)
        func testColorParser() {
            // Hex tests
            let hex6 = PoltioColorParser.parse("#00A3FF")
            XCTAssertNotNil(hex6)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            hex6?.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(round(r * 255), 0)
            XCTAssertEqual(round(g * 255), 163)
            XCTAssertEqual(round(b * 255), 255)

            let hex3 = PoltioColorParser.parse("#FFF")
            XCTAssertNotNil(hex3)
            hex3?.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(round(r * 255), 255)
            XCTAssertEqual(round(g * 255), 255)
            XCTAssertEqual(round(b * 255), 255)

            // 8-digit hex follows CSS Color Module Level 4: #RRGGBBAA
            let hex8 = PoltioColorParser.parse("#00A3FF80")
            XCTAssertNotNil(hex8)
            hex8?.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(round(r * 255), 0)
            XCTAssertEqual(round(g * 255), 163)
            XCTAssertEqual(round(b * 255), 255)
            XCTAssertEqual(round(a * 255), 128)

            // RGB / RGBA tests
            let rgb = PoltioColorParser.parse("rgb(100, 150, 200)")
            XCTAssertNotNil(rgb)
            rgb?.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(round(r * 255), 100)
            XCTAssertEqual(round(g * 255), 150)
            XCTAssertEqual(round(b * 255), 200)

            let rgba = PoltioColorParser.parse("rgba(100, 150, 200, 0.5)")
            XCTAssertNotNil(rgba)
            rgba?.getRed(&r, green: &g, blue: &b, alpha: &a)
            XCTAssertEqual(a, 0.5, accuracy: 0.01)

            // Named colors
            let white = PoltioColorParser.parse("white")
            XCTAssertEqual(white, UIColor.white)
            let black = PoltioColorParser.parse("black")
            XCTAssertEqual(black, UIColor.black)

            // Invalid string
            let invalid = PoltioColorParser.parse("not_a_valid_color_string")
            XCTAssertNil(invalid)
        }

        func testFloatingCardTriggerViewInteractions() {
            let options = PoltioOverlayOptions(
                floatingTitle: "Custom Title",
                floatingDesc: "Custom Description",
                floatingButtonText: "Let's Go",
                floatingBgColor: "#00A3FF",
                floatingTextColor: "white",
                floatingIconColor: "#1E3D54",
                floatingDesignType: "2025-01",
                floatingDisplayType: "slideover"
            )
            let widget = PoltioWidgetResponse(
                publicId: "card_widget_123",
                overlayOptions: options
            )

            var openCount = 0
            let cardView = PoltioFloatingCardTriggerView(
                widget: widget,
                onOpenWidget: {
                    openCount += 1
                }
            )

            XCTAssertEqual(cardView.currentState, .collapsed)

            // Expand
            cardView.setState(.expanded, animated: false)
            XCTAssertEqual(cardView.currentState, .expanded)

            // Reset to collapsed
            cardView.resetToCollapsed(animated: false)
            XCTAssertEqual(cardView.currentState, .collapsed)

            // Test initial active option
            let activeOptions = PoltioOverlayOptions(
                floatingInitialPosition: "active",
                floatingTitle: "Active Title",
                floatingDesignType: "2025-01"
            )
            let activeWidget = PoltioWidgetResponse(publicId: "active_1", overlayOptions: activeOptions)
            let activeCardView = PoltioFloatingCardTriggerView(widget: activeWidget, onOpenWidget: {})
            XCTAssertEqual(activeCardView.currentState, .expanded)
        }

        func testEdgeTabsMirrorOnTheLeftEdge() {
            let roundedOnRight: CACornerMask = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            let roundedOnLeft: CACornerMask = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            let cases: [(position: String?, corners: CACornerMask, swipe: UISwipeGestureRecognizer.Direction)] = [
                (nil, roundedOnRight, .right),
                ("bottom-right", roundedOnRight, .right),
                ("center-left", roundedOnLeft, .left),
                ("bottom-left", roundedOnLeft, .left),
            ]

            for (position, corners, swipe) in cases {
                let box = PoltioFloatingBoxTriggerView(
                    widget: PoltioWidgetResponse(publicId: "box", overlayOptions: PoltioOverlayOptions(triggerType: "box", floatingPosition: position)),
                    onOpenWidget: {}
                )
                let card = PoltioFloatingCardTriggerView(
                    widget: PoltioWidgetResponse(publicId: "card", overlayOptions: PoltioOverlayOptions(triggerType: "card", floatingPosition: position)),
                    onOpenWidget: {}
                )

                for (name, trigger) in [("box", box as UIView), ("card", card as UIView)] {
                    // Subview 0 is the collapsed edge tab, subview 1 the expanded container.
                    let collapsedTab = trigger.subviews[0]
                    let expanded = trigger.subviews[1]
                    let label = "\(name) at \(position ?? "default")"
                    XCTAssertEqual(collapsedTab.layer.maskedCorners, corners, label)
                    XCTAssertEqual(collapsedTab.layer.shadowOffset.width < 0, corners == roundedOnRight, label)
                    let swipes = expanded.gestureRecognizers?.compactMap { $0 as? UISwipeGestureRecognizer }
                    XCTAssertEqual(swipes?.map(\.direction), [swipe], label)
                }
                XCTAssertEqual(box.subviews[1].subviews[0].layer.maskedCorners, corners, "box inner card at \(position ?? "default")")
            }
        }

        func testTriggersKeepTheirPhysicalSideInRightToLeftLayouts() {
            for isLeftDocked in [true, false] {
                let container = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
                container.semanticContentAttribute = .forceRightToLeft
                // Pinned to `leading`, the control lands on the right: the layout really is right-to-left.
                let control = UIView()
                let trigger = UIView()
                for view in [control, trigger] {
                    view.translatesAutoresizingMaskIntoConstraints = false
                    view.semanticContentAttribute = .forceRightToLeft
                    container.addSubview(view)
                    NSLayoutConstraint.activate([
                        view.widthAnchor.constraint(equalToConstant: 42),
                        view.heightAnchor.constraint(equalToConstant: 140),
                    ])
                }
                NSLayoutConstraint.activate([
                    control.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    control.topAnchor.constraint(equalTo: container.topAnchor),
                ])
                PoltioOverlayManager.pinTrigger(
                    trigger, in: container, vertical: "bottom", isLeftDocked: isLeftDocked,
                    horizontalInset: 0, verticalInset: 24, hugsRawEdgeHorizontally: true,
                    bottomObstruction: 50
                )
                container.layoutIfNeeded()

                XCTAssertEqual(control.frame.maxX, 402)
                if isLeftDocked {
                    XCTAssertEqual(trigger.frame.minX, 0)
                } else {
                    XCTAssertEqual(trigger.frame.maxX, 402)
                }
                // Lifted by its own bottom inset plus the host tab bar the overlay window can't see.
                XCTAssertEqual(trigger.frame.maxY, 874 - 24 - 50)
            }
        }

        func testBottomTriggersClearTheHostTabBar() {
            XCTAssertEqual(PoltioOverlayManager.tabBarOverlap(tabBarTop: 790, windowHeight: 874, safeAreaBottom: 34), 50)
            XCTAssertEqual(PoltioOverlayManager.tabBarOverlap(tabBarTop: 874, windowHeight: 874, safeAreaBottom: 34), 0)

            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            let tabs = UITabBarController()
            tabs.viewControllers = [UIViewController()]
            // Embedded as a child, the way SwiftUI's TabView hosts its UITabBarController.
            let root = UIViewController()
            root.addChild(tabs)
            root.view.addSubview(tabs.view)
            tabs.didMove(toParent: root)
            window.rootViewController = root
            window.isHidden = false

            XCTAssertTrue(PoltioOverlayManager.visibleTabBar(under: root) === tabs.tabBar)
            tabs.tabBar.isHidden = true
            XCTAssertNil(PoltioOverlayManager.visibleTabBar(under: root))
            XCTAssertNil(PoltioOverlayManager.visibleTabBar(under: UIViewController()))
        }

        func testBottomTriggerFollowsTheTabBarAfterItIsBuilt() throws {
            let container = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            func addTrigger() -> UIView {
                let trigger = UIView()
                trigger.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(trigger)
                NSLayoutConstraint.activate([
                    trigger.widthAnchor.constraint(equalToConstant: 42),
                    trigger.heightAnchor.constraint(equalToConstant: 140),
                ])
                return trigger
            }

            let trigger = addTrigger()
            let bottom = try XCTUnwrap(PoltioOverlayManager.pinTrigger(
                trigger, in: container, vertical: "bottom", isLeftDocked: false,
                horizontalInset: 0, verticalInset: 24, hugsRawEdgeHorizontally: true,
                bottomObstruction: 50
            ))
            container.layoutIfNeeded()
            XCTAssertEqual(trigger.frame.maxY, 874 - 24 - 50)

            // The tab bar hides: the trigger drops back to its own inset.
            XCTAssertTrue(PoltioOverlayManager.updateBottomClearance(bottom, inset: 24, overlap: 0))
            container.layoutIfNeeded()
            XCTAssertEqual(trigger.frame.maxY, 874 - 24)

            // Measured again with nothing changed, it stays put.
            XCTAssertFalse(PoltioOverlayManager.updateBottomClearance(bottom, inset: 24, overlap: 0))

            // Only a bottom-docked trigger has a clearance to follow.
            for vertical in ["top", "center"] {
                XCTAssertNil(PoltioOverlayManager.pinTrigger(
                    addTrigger(), in: container, vertical: vertical, isLeftDocked: false,
                    horizontalInset: 0, verticalInset: 24, hugsRawEdgeHorizontally: true
                ), vertical)
            }
        }

        func testPoltioWordmarkContrastsWithTheCardBackground() {
            func isLight(_ color: UIColor) -> Bool {
                var white: CGFloat = 0, alpha: CGFloat = 0
                color.getWhite(&white, alpha: &alpha)
                return white > 0.5
            }
            XCTAssertTrue(isLight(PoltioBrandingMarkView.wordmarkColor(on: UIColor(red: 0.12, green: 0.24, blue: 0.33, alpha: 1))), "navy card")
            XCTAssertTrue(isLight(PoltioBrandingMarkView.wordmarkColor(on: UIColor(red: 0, green: 0.62, blue: 0.93, alpha: 1))), "default blue card")
            XCTAssertFalse(isLight(PoltioBrandingMarkView.wordmarkColor(on: .white)), "white card")
        }

        func testOverlayManagerCardTriggerPresentation() {
            let options = PoltioOverlayOptions(
                floatingTitle: "TV Finder",
                floatingDesc: "Let's find your perfect new TV together",
                floatingButtonText: "Start Now",
                floatingBgColor: "rgb(174, 174, 209)",
                floatingDesignType: "2025-01",
                floatingDisplayType: "slideover"
            )
            let widget = PoltioWidgetResponse(
                publicId: "tv_widget_401",
                overlayOptions: options
            )

            let overlayManager = PoltioOverlayManager.shared
            overlayManager.showTrigger(widget: widget, puid: "test_puid_tv")

            let exp = expectation(description: "Wait for overlay manager async dispatch")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                overlayManager.hideTrigger()
                exp.fulfill()
            }
            wait(for: [exp], timeout: 1.0)
        }

        func testOverlayManagerDoesNotReportCtaViewForSuppressedTrigger() {
            let mockSession = createMockSession()
            let sdk = PoltioSDK.shared
            PoltioSDK.configure(clientKey: "pk_test_overlay_cta_suppressed")
            sdk.apiClient = PoltioAPIClient(session: mockSession)

            MockURLProtocol.requestHandler = { _ in
                XCTFail("cta-view must not be reported for a trigger suppressed via floating-hide-button")
                throw URLError(.badURL)
            }

            let widget = PoltioWidgetResponse(
                publicId: "suppressed_widget",
                overlayOptions: PoltioOverlayOptions(triggerType: "pill", hideButton: "true")
            )

            let overlayManager = PoltioOverlayManager.shared
            overlayManager.showTrigger(widget: widget, puid: nil)

            let exp = expectation(description: "Wait for overlay manager async dispatch")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                exp.fulfill()
            }
            wait(for: [exp], timeout: 1.0)
        }

        // MARK: - Stack trigger

        func testOverlayManagerDrawsStackTriggersAndSkipsUnreadableCardLists() {
            XCTAssertNil(PoltioOverlayManager.unsupportedTriggerReason(stackOptions()))
            XCTAssertNil(PoltioOverlayManager.unsupportedTriggerReason(PoltioOverlayOptions(triggerType: "pill")))
            XCTAssertNotNil(PoltioOverlayManager.unsupportedTriggerReason(PoltioOverlayOptions(triggerType: "stack", stackCards: "not json")))
            XCTAssertNotNil(PoltioOverlayManager.unsupportedTriggerReason(PoltioOverlayOptions(triggerType: "stack")))
            XCTAssertNotNil(PoltioOverlayManager.unsupportedTriggerReason(PoltioOverlayOptions(triggerType: "carousel")))

            // A skipped stack is never counted as a view.
            let mockSession = createMockSession()
            PoltioSDK.configure(clientKey: "pk_test_stack_broken")
            PoltioSDK.shared.apiClient = PoltioAPIClient(session: mockSession)
            MockURLProtocol.requestHandler = { _ in
                XCTFail("cta-view must not be reported for a stack whose cards can't be read")
                throw URLError(.badURL)
            }
            let broken = PoltioWidgetResponse(publicId: "stack_broken", overlayOptions: PoltioOverlayOptions(triggerType: "stack", stackCards: "[]"))
            PoltioOverlayManager.shared.showTrigger(widget: broken, puid: nil)
            let exp = expectation(description: "Wait for overlay manager async dispatch")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exp.fulfill() }
            wait(for: [exp], timeout: 1.0)
        }

        func testStackCardTapsOpenTheirOwnContentAsAccessibleButtons() throws {
            let widget = PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions(), widgetId: 77)
            var opened: [String] = []
            let view = try PoltioFloatingStackTriggerView(widget: widget, cards: XCTUnwrap(widget.overlayOptions.stackCards)) { opened.append($0.content) }

            XCTAssertEqual(view.state, .fanned)
            XCTAssertEqual(view.cardViews.map(\.card.content), ["content_a", "content_b", "content_c"])
            view.cardViews[2].simulateTap()
            view.cardViews[0].simulateTap()
            XCTAssertEqual(opened, ["content_c", "content_a"], "front and back cards each open their own content")
            XCTAssertTrue(view.cardViews.allSatisfy { !$0.isGlowing }, "the light sweep stops once a card is opened")

            for cardView in view.cardViews {
                XCTAssertTrue(cardView.isAccessibilityElement)
                XCTAssertTrue(cardView.accessibilityTraits.contains(.button))
                XCTAssertTrue(cardView.accessibilityLabel?.contains(cardView.card.title) == true)
            }
            XCTAssertEqual(view.closeButton.accessibilityLabel, "Close")
            // VoiceOver reads the front card and its × first.
            XCTAssertTrue(view.accessibilityElements?.first as? UIView === view.cardViews[0])
            XCTAssertTrue(view.accessibilityElements?[1] as? UIView === view.closeButton)
        }

        func testStackFanLeansTowardTheMiddleOfTheScreen() throws {
            func backCardShift(_ position: String, index: Int = 1) throws -> CGPoint {
                let widget = PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions(position: position))
                let view = try PoltioFloatingStackTriggerView(widget: widget, cards: XCTUnwrap(widget.overlayOptions.stackCards)) { _ in }
                let transform = view.fanTransform(index: index)
                XCTAssertEqual(transform.m12, 0, "back cards stand upright")
                XCTAssertEqual(transform.m21, 0, "back cards stand upright")
                return CGPoint(x: transform.m41, y: transform.m42)
            }
            let bottomRight = try backCardShift("bottom-right")
            XCTAssertLessThan(bottomRight.x, 0)
            XCTAssertLessThan(bottomRight.y, 0)
            let bottomLeft = try backCardShift("bottom-left")
            XCTAssertGreaterThan(bottomLeft.x, 0)
            XCTAssertLessThan(bottomLeft.y, 0)
            XCTAssertGreaterThan(try backCardShift("top-right").y, 0)

            // Odd back cards peek past the front card's top edge, even ones past its side.
            XCTAssertGreaterThan(abs(bottomRight.y), abs(bottomRight.x))
            let second = try backCardShift("bottom-right", index: 2)
            XCTAssertGreaterThan(abs(second.x), abs(second.y))
            let widget = PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions())
            let view = try PoltioFloatingStackTriggerView(widget: widget, cards: XCTUnwrap(widget.overlayOptions.stackCards)) { _ in }
            XCTAssertEqual(view.cardViews.map(\.style), [.card, .up, .side])
        }

        func testStackFoldIsRememberedForFortyEightHours() throws {
            let widget = PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions())
            let cards = try XCTUnwrap(widget.overlayOptions.stackCards)
            let view = PoltioFloatingStackTriggerView(widget: widget, cards: cards) { _ in }

            view.closeButton.simulateTap()
            XCTAssertEqual(view.state, .folded)
            XCTAssertTrue(view.cardViews.allSatisfy { !$0.isGlowing })
            XCTAssertTrue(view.accessibilityElements?.first as? UIView === view.pillView)
            XCTAssertEqual(view.pillView.accessibilityLabel, "Skincare Let's find your routine")

            let foldKey = PoltioFloatingStackTriggerView.foldKey(publicId: "content_a")
            XCTAssertTrue(PoltioTriggerDismissalStore.isDismissed(publicId: foldKey, now: Date().addingTimeInterval(47 * 3600)))
            XCTAssertFalse(PoltioTriggerDismissalStore.isDismissed(publicId: foldKey, now: Date().addingTimeInterval(49 * 3600)))
            XCTAssertFalse(PoltioTriggerDismissalStore.isDismissed(publicId: "content_a"), "a fold keeps the trigger on screen")

            // Later screens start folded; the pill fans the cards out again.
            let next = PoltioFloatingStackTriggerView(widget: widget, cards: cards) { _ in }
            XCTAssertEqual(next.state, .folded)
            next.pillView.simulateTap()
            XCTAssertEqual(next.state, .fanned)
            XCTAssertFalse(PoltioTriggerDismissalStore.isDismissed(publicId: foldKey))
            let reopened = PoltioFloatingStackTriggerView(widget: widget, cards: cards) { _ in }
            XCTAssertEqual(reopened.state, .fanned, "reopening the cards forgets the fold")
        }

        func testStackCascadeWaitsForTheWindow() throws {
            let widget = PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions())
            let view = try PoltioFloatingStackTriggerView(widget: widget, cards: XCTUnwrap(widget.overlayOptions.stackCards)) { _ in }
            XCTAssertNil(view.cardViews[1].layer.animationKeys(), "nothing animates off screen")
            XCTAssertEqual(view.cardViews[1].alpha, 1, "laid out in place until it's on screen")

            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            window.addSubview(view)
            defer { view.removeFromSuperview() }
            if !UIAccessibility.isReduceMotionEnabled {
                XCTAssertNotNil(view.cardViews[1].layer.animationKeys(), "the cascade plays once on screen")
            }
        }

        func testCollapsedStackStartsAsThePillAndCompactDrawsPills() throws {
            let collapsed = PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions(initialPosition: "collapsed"))
            let view = try PoltioFloatingStackTriggerView(widget: collapsed, cards: XCTUnwrap(collapsed.overlayOptions.stackCards)) { _ in }
            XCTAssertEqual(view.state, .folded)

            let compact = PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions(format: "compact"))
            let compactView = try PoltioFloatingStackTriggerView(widget: compact, cards: XCTUnwrap(compact.overlayOptions.stackCards)) { _ in }
            compactView.layoutIfNeeded()
            XCTAssertEqual(compactView.state, .fanned)
            XCTAssertEqual(compactView.cardViews[0].bounds.height, 48.75, accuracy: 0.5, "web's 3.75em at 13pt")
            XCTAssertEqual(compactView.cardViews.map(\.style), [.compact, .compact, .compact])
        }

        func testStackPillShowsTheButtonTextOrAChevron() throws {
            func pillContents(_ options: PoltioOverlayOptions) throws -> (texts: [String], symbols: Int) {
                let widget = PoltioWidgetResponse(publicId: "content_a", overlayOptions: options)
                let view = try PoltioFloatingStackTriggerView(widget: widget, cards: XCTUnwrap(options.stackCards)) { _ in }
                func all(_ v: UIView) -> [UIView] {
                    [v] + v.subviews.flatMap(all)
                }
                let views = all(view.pillView)
                return (views.compactMap { ($0 as? UILabel)?.text }, views.filter { ($0 as? UIImageView)?.image?.isSymbolImage == true }.count)
            }

            let chevron = try pillContents(stackOptions(initialPosition: "collapsed"))
            XCTAssertFalse(chevron.texts.contains("START"), "the pill opens the cards, so it never says Start")
            XCTAssertEqual(chevron.symbols, 1)

            let view = try pillContents(stackOptions(initialPosition: "collapsed", pillButton: "View"))
            XCTAssertTrue(view.texts.contains("VIEW"))
            XCTAssertEqual(view.symbols, 0)

            let options = stackOptions(initialPosition: "collapsed", pillButton: "View")
            let labelled = try PoltioFloatingStackTriggerView(widget: PoltioWidgetResponse(publicId: "content_a", overlayOptions: options), cards: XCTUnwrap(options.stackCards)) { _ in }
            XCTAssertEqual(labelled.pillView.accessibilityLabel, "Skincare Let's find your routine View", "the label holds the pill's visible text (WCAG 2.5.3)")
        }
    #endif

    private func stackOptions(position: String = "bottom-right", initialPosition: String? = nil, format: String? = nil, pillButton: String? = nil) -> PoltioOverlayOptions {
        PoltioOverlayOptions(
            triggerType: "stack",
            floatingInitialPosition: initialPosition,
            floatingPosition: position,
            stackCards: """
            [{"content":"content_a","title":"Skincare","desc":"Let's find your routine","button":"Start","bg":"#f2a38f","opacity":"80"},
             {"content":"content_b","title":"Hair Care","opacity":60},
             {"content":"content_c","title":"Sun Care"}]
            """,
            stackFormat: format,
            stackPillButton: pillButton
        )
    }

    func testStackCardsDecodeFromTheWidgetResponse() throws {
        let cards = ##"[{"content":" content_a ","title":"Skincare","desc":"Glow","button":"Go","text_color":"#111111","bg":"#f2a38f","button_bg":"#b8324a","opacity":"80","image":"widget/a.png"},{"content":"content_b","title":"Hair","opacity":20}]"##
        let encodedCards = try String(decoding: JSONEncoder().encode(cards), as: UTF8.self)
        let json = """
        {"id": 9, "public_id": "content_a", "overlay_options": {
          "trigger-type": "stack",
          "floating-title": "ignored by the stack",
          "floating-stack-cards": \(encodedCards),
          "floating-stack-pill-button": " View ",
          "floating-stack-title-size": "18",
          "floating-stack-desc-size": "4",
          "mobile": {"floating-stack-format": "compact"}
        }}
        """
        let decoded = try JSONDecoder().decode(PoltioWidgetResponse.self, from: Data(json.utf8))
        let options = decoded.overlayOptions

        XCTAssertTrue(options.isStackTrigger)
        XCTAssertFalse(options.isCardTrigger, "a stack's own copy must not make it a card trigger")
        XCTAssertEqual(options.stackTextSize("title"), 18.0 / 16, "px at web's 16px scale, in em")
        XCTAssertNil(options.stackTextSize("desc"), "outside 10-20 keeps the built-in size")
        XCTAssertNil(options.stackTextSize("button"))
        XCTAssertEqual(options.triggerType, "stack")
        XCTAssertTrue(options.isStackCompact)
        let stack = try XCTUnwrap(options.stackCards)
        XCTAssertEqual(stack.count, 2)
        XCTAssertEqual(stack[0], PoltioStackCard(content: "content_a", title: "Skincare", image: "widget/a.png", desc: "Glow", button: "Go", textColor: "#111111", bg: "#f2a38f", buttonBg: "#b8324a", opacity: 80))
        XCTAssertEqual(stack[0].imageUrl?.absoluteString, "https://cdn.poltio.com/160x160/widget/a.png")
        XCTAssertEqual(stack[0].alpha, 0.8, accuracy: 0.001)
        XCTAssertEqual(stack[1].alpha, 0.4, accuracy: 0.001, "opacity below the panel's 40 is clamped")
        XCTAssertNil(stack[1].imageUrl)
        XCTAssertFalse(PoltioOverlayOptions(triggerType: "stack").isStackCompact, "expanded is the default format")
        XCTAssertEqual(options.stackPillButton, "View")
        XCTAssertEqual(PoltioOverlayOptions(triggerType: "stack").stackPillButton, "", "empty shows a chevron")

        // The options survive the widget cache's encode/decode round trip.
        let roundTripped = try JSONDecoder().decode(PoltioWidgetResponse.self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(roundTripped.overlayOptions.stackCards, stack)
    }

    func testUnreadableStackCardListsAreSkipped() {
        let oneCard = #"[{"content":"a","title":"A"}]"#
        let sixCards = "[" + (1 ... 6).map { #"{"content":"c\#($0)","title":"T"}"# }.joined(separator: ",") + "]"
        for raw in ["", "not json", "{}", oneCard, sixCards, #"[{"content":"a","title":"A"},{"content":"b"}]"#, #"[{"content":"a","title":"A"},{"content":" ","title":"B"}]"#] {
            XCTAssertNil(PoltioOverlayOptions(triggerType: "stack", stackCards: raw).stackCards, raw)
        }
        XCTAssertNotNil(PoltioOverlayOptions(triggerType: "stack", stackCards: #"[{"content":"a","title":"A"},{"content":"b","title":"B"}]"#).stackCards)
    }

    func testStackReportsOtherCardsWithoutTheWidgetId() {
        XCTAssertEqual(stackOptions().otherStackContents(excluding: "content_a"), ["content_b", "content_c"])
        let repeated = PoltioOverlayOptions(triggerType: "stack", stackCards: #"[{"content":"x","title":"A"},{"content":"y","title":"B"},{"content":"y","title":"C"},{"content":"x","title":"D"}]"#)
        XCTAssertEqual(repeated.otherStackContents(excluding: "x"), ["y"], "each content once, never the widget's own")
        XCTAssertEqual(PoltioOverlayOptions(triggerType: "pill").otherStackContents(excluding: "x"), [])

        let mockSession = createMockSession()
        PoltioSDK.configure(clientKey: "pk_test_stack_cta")
        PoltioSDK.shared.apiClient = PoltioAPIClient(session: mockSession)
        let lock = NSLock()
        var reported: [String: Int?] = [:]
        let requests = expectation(description: "one cta-view per card")
        requests.expectedFulfillmentCount = 3
        MockURLProtocol.requestHandler = { request in
            let body = request.httpBody ?? request.httpBodyStreamData() ?? Data()
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            lock.lock()
            reported[json["public_id"] as? String ?? ""] = json["widget_id"] as? Int
            lock.unlock()
            requests.fulfill()
            return (HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!, nil)
        }

        PoltioSDK.shared.reportCtaView(widget: PoltioWidgetResponse(publicId: "content_a", overlayOptions: stackOptions(), widgetId: 77))
        wait(for: [requests], timeout: 2.0)
        XCTAssertEqual(reported, ["content_a": 77, "content_b": nil, "content_c": nil])
    }
}

#if canImport(UIKit)
    private extension UIControl {
        /// Runs the control's touch-up actions directly: `sendActions(for:)` goes through
        /// `UIApplication`, which a test bundle without a host app doesn't have.
        func simulateTap() {
            for target in allTargets {
                for action in actions(forTarget: target, forControlEvent: .touchUpInside) ?? [] {
                    (target as NSObject).perform(Selector(action), with: self)
                }
            }
        }
    }
#endif

private extension URLRequest {
    func httpBodyStreamData() -> Data? {
        guard let stream = httpBodyStream else { return nil }
        let bufferSize = 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        stream.open()
        defer { stream.close() }

        var data = Data()
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read > 0 {
                data.append(buffer, count: read)
            } else {
                break
            }
        }
        return data
    }
}
