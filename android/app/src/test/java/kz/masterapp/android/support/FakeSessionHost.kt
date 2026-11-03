package kz.masterapp.android.support

import kz.masterapp.android.shared.SessionHost
import kz.masterapp.core.HomePage
import kz.masterapp.core.Workspace

/** A host for `AuthSession` tests: the navigation is plain fields, and every callback is recorded. */
class FakeSessionHost : SessionHost {
    override var tab = 0
    override var route = "main"
    override var historyScreen = false
    override var selectedClient: String? = null
    /** The pages the session applied, each with the workspace it replaced. */
    val loaded = mutableListOf<Pair<HomePage, Workspace?>>()
    /** The `loggedOut` flag of every end of the session, in order. */
    val ended = mutableListOf<Boolean>()

    override fun sessionDidLoadHome(page: HomePage, previous: Workspace?) { loaded.add(page to previous) }

    override fun sessionDidEnd(loggedOut: Boolean) { ended.add(loggedOut) }
}
