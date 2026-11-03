package kz.masterapp.android.shared

import org.junit.Assert.*
import org.junit.Test

/** The navigation rules of the tab bar and of the screens that open other screens. */
class AppRouterTest {
    private val router = AppRouter()

    private fun openMoreScreens() {
        router.tab = 4
        router.bookingSettingsScreen = true; router.historyScreen = true; router.groupsScreen = true; router.promotionsScreen = true
    }

    @Test fun selectingAnotherTabClosesTheMoreScreensAndReturnsToTheMainRoute() {
        openMoreScreens()
        router.route = "client"
        router.selectTab(2)
        assertEquals(2, router.tab)
        assertEquals("main", router.route)
        assertFalse(router.bookingSettingsScreen)
        assertFalse(router.historyScreen)
        assertFalse(router.groupsScreen)
        assertFalse(router.promotionsScreen)
    }

    @Test fun selectingMoreKeepsItsScreensButStillReturnsToTheMainRoute() {
        openMoreScreens()
        router.route = "client"
        router.selectTab(4)
        assertEquals("main", router.route)
        assertTrue(router.bookingSettingsScreen)
        assertTrue(router.historyScreen)
        assertTrue(router.groupsScreen)
        assertTrue(router.promotionsScreen)
    }

    @Test fun openingAClientSelectsItAndShowsTheCard() {
        router.openClient("c")
        assertEquals("c", router.selectedClient)
        assertEquals("client", router.route)
        router.closeClient()
        assertEquals("main", router.route)
        assertEquals("c", router.selectedClient)
    }

    @Test fun theGroupRuleOpensTheGroupSettingsInMore() {
        router.openGroupsFromClients()
        assertEquals(4, router.tab)
        assertTrue(router.groupsScreen)
    }

    @Test fun bookingSettingsOpenInMoreOnTheMainRoute() {
        router.route = "welcome"
        router.openBookingSettings()
        assertEquals(4, router.tab)
        assertEquals("main", router.route)
        assertTrue(router.bookingSettingsScreen)
    }

    @Test fun theBookingFormOpensAndClosesThroughTheRoute() {
        router.openBooking()
        assertEquals("booking", router.route)
        router.closeToMain()
        assertEquals("main", router.route)
    }
}
