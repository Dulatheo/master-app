package kz.masterapp.android.features.subscription

import kotlinx.coroutines.runBlocking
import kz.masterapp.android.shared.BookingDraft
import kz.masterapp.android.shared.SubscriptionStore
import kz.masterapp.android.support.FakePremiumCatalog
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.android.support.FakeSubscriptionRepository
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Test

/** What Free locks (the same rules as iOS): the store's lock, a visit's discount, and the month's reminder count. */
class PremiumGateTest {
    private val repository = FakeSubscriptionRepository()
    private val store = SubscriptionStore(FakeRequestCoordinator(), repository, FakePremiumCatalog()) { "master-1" }
    private val running = SubscriptionPlan("premium", null, "2026-12-16T12:00:00Z", autoRenew = true, store = "google", productId = "premium.monthly")

    @Test fun onlyALoadedPlanWithoutPremiumLocks() = runBlocking {
        assertFalse("Before the plan loads nothing is locked: the server decides", store.isLocked)
        store.loadNow()
        assertTrue("Premium features open the paywall on Free", store.isLocked)
        repository.plan = running.copy(autoRenew = false)
        store.refresh()
        assertFalse("A cancelled plan keeps working until it ends", store.isLocked)
        repository.plan = running.copy(tier = "expired")
        store.refresh()
        assertTrue("An ended plan locks again", store.isLocked)
    }

    @Test fun freeBookingsTakeOnlyAOneOffDiscount() {
        val client = Client(name = "Айгерим", phone = "+77010000000", discount = ClientDiscount("percent", 10))
        val promotion = Promotion("p1", "Осень", "percent", 20, "2026-11-01", "2026-11-30")
        val draft = BookingDraft(client = client, services = listOf(Service(priceMinor = 1_000_000)))
        assertEquals("With Premium the best discount applies by itself", "promotion", draft.discountFor(client, listOf(promotion))?.source)
        assertNull("On Free neither the client's discount nor a promotion applies by itself", draft.discountFor(client, listOf(promotion), locked = true))
        val picked = draft.copy(discountChoice = VisitDiscount("personal", client.discount!!), discountTouched = true)
        assertNull("A client's discount picked before the plan ran out is dropped", picked.discountFor(client, listOf(promotion), locked = true))
        val custom = VisitDiscount("custom", ClientDiscount("amount", 100_000))
        assertEquals("A one-off discount stays free", custom, draft.copy(discountChoice = custom, discountTouched = true).discountFor(client, listOf(promotion), locked = true))
    }

    @Test fun thePlanCarriesTheMonthsReminders() {
        val plan = wireJson.decodeFromString<SubscriptionPlan>(
            """{"tier":"premium","startedAt":null,"expiresAt":"2026-12-16T10:00:00Z","autoRenew":true,"store":"apple","productId":null,"reminders":{"used":150,"limit":150}}""")
        assertEquals(ReminderUsage(150, 150), plan.reminders)
        assertTrue("The limit is reached at 150", plan.reminders!!.isFull)
        assertEquals(0.2f, ReminderUsage(30, 150).fraction, 0.0001f)
        assertNull("A server that does not count reminders still gives a plan",
            wireJson.decodeFromString<SubscriptionPlan>("""{"tier":"free","autoRenew":false}""").reminders)
    }
}
