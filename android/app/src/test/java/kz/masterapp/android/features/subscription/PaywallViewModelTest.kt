package kz.masterapp.android.features.subscription

import kotlinx.coroutines.runBlocking
import kz.masterapp.android.format
import kz.masterapp.android.shared.SubscriptionStore
import kz.masterapp.android.support.FakePremiumCatalog
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.android.support.FakeSubscriptionRepository
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Test
import java.math.BigDecimal
import java.time.ZoneOffset
import java.time.ZonedDateTime

/** The paywall over a fake store and server: prices, the free month, and when the success screen may show. */
class PaywallViewModelTest {
    private val repository = FakeSubscriptionRepository()
    private val catalog = FakePremiumCatalog()
    private val requests = FakeRequestCoordinator()
    private val store = SubscriptionStore(requests, repository, catalog) { "master-1" }
    private val now = ZonedDateTime.of(2026, 11, 16, 12, 0, 0, 0, ZoneOffset.UTC)
    private fun viewModel(period: PremiumPeriod = PremiumPeriod.Year) = PaywallViewModel(store, period) { now }
    private val running = SubscriptionPlan("trial", "2026-11-16T12:00:00Z", "2026-12-16T12:00:00Z", autoRenew = true, store = "google", productId = "premium:yearly")
    /** Copy with its keys and arguments, so a test reads which text was chosen. */
    private val text: (String, Array<out Any>) -> String = { key, args -> if (args.isEmpty()) key else "$key(${args.joinToString()})" }

    @Test fun statusFollowsTheServersTierAndRenewal() {
        assertEquals(SubscriptionStatus.Free, SubscriptionPlan().status)
        assertEquals(SubscriptionStatus.Trial, running.status)
        assertEquals(SubscriptionStatus.Active, running.copy(tier = "premium").status)
        assertEquals(SubscriptionStatus.Canceled, running.copy(autoRenew = false).status)
        assertEquals(SubscriptionStatus.Expired, SubscriptionPlan("expired", expiresAt = "2026-10-01T00:00:00Z").status)
        assertTrue(SubscriptionStatus.Canceled.isRunning)
        assertTrue(SubscriptionStatus.Expired.isLocked)
        assertEquals(PremiumPeriod.Year, running.period)
        assertEquals(PremiumPeriod.Month, running.copy(productId = "me.jazu.app.premium.monthly").period)
        assertNull(running.copy(productId = "premium").period)
    }

    @Test fun yearlyPlanComparesWithTwelveMonths() = runBlocking {
        val offers = catalog.offers()
        assertEquals("35880 ₸", offers.twelveMonths)
        assertEquals("1992 ₸", offers.yearPerMonth)
        assertEquals(33, offers.yearSavingPercent)
        catalog.year = BigDecimal(40000)
        assertNull(catalog.offers().yearSavingPercent)
    }

    @Test fun loadReadsThePlanAndThePrices() = runBlocking {
        val vm = viewModel()
        assertEquals(PaywallViewModel.Phase.Loading, vm.phase)
        assertEquals("paywall.ctaLoading", vm.ctaKey)
        assertEquals("", vm.terms(text, "ru"))
        vm.load()
        assertEquals(PaywallViewModel.Phase.Ready, vm.phase)
        assertEquals(1, repository.reads)
        assertTrue(vm.offersTrial)
        assertEquals("paywall.ctaTrial", vm.ctaKey)
        assertEquals("paywall.leadNew", vm.leadKey)
        assertTrue(vm.terms(text, "ru").startsWith("paywall.termsTrial(16 декабря, paywall.perYear(23900 ₸))"))
    }

    @Test fun failedPricesBlockTheButton() = runBlocking {
        catalog.offersFail = true
        val vm = viewModel()
        vm.load()
        assertEquals(PaywallViewModel.Phase.Failed, vm.phase)
        assertFalse(vm.canBuy)
        assertEquals("paywall.ctaFailed", vm.ctaKey)
        assertNull(vm.purchase(null))
        assertTrue(catalog.purchases.isEmpty())
    }

