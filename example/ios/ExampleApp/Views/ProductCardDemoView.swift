import PoltioSDK
import SwiftUI

/// The tile Poltio handed over for the screen tracked last (`PoltioSDK.onProductCard`, set in the app's init).
final class ProductCardStore: ObservableObject {
    static let shared = ProductCardStore()
    @Published var card: PoltioProductCard?
}

/// The SDK's tile view in SwiftUI.
struct PoltioProductCardTile: UIViewRepresentable {
    let card: PoltioProductCard

    func makeUIView(context _: Context) -> UIView {
        card.makeView()
    }

    func updateUIView(_: UIView, context _: Context) {}
}

/// A product grid with the Poltio tile at the position set on the dashboard, or after the last product.
struct ProductGrid: View {
    let products: [Product]
    @ObservedObject private var productCard = ProductCardStore.shared

    private let columns = [
        GridItem(.flexible(), spacing: 16),
        GridItem(.flexible(), spacing: 16),
    ]

    /// One grid item per cell, so the tile arriving shifts the products without SwiftUI losing track of them.
    private enum Cell: Identifiable {
        case product(Product)
        case tile(PoltioProductCard)

        var id: String {
            switch self {
            case let .product(product): product.id
            case .tile: "poltio-product-card"
            }
        }
    }

    private var cells: [Cell] {
        var cells = products.map(Cell.product)
        if let card = productCard.card {
            cells.insert(.tile(card), at: min(card.position - 1, cells.count))
        }
        return cells
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(cells) { cell in
                switch cell {
                case let .product(product):
                    NavigationLink(destination: PDPView(product: product)) {
                        ProductCardView(product: product)
                            .frame(height: 250)
                    }
                case let .tile(card):
                    tile(card)
                }
            }
        }
    }

    private func tile(_ card: PoltioProductCard) -> some View {
        PoltioProductCardTile(card: card)
            .id(ObjectIdentifier(card))
            .frame(height: 250)
            .cornerRadius(12)
    }
}

/// A product grid of its own for trying the product card trigger and taking screenshots. Tracked as
/// `poltiodemo://product-card`: point a `product_card` widget (or a card, pill or box with "product card
/// enabled") at that URL.
struct ProductCardDemoView: View {
    static let trackedURL = "poltiodemo://product-card"

    @ObservedObject private var productCard = ProductCardStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(productCard.card.map { "Tile at position \($0.position)" } ?? "No tile for \(Self.trackedURL)")
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
                    .padding(.horizontal)

                ProductGrid(products: Product.sampleProducts)
                    .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .navigationTitle("Product Card")
        .background(Color(UIColor.systemGroupedBackground))
        .onAppear {
            PoltioSDK.track(event: "view", params: ["url": Self.trackedURL])
        }
    }
}
