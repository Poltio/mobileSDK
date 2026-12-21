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

/** Product rows with the Poltio tile at the position set on the dashboard, or after the last product. */
fun LazyListScope.productRowsWithTile(
    products: List<Product>,
    card: PoltioProductCard?,
    onNavigateProduct: (String) -> Unit,
) {
    products.forEachIndexed { index, product ->
        if (card != null && index == card.position - 1) item { PoltioProductCardTile(card) }
        item { ProductCard(product = product) { onNavigateProduct(product.id) } }
    }
    if (card != null && card.position > products.size) {
        item { PoltioProductCardTile(card) }
    }
}