    @Test fun noFreeMonthWhenTheStoreOffersNone() = runBlocking {
        catalog.freeTrial = false
        val vm = viewModel(PremiumPeriod.Month)
        vm.load()
        assertFalse(vm.offersTrial)
        assertEquals("paywall.ctaBuy", vm.ctaKey)
        assertEquals("paywall.termsPaid(paywall.perMonth(2990 ₸))", vm.terms(text, "ru"))
    }

    @Test fun anAccountThatUsedTheTrialIsNotPromisedIt() = runBlocking {
        catalog.eligible = false
        repository.plan = SubscriptionPlan("expired", expiresAt = "2026-10-01T00:00:00Z")
        val vm = viewModel()
        vm.load()
        assertFalse(vm.offersTrial)
        assertEquals("paywall.leadBack", vm.leadKey)
    }

    @Test fun successShowsOnlyOnceTheServerRunsThePlan() = runBlocking {
        catalog.onStore = { repository.plan = running }
        val vm = viewModel()
        vm.load()
        val outcome = vm.purchase(null)
        assertEquals(listOf(PremiumPeriod.Year to "master-1"), catalog.purchases)
        val success = (outcome as PaywallViewModel.Outcome.Purchased).success
        assertTrue(success.trial)
        assertEquals(PremiumPeriod.Year, success.period)
        assertEquals("23900 ₸", success.price)
        assertEquals(16, success.until.dayOfMonth)
        assertNull(vm.busy)
        assertEquals(listOf("token.yearly"), repository.reported)
    }

    @Test fun theServerDecidesWhatAPurchaseGrants() = runBlocking {
        val vm = viewModel()
        vm.load()
        // Another master's purchase: the server's reason, and the purchase is not reported as pending.
        repository.refusal = ApiFailure(409, "subscription.otherAccount")
        assertNull(vm.purchase(null))
        assertEquals("subscription.otherAccount", vm.errorKey)
        // The server out of reach: the purchase waits to be handed over again.
        vm.errorKey = null
        repository.refusal = ApiFailure(503)
        assertNull(vm.purchase(null))
        assertEquals("paywall.pending", vm.errorKey)
        // A lapsed session is not a refusal either.
        vm.errorKey = null
        repository.refusal = ApiFailure(401, "backend.sessionExpired")
        assertNull(vm.purchase(null))
        assertEquals("paywall.pending", vm.errorKey)
        assertEquals(listOf("token.yearly", "token.yearly", "token.yearly"), repository.reported)
    }

    @Test fun storePurchasesReachTheServerFromLoadUntilSignOut() = runBlocking {
        store.loadNow()
        val listener = catalog.listener!!
        repository.plan = running
        listener("token.cleared")
        assertEquals(listOf("token.cleared"), repository.reported)
        assertEquals(SubscriptionStatus.Trial, store.status)
        store.reset()
        assertNull(catalog.listener)
    }

    @Test fun aDeliveryAnsweredAfterSignOutShowsNothing() = runBlocking {
        store.loadNow()
        val listener = catalog.listener!!
        repository.plan = running
        repository.beforeGoogle = { store.reset() }
        listener("token.late")
        assertNull(store.plan)
        assertEquals("idle", store.phase)
    }

    @Test fun aReadThatStartedBeforeADeliveryKeepsTheDeliveredPlan() = runBlocking {
        store.loadNow()
        // The server answers the read with the plan before the purchase; the purchase is handed over meanwhile.
        repository.beforeRead = {
            repository.beforeRead = {}
            repository.plan = running
            catalog.listener!!("token.cleared")
            repository.plan = SubscriptionPlan()
        }
        store.loadNow()
        assertEquals(SubscriptionStatus.Trial, store.status)
    }

    @Test fun theFreeMonthIsNotPromisedAgainAfterItStarted() = runBlocking {
        // Google stops listing the trial offer once the account has taken it.
        catalog.onStore = { repository.plan = running; catalog.freeTrial = false }
        viewModel().apply { load(); purchase(null) }
        assertFalse(store.offersTrial)
        val reopened = viewModel()
        reopened.load()
        assertFalse(reopened.offersTrial)
        assertEquals("paywall.ctaBuy", reopened.ctaKey)
    }

