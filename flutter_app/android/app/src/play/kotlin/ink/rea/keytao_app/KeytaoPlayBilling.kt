package ink.rea.keytao_app

import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

internal class KeytaoPlayBilling(activity: MainActivity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "keytao/billing/google")
    private val products = mutableMapOf<String, Pair<ProductDetails, ProductDetails.SubscriptionOfferDetails>>()
    private val knownPurchases = mutableMapOf<String, Purchase>()
    private var pending: Pair<String, MethodChannel.Result>? = null
    private val waiting = mutableListOf<Pair<MethodChannel.Result, () -> Unit>>()
    private var connecting = false
    private var updatesEnabled = false
    private val client = BillingClient.newBuilder(activity)
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .setListener { response, purchases ->
            val active = pending
            pending = null
            val purchased = purchases.orEmpty().filter { it.purchaseState == Purchase.PurchaseState.PURCHASED }
            val match = purchases.orEmpty().firstOrNull { purchase ->
                active?.first?.let { it in purchase.products } == true
            }
            if (active != null) {
                active.second.success(when {
                    !ok(response) -> status(response)
                    match == null -> mapOf("status" to "error")
                    match.purchaseState == Purchase.PurchaseState.PENDING -> mapOf("status" to "pending")
                    match in purchased -> payload(match)
                    else -> mapOf("status" to "error")
                })
            }
            if (ok(response)) {
                for (purchase in purchased.filter { it != match }) {
                    channel.invokeMethod("transactionUpdated", payload(purchase))
                }
            }
        }
        .build()

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "startUpdates") {
                updatesEnabled = true
                result.success(null)
                resume()
            } else {
                connected(result) { handle(activity, call, result) }
            }
        }
    }

    private fun ok(response: BillingResult) =
        response.responseCode == BillingClient.BillingResponseCode.OK

    private fun status(response: BillingResult) = mapOf(
        "status" to if (response.responseCode == BillingClient.BillingResponseCode.USER_CANCELED) "cancelled" else "error",
        "code" to response.responseCode,
    )

    private fun failure(result: MethodChannel.Result, response: BillingResult) =
        result.error("play_billing", "Google Play Billing error ${response.responseCode}", null)

    private fun connected(result: MethodChannel.Result, action: () -> Unit) {
        if (client.isReady) {
            action()
            return
        }
        waiting.add(result to action)
        if (connecting) return
        connecting = true
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(response: BillingResult) = activityThread {
                val calls = drain()
                for ((reply, work) in calls) if (ok(response)) work() else failure(reply, response)
            }

            override fun onBillingServiceDisconnected() = activityThread {
                for ((reply, _) in drain()) reply.error("play_billing", "Google Play disconnected", null)
            }
        })
    }

    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private fun activityThread(action: () -> Unit) {
        main.post { action() }
    }

    private fun drain() = waiting.toList().also {
        waiting.clear()
        connecting = false
    }

    private fun payload(purchase: Purchase): Map<String, Any?> {
        knownPurchases[purchase.purchaseToken] = purchase
        return mapOf(
            "status" to "purchased",
            "productId" to purchase.products.singleOrNull(),
            "purchaseToken" to purchase.purchaseToken,
            "orderId" to purchase.orderId,
        )
    }

    private fun handle(activity: MainActivity, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "loadProducts" -> {
                val ids = call.argument<List<String>>("productIds").orEmpty()
                if (ids.isEmpty()) {
                    result.success(emptyList<Any>())
                    return
                }
                val query = QueryProductDetailsParams.newBuilder().setProductList(ids.map {
                    QueryProductDetailsParams.Product.newBuilder().setProductId(it)
                        .setProductType(BillingClient.ProductType.SUBS).build()
                }).build()
                client.queryProductDetailsAsync(query) { response, details -> activityThread {
                    if (!ok(response)) {
                        failure(result, response)
                    } else {
                        ids.forEach { products.remove(it) }
                        result.success(details.mapNotNull { product ->
                            val offer = product.subscriptionOfferDetails.orEmpty().singleOrNull {
                                it.offerId == null
                            } ?: return@mapNotNull null
                            val phases = offer.pricingPhases.pricingPhaseList
                            val recurring = phases.lastOrNull() ?: return@mapNotNull null
                            products[product.productId] = product to offer
                            mapOf(
                                "productId" to product.productId, "price" to recurring.formattedPrice,
                                "displayName" to product.name, "description" to product.description,
                                "pricingPhases" to phases.map {
                                    mapOf("price" to it.formattedPrice, "period" to it.billingPeriod,
                                        "cycleCount" to it.billingCycleCount, "recurrenceMode" to it.recurrenceMode)
                                },
                            )
                        })
                    }
                } }
            }
            "purchase" -> {
                val id = call.argument<String>("productId")
                val details = products[id]
                val account = call.argument<String>("obfuscatedAccountId")
                if (pending != null || id == null || details == null || account.isNullOrEmpty() || account.length > 64) {
                    result.error("play_billing", "Google Play purchase is unavailable", null)
                    return
                }
                val params = BillingFlowParams.ProductDetailsParams.newBuilder()
                    .setProductDetails(details.first).setOfferToken(details.second.offerToken).build()
                pending = id to result
                val response = client.launchBillingFlow(activity, BillingFlowParams.newBuilder()
                    .setProductDetailsParamsList(listOf(params)).setObfuscatedAccountId(account).build())
                if (!ok(response)) {
                    pending = null
                    result.success(status(response))
                }
            }
            "restorePurchases" -> {
                val params = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
                client.queryPurchasesAsync(params) { response, purchases -> activityThread {
                    if (!ok(response)) failure(result, response)
                    else result.success(purchases.filter { it.purchaseState == Purchase.PurchaseState.PURCHASED }.map(::payload))
                } }
            }
            "acknowledgePurchase" -> {
                val token = call.argument<String>("purchaseToken")
                val purchase = token?.let(knownPurchases::get)
                if (token == null || purchase == null) {
                    result.error("play_billing", "Unknown Google Play purchase", null)
                } else if (purchase.isAcknowledged) {
                    result.success(null)
                } else {
                    // The verification endpoint can acknowledge first.
                    val query = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
                    client.queryPurchasesAsync(query) { response, purchases ->
                        if (!ok(response)) {
                            failure(result, response)
                        } else if (purchases.any { it.purchaseToken == token && it.isAcknowledged }) {
                            result.success(null)
                        } else {
                            val params = AcknowledgePurchaseParams.newBuilder().setPurchaseToken(token).build()
                            client.acknowledgePurchase(params) { acknowledgement ->
                                if (ok(acknowledgement)) result.success(null) else failure(result, acknowledgement)
                            }
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun resume() {
        if (!updatesEnabled || pending != null) return
        val reply = object : MethodChannel.Result {
            override fun success(result: Any?) = Unit
            override fun error(code: String, message: String?, details: Any?) = Unit
            override fun notImplemented() = Unit
        }
        connected(reply) {
            val params = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
            client.queryPurchasesAsync(params) { response, purchases -> activityThread {
                if (ok(response) && updatesEnabled) {
                    for (purchase in purchases.filter {
                        it.purchaseState == Purchase.PurchaseState.PURCHASED && !it.isAcknowledged
                    }) channel.invokeMethod("transactionUpdated", payload(purchase))
                }
            } }
        }
    }

    fun dispose() {
        updatesEnabled = false
        channel.setMethodCallHandler(null)
        pending?.second?.error("play_billing", "Google Play purchase interrupted", null)
        pending = null
        for ((reply, _) in drain()) reply.error("play_billing", "Google Play connection closed", null)
        client.endConnection()
    }
}
