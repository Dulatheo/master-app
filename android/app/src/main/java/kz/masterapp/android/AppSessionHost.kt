package kz.masterapp.android

import kz.masterapp.android.features.notifications.PushCenter
import kz.masterapp.android.features.registration.RegistrationFlow
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.ProfileStore
import kz.masterapp.android.shared.SessionHost
import kz.masterapp.core.*

/** What the session reads from the navigation and tells it: Home answers open registration, a session end resets the screens. */
class AppSessionHost(
    private val router: AppRouter,
    private val registration: RegistrationFlow,
    private val profile: ProfileStore,
    private val push: PushCenter? = null,
) : SessionHost {
    override val tab: Int get() = router.tab
    override val route: String get() = router.route
    override val historyScreen: Boolean get() = router.historyScreen
    override val selectedClient: String? get() = router.selectedClient

    override fun sessionDidLoadHome(page: HomePage, previous: Workspace?) {
        val keepRegistrationDraft = previous?.master?.id == page.master.id &&
            previous?.master?.profileComplete == false && router.route == "profile"
        if (!page.master.profileComplete) {
            if (!keepRegistrationDraft) { profile.edit(page.master.profile); registration.step = 0 }
            router.route = "profile"
        }
    }

    override fun sessionDidEnd(loggedOut: Boolean) {
        profile.reset()
        router.reset(loggedOut)
        push?.sessionDidEnd()
    }
}
