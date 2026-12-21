package com.poltio.exampleapp.ui.components

import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.poltio.exampleapp.models.Product
import com.poltio.sdk.PoltioProductCard

/** The tile Poltio handed over for the screen tracked last (`PoltioSDK.onProductCard`, set in `TechStoreApplication`). */
object ProductCardState {
    var card by mutableStateOf<PoltioProductCard?>(null)
}

/** The SDK's tile view in Compose. A new card gets a new view. */
@Composable
fun PoltioProductCardTile(card: PoltioProductCard) {
    key(card) {
        AndroidView(
            factory = { context -> card.makeView(context) },
            modifier = Modifier
                .fillMaxWidth()
                .padding(vertical = 6.dp)
                .defaultMinSize(minHeight = 160.dp),
        )
    }
}

private const val TILE_KEY = "poltio-product-card"

/** Product rows with the Poltio tile at the position set on the dashboard, or after the last product. */
fun LazyListScope.productRowsWithTile(
    products: List<Product>,
    card: PoltioProductCard?,
    onNavigateProduct: (String) -> Unit,
) {
    // Stable keys: the tile arriving or moving keeps each row's state.
    val tileIndex = card?.let { minOf(it.position - 1, products.size) } ?: -1
    products.forEachIndexed { index, product ->
        if (card != null && index == tileIndex) item(key = TILE_KEY) { PoltioProductCardTile(card) }
        item(key = product.id) { ProductCard(product = product) { onNavigateProduct(product.id) } }
    }
    if (card != null && tileIndex == products.size) item(key = TILE_KEY) { PoltioProductCardTile(card) }
}
