package kz.masterapp.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kz.masterapp.android.features.registration.RegistrationFlow
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.ProfileStore
import kz.masterapp.android.support.FakeProfileRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * What the session's host does with a Home answer and with the end of a session, over the real router,
 * flow and profile store. The same rules end to end are in `SessionBehaviorTest` and `ProfileBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AppSessionHostTest {
    private val router = AppRouter()
    private lateinit var flow: RegistrationFlow
    private lateinit var profile: ProfileStore
    private lateinit var host: AppSessionHost
    private val registered = Profile(firstName = "Aigerim")

    @Before fun setup() {
        flow = RegistrationFlow(ApplicationProvider.getApplicationContext<android.app.Application>().getSharedPreferences("preferences", Context.MODE_PRIVATE))
        profile = ProfileStore(FakeRequestCoordinator(), FakeProfileRepository(), { null }, { }, { "" }, { })
        host = AppSessionHost(router, flow, profile)
    }

    private fun page(id: String = "m", complete: Boolean, profile: Profile = Profile()) =
        HomePage(Master(id, "+77000000001", complete, profile), day = today().toString())

    private fun workspace(id: String = "m", complete: Boolean) = Workspace(Master(id, "+77000000001", complete))

    @Test fun theHostReadsTheRoutersNavigation() {
        router.tab = 2; router.route = "client"; router.historyScreen = true; router.selectedClient = "c"
        assertEquals(2, host.tab)
        assertEquals("client", host.route)
        assertTrue(host.historyScreen)
        assertEquals("c", host.selectedClient)
    }

    @Test fun aCompleteProfileChangesNothing() {
        profile.edit(registered)
        flow.step = 2
        host.sessionDidLoadHome(page(complete = true), workspace(complete = true))
        assertEquals("main", router.route)
        assertEquals(registered, profile.draft)
        assertEquals(2, flow.step)
    }

    @Test fun anIncompleteProfileOpensRegistrationAtTheFirstStepWithTheServersProfile() {
        flow.step = 2
        host.sessionDidLoadHome(page(complete = false, profile = registered), null)
        assertEquals("profile", router.route)
        assertEquals(registered, profile.draft)
        assertEquals(0, flow.step)
    }

    @Test fun theDraftIsKeptWhenTheSameIncompleteMasterIsAlreadyRegistering() {
        profile.edit(Profile(firstName = "Typing"))
        flow.step = 2
        router.route = "profile"
        host.sessionDidLoadHome(page(complete = false, profile = registered), workspace(complete = false))
        assertEquals("profile", router.route)
        assertEquals(Profile(firstName = "Typing"), profile.draft)
        assertEquals(2, flow.step)
    }

    @Test fun theDraftIsReplacedForAnotherMasterOrWhenNotOnTheProfileRoute() {
        profile.edit(Profile(firstName = "Typing"))
        flow.step = 2
        router.route = "profile"
        host.sessionDidLoadHome(page(id = "other", complete = false, profile = registered), workspace(complete = false))
        assertEquals(registered, profile.draft)
        assertEquals(0, flow.step)
        profile.edit(Profile(firstName = "Typing"))
        flow.step = 2
        router.route = "main"
        host.sessionDidLoadHome(page(complete = false, profile = registered), workspace(complete = false))
        assertEquals(registered, profile.draft)
        assertEquals("profile", router.route)
    }

    private fun openScreens() {
        router.tab = 4; router.historyScreen = true; router.showBookingQr = true; router.bookingSettingsScreen = true
        router.selectedClient = "c"; router.groupsScreen = true; router.promotionsScreen = true; router.route = "client"
        profile.edit(registered)
        flow.step = 3
    }

    @Test fun aSuccessfulSignOutClosesEveryScreenAndClearsTheDraft() {
        openScreens()
        host.sessionDidEnd(loggedOut = true)
        assertEquals("main", router.route)
        assertEquals(0, router.tab)
        assertNull(router.selectedClient)
        assertFalse(router.historyScreen)
        assertFalse(router.showBookingQr)
        assertFalse(router.bookingSettingsScreen)
        assertFalse(router.groupsScreen)
        assertFalse(router.promotionsScreen)
        assertEquals(Profile(), profile.draft)
        assertNull(profile.pendingAddressChange)
        assertEquals("The registration step is not reset", 3, flow.step)
    }

    @Test fun anExpiredSessionClosesOnlyGroupsAndPromotionsAndClearsTheDraft() {
        openScreens()
        host.sessionDidEnd(loggedOut = false)
        assertEquals("main", router.route)
        assertFalse(router.groupsScreen)
        assertFalse(router.promotionsScreen)
        assertEquals(Profile(), profile.draft)
        assertEquals(4, router.tab)
        assertEquals("c", router.selectedClient)
        assertTrue(router.historyScreen)
        assertTrue(router.showBookingQr)
        assertTrue(router.bookingSettingsScreen)
        assertEquals(3, flow.step)
    }
}