    @Test fun eachOpeningReadsTheStoresCurrentOffers() = runBlocking {
        viewModel().load()
        assertTrue(store.offersTrial)
        catalog.freeTrial = false
        viewModel().load()
        assertFalse(store.offersTrial)
    }

    @Test fun aPurchaseTheServerHasNotSeenWaits() = runBlocking {
        val vm = viewModel()
        vm.load()
        assertNull(vm.purchase(null))
        assertEquals("paywall.pending", vm.errorKey)
    }

    @Test fun pendingCancelledAndFailedPurchases() = runBlocking {
        val vm = viewModel()
        vm.load()
        catalog.result = PremiumPurchaseResult.Pending
        assertNull(vm.purchase(null))
        assertEquals("paywall.pending", vm.errorKey)
        vm.errorKey = null
        catalog.result = PremiumPurchaseResult.Cancelled
        assertNull(vm.purchase(null))
        assertNull(vm.errorKey)
        catalog.purchaseFails = true
        assertNull(vm.purchase(null))
        assertEquals("paywall.failed", vm.errorKey)
    }

    @Test fun restoreClosesWhenPremiumIsBack() = runBlocking {
        val vm = viewModel()
        vm.load()
        assertEquals(PaywallViewModel.Outcome.Notice("paywall.nothingToRestore"), vm.restore())
        catalog.onStore = { repository.plan = running }
        catalog.owned = listOf("token.old")
        assertEquals(PaywallViewModel.Outcome.Done("paywall.restored"), vm.restore())
        assertEquals(listOf("token.old"), repository.reported)
        repository.refusal = ApiFailure(409, "subscription.otherAccount")
        assertNull(vm.restore())
        assertEquals("subscription.otherAccount", vm.errorKey)
        repository.refusal = null
        catalog.restoreFails = true
        assertNull(vm.restore())
        assertEquals("paywall.failed", vm.errorKey)
        assertEquals(4, catalog.restores)
    }

    @Test fun storeResetForgetsThePlan() = runBlocking {
        repository.plan = running
        store.loadNow()
        assertEquals(SubscriptionStatus.Trial, store.status)
        store.reset()
        assertNull(store.plan)
        assertEquals("idle", store.phase)
        assertNull(store.trialEligibility)
    }

    @Test fun storeKeepsThePlanWhenARefreshFails() = runBlocking {
        repository.plan = running
        store.loadNow()
        repository.fails = true
        store.loadNow()
        assertEquals(running, store.plan)
        store.reset()
        store.loadNow()
        assertEquals("failed", store.phase)
        // Until the store answers, only a master who never subscribed is offered the free month.
        assertTrue(requests.reported.isEmpty())
    }

    @Test fun copyFormatsPositionalArgumentsAndPercent() {
        assertEquals("−33%", format("−%d%%", arrayOf(33)))
        assertEquals("Сегодня — бесплатно. С 16 декабря — 23 900 ₸.", format("Сегодня — бесплатно. С %1\$@ — %2\$@.", arrayOf("16 декабря", "23 900 ₸")))
        assertEquals("b a", format("%2\$@ %1\$@", arrayOf("a", "b")))
        assertEquals("вместо ~~1 ₸~~", format("вместо ~~%@~~", arrayOf("1 ₸")))
        assertEquals("1 ₸", struck("вместо ~~1 ₸~~").spanStyles.single().let { "вместо ~~1 ₸~~".replace("~~", "").substring(it.start, it.end) })
    }
}

/** Where the paywall and the Subscription screen open and close. */
class SubscriptionRoutingTest {
    @Test fun viewSubscriptionClosesThePaywallOntoMore() {
        val router = kz.masterapp.android.shared.AppRouter()
        router.tab = 4; router.reportScreen = true
        router.openPaywall(opensReport = true)
        assertEquals(kz.masterapp.android.shared.PaywallRoute(PremiumPeriod.Year, opensReport = true), router.paywall)
        router.showSubscription()
        assertNull(router.paywall)
        assertTrue(router.subscriptionScreen)
        assertTrue(router.reportScreen)
        router.selectTab(0)
        assertFalse(router.subscriptionScreen)
        router.openPaywall(PremiumPeriod.Month)
        router.reset(loggedOut = false)
        assertNull(router.paywall)
    }
}
