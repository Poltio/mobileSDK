import PoltioSDK
import SwiftUI

struct PLPView: View {
    let category: ProductCategory

    var categoryProducts: [Product] {
        Product.sampleProducts.filter { $0.category == category }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Banner for Category
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(category.rawValue) Catalog")
                            .font(.headline)
                            .foregroundColor(.secondary)
                        Text("Browse top-rated \(category.rawValue.lowercased())")
                            .font(.title2)
                            .fontWeight(.bold)
                    }
                    Spacer()
                    Image(systemName: category.iconName)
                        .font(.system(size: 40))
                        .foregroundColor(.blue)
                }
                .padding()
                #if os(iOS)
                    .background(Color(UIColor.secondarySystemGroupedBackground))
                #else
                    .background(Color.gray.opacity(0.1))
                #endif
                    .cornerRadius(16)
                    .padding(.horizontal)

                // Product Grid, with the Poltio product card tile when the screen has one
                ProductGrid(products: categoryProducts)
                    .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .navigationTitle(category.rawValue)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .background(Color(UIColor.systemGroupedBackground))
        #else
            .background(Color.gray.opacity(0.05))
        #endif
            .onAppear {
                PoltioSDK.track(event: "view", params: ["url": "poltiodemo://plp/\(category.rawValue.lowercased())"])
            }
    }
}
