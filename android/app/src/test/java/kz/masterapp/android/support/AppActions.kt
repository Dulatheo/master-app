package kz.masterapp.android.support

import android.net.Uri
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.features.registration.ProfileViewModel
import kz.masterapp.core.*

/**
 * What the screens do through their ViewModels, for tests that drive the real dependencies without
 * composing a screen. Each one makes the same calls as the screen that owns it.
 */

/** The ViewModel behind the profile pages, built the way `profileViewModel(dependencies)` builds it. */
fun AppDependencies.profileVm(): ProfileViewModel =
    ProfileViewModel(profileStore, registration, router, session, newAppointment) { session.workspace }

fun AppDependencies.openProfile(step: Int = 0) = profileVm().openProfile(step)

fun AppDependencies.saveProfile(confirmationToken: String? = null, stayInEditor: Boolean = false) = profileVm().save(confirmationToken, stayInEditor)

fun AppDependencies.saveServices(services: List<Service>, onSaved: () -> Unit = {}) = profileVm().saveServices(services, onSaved)

fun AppDependencies.importAvatar(uri: Uri) = profileVm().importAvatar(uri)

/** A new booking draft, then the form: the order every "add appointment" button uses. */
fun AppDependencies.openBooking(client: Client? = null, day: String = today().toString(), start: String? = null, services: List<Service> = emptyList()) {
    newAppointment.open(client, day, start, services)
    router.openBooking()
}
