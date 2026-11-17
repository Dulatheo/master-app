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
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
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

/**
 * The store side of Premium: prices, whether the free month is offered, purchase and restore. The server still
 * decides whether the master has Premium.
 */
interface PremiumCatalog {
    suspend fun offers(): PremiumOffers
    /** Whether this store account still gets the free month: false when no plan offers it, null when the store cannot say. */
    suspend fun trialEligibility(): Boolean?
    /** [account] ties the purchase to the master, so the server can match Google's reports to them. */
    suspend fun purchase(period: PremiumPeriod, account: String?, activity: Activity?): PremiumPurchaseResult
    /** Asks the store for the account's purchases again. */
    suspend fun restore()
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
    /** Built on first use, so an app start that never opens Premium does not bind to Google Play. */
    private val client by lazy {
        BillingClient.newBuilder(context)
            .setListener(this)
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .enableAutoServiceReconnection()
            .build()
    }
    private val lock = Mutex()
    @Volatile private var purchaseResult: CompletableDeferred<PremiumPurchaseResult>? = null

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

    override suspend fun purchase(period: PremiumPeriod, account: String?, activity: Activity?): PremiumPurchaseResult {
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
        val result = CompletableDeferred<PremiumPurchaseResult>()
        purchaseResult = result
        val launched = client.launchBillingFlow(activity, builder.build())
        when (launched.responseCode) {
            BillingClient.BillingResponseCode.OK -> {}
            BillingClient.BillingResponseCode.USER_CANCELED -> return PremiumPurchaseResult.Cancelled.also { purchaseResult = null }
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> return PremiumPurchaseResult.Purchased.also { purchaseResult = null }
            else -> { purchaseResult = null; throw BillingFailure(launched.responseCode, launched.debugMessage) }
        }
        return result.await()
    }

    /** The account's running Premium purchase, if any. */
    private suspend fun current(): Purchase? {
        connect()
        val answer = client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build())
        return answer.purchasesList.firstOrNull { PRODUCT_ID in it.products && it.purchaseState == Purchase.PurchaseState.PURCHASED }
    }

    override fun onPurchasesUpdated(result: BillingResult, purchases: MutableList<Purchase>?) {
        val waiting = purchaseResult ?: return
        purchaseResult = null
        val ours = purchases.orEmpty().filter { PRODUCT_ID in it.products }
        // The purchase stays unacknowledged until the server has it; the server acknowledges it with Google.
        when (result.responseCode) {
            BillingClient.BillingResponseCode.OK -> waiting.complete(when {
                ours.any { it.purchaseState == Purchase.PurchaseState.PURCHASED } -> PremiumPurchaseResult.Purchased
                ours.any { it.purchaseState == Purchase.PurchaseState.PENDING } -> PremiumPurchaseResult.Pending
                else -> PremiumPurchaseResult.Cancelled
            })
            BillingClient.BillingResponseCode.USER_CANCELED -> waiting.complete(PremiumPurchaseResult.Cancelled)
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> waiting.complete(PremiumPurchaseResult.Purchased)
            else -> waiting.completeExceptionally(BillingFailure(result.responseCode, result.debugMessage))
        }
    }

    override suspend fun restore() {
        current()
    }
}
