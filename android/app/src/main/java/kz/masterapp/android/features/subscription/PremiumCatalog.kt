package kz.masterapp.android.features.subscription

import android.app.Activity
import android.content.Context
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import com.android.billingclient.api.queryProductDetails
import com.android.billingclient.api.queryPurchasesAsync
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kz.masterapp.core.ApiFailure
import java.math.BigDecimal
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** What a purchase ended with. */
enum class PremiumPurchaseResult {
    Purchased,
    /** Waits for the payment to clear (a pending purchase): Premium turns on later. */
    Pending,
    Cancelled,
}

/** Hands a store purchase token to the server; throws when the server did not take it. */
typealias PurchaseDelivery = suspend (purchaseToken: String) -> Unit

/** The server refused the purchase for good (a 4xx other than 401): the master sees why, and it is not reported again. */
fun isRefusal(error: Throwable): Boolean = error is ApiFailure && error.status in 400..499 && error.status != 401

/**
 * The store side of Premium: prices, whether the free month is offered, purchase and restore. The server decides
 * whether the master has Premium, and acknowledges a purchase with Google once it has it: a purchase it never
 * gets is refunded by Google after three days.
 */
interface PremiumCatalog {
    suspend fun offers(): PremiumOffers
    /** Whether this store account still gets the free month: false when no plan offers it, null when the store cannot say. */
    suspend fun trialEligibility(): Boolean?
    /**
     * Buys [period] and hands the purchase to the server with [deliver]. Purchased once the server has it; a delivery
     * that fails for now leaves it Pending (it is handed over again later), a refusal ([isRefusal]) is thrown.
     * [account] ties the purchase to the master, so the server can match Google's reports to them.
     */
    suspend fun purchase(period: PremiumPeriod, account: String?, activity: Activity?, deliver: PurchaseDelivery): PremiumPurchaseResult
    /** Hands the account's purchases to the server again. */
    suspend fun restore(deliver: PurchaseDelivery)
    /**
     * Hands purchases the server has not acknowledged to [deliver] now, in [scope], and whenever one arrives outside
     * a purchase (a pending payment that cleared). Replaces an earlier listener; null stops it.
     */
    fun listen(scope: CoroutineScope?, deliver: PurchaseDelivery?)
}

/** The store refused or failed; [code] is a `BillingClient.BillingResponseCode`. */
class BillingFailure(val code: Int, message: String) : Exception("Google Play Billing $code: $message")

/**
 * Google Play Billing. One subscription, [PRODUCT_ID], with the base plans of [PremiumPeriod]; the free month is an
 * offer on a base plan whose first phase costs nothing. Google lists only the offers this account may take, so a
 * free-trial offer in the answer means the account is eligible.
 */
class PlayPremiumCatalog(context: Context) : PremiumCatalog, PurchasesUpdatedListener {
    companion object {
        /** Play Console → Monetize → Subscriptions. */
        const val PRODUCT_ID = "premium"
    }

    private val context = context.applicationContext
    /** Built on first use: when the master's plan first loads, to hand over purchases the server has not got. */
    private val client by lazy {
        BillingClient.newBuilder(context)
            .setListener(this)
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .enableAutoServiceReconnection()
            .build()
    }
    private val lock = Mutex()
    /** What the purchase flow ended with, and the token of the purchase it made. */
    @Volatile private var purchaseResult: CompletableDeferred<Pair<PremiumPurchaseResult, String?>>? = null
    @Volatile private var listener: Pair<CoroutineScope, PurchaseDelivery>? = null

    private suspend fun connect() {
        if (client.isReady) return
        suspendCancellableCoroutine { continuation ->
            client.startConnection(object : BillingClientStateListener {
                override fun onBillingSetupFinished(result: BillingResult) {
                    if (!continuation.isActive) return
                    if (result.responseCode == BillingClient.BillingResponseCode.OK) continuation.resume(Unit)
                    else continuation.resumeWithException(BillingFailure(result.responseCode, result.debugMessage))
                }
                override fun onBillingServiceDisconnected() {}
            })
        }
    }

    /**
     * Asks Google every time: the offers this account may take change once it starts the free month or subscribes,
     * so an answer kept from earlier would promise the trial again.
     */
    private suspend fun details(): ProductDetails = lock.withLock {
        connect()
        val params = QueryProductDetailsParams.newBuilder().setProductList(listOf(
            QueryProductDetailsParams.Product.newBuilder().setProductId(PRODUCT_ID).setProductType(BillingClient.ProductType.SUBS).build())).build()
        val answer = client.queryProductDetails(params)
        if (answer.billingResult.responseCode != BillingClient.BillingResponseCode.OK)
            throw BillingFailure(answer.billingResult.responseCode, answer.billingResult.debugMessage)
        answer.productDetailsList?.firstOrNull { it.productId == PRODUCT_ID } ?: throw BillingFailure(-1, "no product $PRODUCT_ID")
    }

    private fun ProductDetails.offers(period: PremiumPeriod) = subscriptionOfferDetails.orEmpty().filter { it.basePlanId == period.basePlanId }
    private fun ProductDetails.SubscriptionOfferDetails.isFreeTrial() = offerId != null && pricingPhases.pricingPhaseList.firstOrNull()?.priceAmountMicros == 0L
    private fun ProductDetails.basePlan(period: PremiumPeriod) = offers(period).firstOrNull { it.offerId == null } ?: throw BillingFailure(-1, "no base plan ${period.basePlanId}")
    private fun ProductDetails.trial(period: PremiumPeriod) = offers(period).firstOrNull { it.isFreeTrial() }

