package com.poltio.exampleapp.ui.screens

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.poltio.exampleapp.models.SampleCatalog
import com.poltio.exampleapp.services.PoltioSDKPlaceholder
import com.poltio.exampleapp.ui.components.ProductCardState
import com.poltio.exampleapp.ui.components.productRowsWithTile

const val PRODUCT_CARD_DEMO_URL = "poltiodemo://product-card"

/**
 * A product list of its own for trying the product card trigger and taking screenshots. Tracked as
 * [PRODUCT_CARD_DEMO_URL]: point a `product_card` widget (or a card, pill or box with "product card
 * enabled") at that URL.
 */
@Composable
fun ProductCardDemoScreen(onNavigateProduct: (String) -> Unit) {
    LaunchedEffect(Unit) {
        PoltioSDKPlaceholder.trackScreen("Product Card Demo", url = PRODUCT_CARD_DEMO_URL)
    }
    val card = ProductCardState.card

    LazyColumn(modifier = Modifier.fillMaxSize().padding(16.dp)) {
        item {
            Text(text = "Product Card", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onBackground)
            Text(
                text = card?.let { "Tile at position ${it.position}" } ?: "No tile for $PRODUCT_CARD_DEMO_URL",
                fontSize = 12.sp,
                fontFamily = FontFamily.Monospace,
                color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.6f),
                modifier = Modifier.padding(vertical = 8.dp),
            )
        }
        productRowsWithTile(SampleCatalog.products, card, onNavigateProduct)
    }
}
