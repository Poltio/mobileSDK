#if canImport(UIKit)
    import UIKit

    /// The `product_card` tile for the screen just tracked, handed to `PoltioSDK.onProductCard`.
    ///
    /// On the web the SDK inserts the tile into the page's product grid. An app's grid
    /// (`UICollectionView`, `LazyVGrid`) belongs to the app's own data source, so the app places the
    /// tile and the SDK supplies the view.
    @available(iOSApplicationExtension, unavailable)
    public final class PoltioProductCard {
        /// The tile's 1-based position among the grid's items, set on the dashboard
        /// (`floating-product-child-number`, default 1). Past the end of the grid, append it.
        public let position: Int

        let widget: PoltioWidgetResponse
        let puid: String?
        /// A standalone `product_card` reports its impression from the tile. Alongside a card, pill or
        /// box trigger, the floating trigger reports it instead, as on the web, unless
        /// `floating-hide-button` hides that trigger.
        private(set) var needsImpression: Bool
        /// The tile image once loaded, so a rebuilt cell shows it at once. Main thread only.
        var image: UIImage?

        /// `nil` unless the widget is a `product_card`, or a card, pill or box with
        /// `floating-product-card-enabled`, and has an image to show.
        init?(widget: PoltioWidgetResponse, puid: String?) {
            let options = widget.overlayOptions
            let hasFloatingTrigger = options.isBoxTrigger || options.isPillTrigger || options.isCardTrigger
            guard options.isProductCardTrigger || (hasFloatingTrigger && options.productCardEnabled),
                  options.resolvedProductImageUrl != nil
            else { return nil }
            self.widget = widget
            self.puid = puid
            position = max(1, Int(options.productChildNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 1)
            // A hidden floating trigger never reports, so the tile does, as the web does.
            needsImpression = options.isProductCardTrigger || options.hideButton
        }

        /// A new tile view: the dashboard image, which opens the widget when tapped. Call on the main
        /// thread. Wrap it in a `UIViewRepresentable` for SwiftUI.
        public func makeView() -> UIView {
            PoltioProductCardView(card: self)
        }

        /// Reports the impression once for this screen, however many views show the tile.
        func tileDidAppear() {
            guard needsImpression else { return }
            needsImpression = false
            PoltioSDK.shared.reportCtaView(widget: widget)
        }

        func openWidget() {
            PoltioOverlayManager.shared.presentWidgetWebView(
                publicId: widget.publicId, widgetId: widget.widgetId, puid: puid, overlayOptions: widget.overlayOptions
            )
        }
    }

    /// The tile view. With `floating-product-fit-row` it fills the bounds the host gives it (cover or
    /// contain over the background colour); without, it takes the image's own ratio.
    @available(iOSApplicationExtension, unavailable)
    final class PoltioProductCardView: UIControl {
        private let card: PoltioProductCard
        private let imageView = UIImageView()
        private var task: URLSessionDataTask?

        init(card: PoltioProductCard) {
            self.card = card
            super.init(frame: .zero)
            let options = card.widget.overlayOptions
            clipsToBounds = true
            if options.productFitRow {
                backgroundColor = PoltioColorParser.parse(options.productBgColor)
            }
            imageView.isUserInteractionEnabled = false
            addSubview(imageView)
            addTarget(self, action: #selector(didTap), for: .touchUpInside)
            PoltioTriggerAccessibility.configure(self, label: PoltioTriggerAccessibility.label(from: [options.floatingTitle]))
            if let image = card.image {
                show(image)
            } else {
                loadImage(from: options.resolvedProductImageUrl)
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            nil
        }

        deinit {
            task?.cancel()
        }

        override var isHighlighted: Bool {
            didSet { alpha = isHighlighted ? 0.85 : 1 }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let options = card.widget.overlayOptions
            imageView.frame = Self.imageFrame(
                imageSize: imageView.image?.size ?? bounds.size,
                in: bounds.size,
                contain: !options.productFitRow || options.productImageFitContain,
                anchor: options.productFitRow ? options.productImageAnchor : (0.5, 0.5)
            )
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                card.tileDidAppear()
            }
        }

        /// Where an image of `imageSize` goes in `bounds`, scaled to cover or fit inside them, with the
        /// free space split by `anchor` like CSS `object-position`.
        static func imageFrame(imageSize: CGSize, in bounds: CGSize, contain: Bool, anchor: (x: Double, y: Double)) -> CGRect {
            guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(origin: .zero, size: bounds) }
            let scaleX = bounds.width / imageSize.width
            let scaleY = bounds.height / imageSize.height
            let scale = contain ? min(scaleX, scaleY) : max(scaleX, scaleY)
            let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            return CGRect(
                x: (bounds.width - size.width) * anchor.x,
                y: (bounds.height - size.height) * anchor.y,
                width: size.width,
                height: size.height
            )
        }

        @objc private func didTap() {
            card.openWidget()
        }

        private func loadImage(from url: URL?) {
            guard let url else { return }
            task = URLSession.shared.dataTask(with: url) { [weak self, card = card] data, _, error in
                guard let data, let image = UIImage(data: data) else {
                    if (error as? URLError)?.code != .cancelled {
                        PoltioLogger.warning("Product card image failed to load from '\(url)'.")
                    }
                    return
                }
                DispatchQueue.main.async {
                    card.image = image
                    self?.show(image)
                }
            }
            task?.resume()
        }

        private func show(_ image: UIImage) {
            imageView.image = image
            if !card.widget.overlayOptions.productFitRow, image.size.width > 0 {
                // Below required, so a host that sizes the cell itself keeps its size.
                let ratio = heightAnchor.constraint(equalTo: widthAnchor, multiplier: image.size.height / image.size.width)
                ratio.priority = UILayoutPriority(999)
                ratio.isActive = true
            }
            setNeedsLayout()
        }
    }
#endif
