@testable import PoltioSDK
import XCTest

final class PoltioProductCardTests: XCTestCase {
    override func tearDown() {
        super.tearDown()
        PoltioSDK.shared.reset()
    }

    func testDecodesProductCardTriggerAndFields() throws {
        let json = """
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
        """
        let options = try JSONDecoder().decode(PoltioOverlayOptions.self, from: Data(json.utf8))

        XCTAssertTrue(options.isProductCardTrigger)
        XCTAssertFalse(options.isCardTrigger, "A title must not turn a product card into a card trigger")
        XCTAssertEqual(options.triggerType, "product_card")
        XCTAssertTrue(options.productFitRow)
        XCTAssertFalse(options.productImageFitContain, "The mobile override wins")
        XCTAssertEqual(options.productImageAnchor.y, 0)
        XCTAssertEqual(options.productBgColor, "#ffffff")
        XCTAssertEqual(options.productChildNumber, "3")
        XCTAssertEqual(options.resolvedProductImageUrl?.absoluteString, "https://storage.googleapis.com/poltio/widget/tile.jpg")
    }

    func testProductImageDefaultsAndFullURL() {
        let options = PoltioOverlayOptions(productImage: "https://cdn.example.com/a.png")
        XCTAssertFalse(options.productFitRow)
        XCTAssertFalse(options.productImageFitContain)
        XCTAssertEqual(options.resolvedProductImageUrl?.absoluteString, "https://cdn.example.com/a.png")
        XCTAssertNil(PoltioOverlayOptions(productImage: "  ").resolvedProductImageUrl)
        XCTAssertEqual(PoltioOverlayOptions(productImage: "widget/summer sale.jpg").resolvedProductImageUrl?.absoluteString, "https://storage.googleapis.com/poltio/widget/summer%20sale.jpg")
        XCTAssertEqual(PoltioOverlayOptions(productImage: "widget/summer%20sale.jpg").resolvedProductImageUrl?.absoluteString, "https://storage.googleapis.com/poltio/widget/summer%20sale.jpg", "Not encoded twice")
        XCTAssertEqual(PoltioOverlayOptions(productImage: "content/photo%281%29.jpg").resolvedProductImageUrl?.absoluteString, "https://storage.googleapis.com/poltio/content/photo(1).jpg")
    }

    func testProductImageAnchorReadsObjectPosition() {
        let cases: [(String?, Double, Double)] = [
            (nil, 0.5, 0.5), ("center", 0.5, 0.5), ("left", 0, 0.5), ("top", 0.5, 0),
            ("bottom right", 1, 1), ("right top", 1, 0), ("top left", 0, 0), ("center bottom", 0.5, 1),
            ("25% 75%", 0.25, 0.75), ("30%", 0.3, 0.5), ("10px 20px", 0.5, 0.5),
        ]
        for (raw, x, y) in cases {
            let anchor = PoltioOverlayOptions(productImagePosition: raw).productImageAnchor
            XCTAssertEqual(anchor.x, x, accuracy: 0.0001, raw ?? "nil")
            XCTAssertEqual(anchor.y, y, accuracy: 0.0001, raw ?? "nil")
        }
    }

    #if canImport(UIKit)
        private let image = "http://127.0.0.1:9/tile.jpg"

        private func widget(_ options: PoltioOverlayOptions) -> PoltioWidgetResponse {
            PoltioWidgetResponse(publicId: "pc_1", overlayOptions: options, widgetId: 7)
        }

        func testTileOnlyForProductCardOrEnabledFloatingTrigger() {
            let card = PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "product_card", productChildNumber: "4", productImage: image)), puid: nil)
            XCTAssertEqual(card?.position, 4)
            XCTAssertEqual(PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "product_card", productImage: image)), puid: nil)?.position, 1)
            XCTAssertEqual(PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "product_card", productChildNumber: "0", productImage: image)), puid: nil)?.position, 1)
            XCTAssertNil(PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "product_card")), puid: nil), "No image, no tile")
            XCTAssertNotNil(PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "pill", productCardEnabled: "true", productImage: image)), puid: nil))
            XCTAssertNil(PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "box", productImage: image)), puid: nil))
        }

        func testTileReportsWhenNoFloatingTriggerWillOnce() {
            let standalone = PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "product_card", productImage: image)), puid: nil)
            XCTAssertEqual(standalone?.needsImpression, true)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
            if let view = standalone?.makeView() {
                window.addSubview(view)
            }
            XCTAssertEqual(standalone?.needsImpression, false)

            let alongsidePill = PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "pill", productCardEnabled: "true", productImage: image)), puid: nil)
            XCTAssertEqual(alongsidePill?.needsImpression, false, "The pill reports the impression")

            let besideHiddenBox = PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "box", hideButton: "true", productCardEnabled: "true", productImage: image)), puid: nil)
            XCTAssertEqual(besideHiddenBox?.needsImpression, true, "A hidden box never reports, so the tile does")
        }

        func testNewViewShowsTheImageAlreadyLoaded() {
            let card = PoltioProductCard(widget: widget(PoltioOverlayOptions(triggerType: "product_card", productImage: image)), puid: nil)
            let loaded = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 3)).image { _ in }
            card?.image = loaded
            let imageView = card?.makeView().subviews.compactMap { $0 as? UIImageView }.first
            XCTAssertTrue(imageView?.image === loaded, "A rebuilt cell shows the image without loading it again")
        }

        func testImageFrameCoversOrContainsAtTheAnchor() {
            let image = CGSize(width: 200, height: 100)
            let bounds = CGSize(width: 100, height: 100)
            XCTAssertEqual(PoltioProductCardView.imageFrame(imageSize: image, in: bounds, contain: false, anchor: (0, 0.5)), CGRect(x: 0, y: 0, width: 200, height: 100))
            XCTAssertEqual(PoltioProductCardView.imageFrame(imageSize: image, in: bounds, contain: false, anchor: (1, 0.5)), CGRect(x: -100, y: 0, width: 200, height: 100))
            XCTAssertEqual(PoltioProductCardView.imageFrame(imageSize: image, in: bounds, contain: true, anchor: (0.5, 1)), CGRect(x: 0, y: 50, width: 100, height: 50))
        }

        func testTrackedScreensHandTheirTileThenNil() {
            PoltioSDK.configure(clientKey: "pk_test_product_card")
            let cache = PoltioSDK.shared.widgetCache
            cache.set(result: .widget(widget(PoltioOverlayOptions(triggerType: "product_card", productChildNumber: "2", productImage: image))), for: "myapp://plp/phones")
            cache.set(result: .widget(widget(PoltioOverlayOptions(triggerType: "box"))), for: "myapp://pdp/1")
            cache.set(result: .noWidget, for: "myapp://home")

            var received: [PoltioProductCard?] = []
            let delivered = expectation(description: "Every tracked screen delivers")
            delivered.expectedFulfillmentCount = 3
            PoltioSDK.onProductCard = { card in
                XCTAssertTrue(Thread.isMainThread)
                received.append(card)
                delivered.fulfill()
            }

            PoltioSDK.track(event: "view", params: ["url": "myapp://plp/phones"])
            PoltioSDK.track(event: "view", params: ["url": "myapp://pdp/1"])
            PoltioSDK.track(event: "view", params: ["url": "myapp://home"])
            wait(for: [delivered], timeout: 2)

            XCTAssertEqual(received.count, 3)
            XCTAssertEqual(received.first??.position, 2)
            XCTAssertNil(received[1], "A box without floating-product-card-enabled has no tile")
            XCTAssertNil(received[2], "No widget, no tile")
        }
    #endif
}
