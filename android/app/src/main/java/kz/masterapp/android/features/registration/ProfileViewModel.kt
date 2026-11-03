package kz.masterapp.android.features.registration

import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.listChangeKey
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.ProfileStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.*

/**
 * The profile pages: registration and the settings sections (services, workplaces, hours), the address
 * review, the "all set" screen and the profile rows in More. The draft, the saves and the editor policy are
 * in [ProfileStore]; this decides the banner and where to go after a save. [workspaceOf] is the master's
 * workspace from the session.
 */
class ProfileViewModel(
    private val store: ProfileStore,
    private val flow: RegistrationFlow,
    private val router: AppRouter,
    private val requests: RequestCoordinator,
    private val newAppointment: NewAppointmentStore,
    private val workspaceOf: () -> Workspace?,
) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val draft: Profile get() = store.draft
    val photoProcessing: Boolean get() = store.photoProcessing
    /** The draft under review and the preview of the visits it moves; null when nothing waits for confirmation. */
    val pendingAddressChange: Pair<Profile, AddressPreview>? get() = store.pendingAddressChange
    var step: Int
        get() = flow.step
        set(value) { flow.step = value }
    /** The saved profile; null before the first Home answer. */
    val saved: Profile? get() = workspaceOf()?.master?.profile
    /** The master's phone, shown read-only on the first page. */
    val phone: String? get() = workspaceOf()?.master?.phone
    /** The first save finishes registration; later ones are edits. */
    val registering: Boolean get() = workspaceOf()?.master?.profileComplete != true
    /** The master's first name for the "all set" screen. */
    val firstName: String get() = workspaceOf()?.master?.profile?.firstName?.trim().orEmpty()

    /** Opens the saved profile at [step] (0 profile, 1 services, 2 workplaces, 3 hours). */
    fun openProfile(step: Int = 0) {
        store.edit(workspaceOf()!!.master.profile)
        flow.step = step
        router.route = "profile"
    }

    fun update(change: (Profile) -> Profile) = store.update(change)

    fun set(profile: Profile) = store.edit(profile)

    fun importAvatar(uri: Uri) = store.importAvatar(uri)

    /** Leaves the profile pages and the "all set" screen for the main screen, without saving. */
    fun leave() = router.closeToMain()

    /** The review dialog's cancel. */
    fun cancelAddressChange() = store.discardAddressChange()

    /**
     * Saves the draft. The confirming save passes only [confirmationToken]: whether the editor stays open is
     * what the save that raised the confirmation asked for, and the store remembers it.
     */
    fun save(confirmationToken: String? = null, stayInEditor: Boolean = false) {
        val finishesRegistration = workspaceOf()?.master?.profileComplete == false
        val editsHours = flow.step == 3
        store.save(confirmationToken, stayInEditor) { done ->
            val before = done.before
            val bannerKey = when {
                finishesRegistration || before == null -> null
                editsHours -> "banner.hoursUpdated"
                before.workplaces != done.saved.workplaces || before.defaultWorkplaceId != done.saved.defaultWorkplaceId ->
                    listChangeKey(before.workplaces.orEmpty(), done.saved.workplaces.orEmpty(), { it.id }, "address")
                else -> null
            }
            if (finishesRegistration) router.route = "welcome" else {
                if (!done.keepEditor) router.route = "main"
                if (bannerKey != null) requests.showBanner(bannerKey) else requests.showNotice("android.saved")
            }
        }
    }

    /** Settings service changes persist at once; [onSaved] runs after the banner. */
    fun saveServices(services: List<Service>, onSaved: () -> Unit = {}) =
        store.saveServices(services) { before ->
            requests.showBanner(listChangeKey(before, services, { it.id }, "service"))
            onSaved()
        }

    /** "Add appointment" on the "all set" screen: a fresh draft, then the form. */
    fun startFirstBooking() {
        newAppointment.open(null, today().toString(), null, emptyList())
        router.openBooking()
    }
}

@Composable fun profileViewModel(dependencies: AppDependencies): ProfileViewModel =
    viewModel(factory = viewModelFactory {
        initializer {
            ProfileViewModel(dependencies.profileStore, dependencies.registration, dependencies.router, dependencies.session,
                dependencies.newAppointment) { dependencies.session.workspace }
        }
    })