    override suspend fun offers(): PremiumOffers {
        val details = details()
        fun offer(period: PremiumPeriod): PremiumOffer {
            // The base plan's recurring price: its last phase.
            val phase = details.basePlan(period).pricingPhases.pricingPhaseList.last()
            val format = NumberFormat.getCurrencyInstance(Locale.getDefault()).apply {
                currency = Currency.getInstance(phase.priceCurrencyCode)
                minimumFractionDigits = 0
                maximumFractionDigits = 2
            }
            return PremiumOffer(period, BigDecimal(phase.priceAmountMicros).movePointLeft(6), details.trial(period) != null) { format.format(it) }
        }
        return PremiumOffers(month = offer(PremiumPeriod.Month), year = offer(PremiumPeriod.Year))
    }

    override suspend fun trialEligibility(): Boolean? = runCatching { details() }.getOrNull()?.let { details ->
        PremiumPeriod.entries.any { details.trial(it) != null }
    }

    override suspend fun purchase(period: PremiumPeriod, account: String?, activity: Activity?, deliver: PurchaseDelivery): PremiumPurchaseResult {
        requireNotNull(activity) { "A purchase needs the activity on screen." }
        val details = details()
        val offer = details.trial(period) ?: details.basePlan(period)
        val builder = BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(
            BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(details).setOfferToken(offer.offerToken).build()))
        account?.let(builder::setObfuscatedAccountId)
        // Switching between the yearly and the monthly plan replaces the running subscription.
        current()?.let { running ->
            builder.setSubscriptionUpdateParams(BillingFlowParams.SubscriptionUpdateParams.newBuilder()
                .setOldPurchaseToken(running.purchaseToken)
                .setSubscriptionReplacementMode(BillingFlowParams.SubscriptionUpdateParams.ReplacementMode.WITH_TIME_PRORATION).build())
        }
        val result = CompletableDeferred<Pair<PremiumPurchaseResult, String?>>()
        purchaseResult = result
        val launched = client.launchBillingFlow(activity, builder.build())
        val (outcome, token) = when (launched.responseCode) {
            BillingClient.BillingResponseCode.OK -> result.await()
            BillingClient.BillingResponseCode.USER_CANCELED -> { purchaseResult = null; return PremiumPurchaseResult.Cancelled }
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> { purchaseResult = null; PremiumPurchaseResult.Purchased to current()?.purchaseToken }
            else -> { purchaseResult = null; throw BillingFailure(launched.responseCode, launched.debugMessage) }
        }
        if (outcome != PremiumPurchaseResult.Purchased || token == null) return outcome
        return try {
            deliver(token)
            PremiumPurchaseResult.Purchased
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (isRefusal(e)) throw e
            // Google charged, the server has not got it yet: it is handed over again on the next start or restore.
            PremiumPurchaseResult.Pending
        }
    }

    /** The account's paid Premium purchases. */
    private suspend fun owned(): List<Purchase> {
        connect()
        val answer = client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build())
        return answer.purchasesList.filter { PRODUCT_ID in it.products && it.purchaseState == Purchase.PurchaseState.PURCHASED }
    }

    /** The account's running Premium purchase, if any. */
    private suspend fun current(): Purchase? = owned().firstOrNull()

    override fun onPurchasesUpdated(result: BillingResult, purchases: MutableList<Purchase>?) {
        val ours = purchases.orEmpty().filter { PRODUCT_ID in it.products }
        val paid = ours.firstOrNull { it.purchaseState == Purchase.PurchaseState.PURCHASED }
        // The purchase stays unacknowledged until the server has it; the server acknowledges it with Google.
        val waiting = purchaseResult ?: run {
            // Outside a purchase: a pending payment cleared while the app runs.
            if (result.responseCode == BillingClient.BillingResponseCode.OK) ours.filter { it.purchaseState == Purchase.PurchaseState.PURCHASED && !it.isAcknowledged }.forEach(::handOver)
            return
        }
        purchaseResult = null
        when (result.responseCode) {
            BillingClient.BillingResponseCode.OK -> waiting.complete(when {
                paid != null -> PremiumPurchaseResult.Purchased to paid.purchaseToken
                ours.any { it.purchaseState == Purchase.PurchaseState.PENDING } -> PremiumPurchaseResult.Pending to null
                else -> PremiumPurchaseResult.Cancelled to null
            })
            BillingClient.BillingResponseCode.USER_CANCELED -> waiting.complete(PremiumPurchaseResult.Cancelled to null)
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> waiting.complete(PremiumPurchaseResult.Purchased to paid?.purchaseToken)
            else -> waiting.completeExceptionally(BillingFailure(result.responseCode, result.debugMessage))
        }
    }

    /** Hands [purchase] to the listener in the background; a failure waits for the next start or restore. */
    private fun handOver(purchase: Purchase) {
        val (scope, deliver) = listener ?: return
        scope.launch {
            try { deliver(purchase.purchaseToken) } catch (e: CancellationException) { throw e } catch (_: Exception) {}
        }
    }

    override suspend fun restore(deliver: PurchaseDelivery) {
        owned().forEach { deliver(it.purchaseToken) }
    }

    override fun listen(scope: CoroutineScope?, deliver: PurchaseDelivery?) {
        listener = if (scope != null && deliver != null) scope to deliver else null
        scope ?: return
        // A purchase the server never got (the app closed, the network failed) is handed over at start, within Google's three days.
        scope.launch {
            val waiting = try { owned().filter { !it.isAcknowledged } } catch (e: CancellationException) { throw e } catch (_: Exception) { emptyList() }
            waiting.forEach(::handOver)
        }
    }
}
