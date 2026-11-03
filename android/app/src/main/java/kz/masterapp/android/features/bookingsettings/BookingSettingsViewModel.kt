package kz.masterapp.android.features.bookingsettings

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.BookingSettingsStore
import kz.masterapp.android.shared.RequestCoordinator

/**
 * Booking settings: the three switches of the booking page, and the public link More, the "all set"
 * screen and the QR dialog share. A switch sends its one field and the value appears through the reload
 * that follows. The publish confirmation stays in the screen.
 */
class BookingSettingsViewModel(
    private val store: BookingSettingsStore,
    private val requests: RequestCoordinator,
    private val router: AppRouter,
) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val enabled: Boolean get() = store.page?.enabled == true
    val autoConfirm: Boolean get() = store.page?.autoConfirm == true
    val clientsOnly: Boolean get() = store.page?.clientsOnly == true
    /** The public booking link; null until the page is read. */
    val link: String? get() = store.link

    /** The page is read when More or the "all set" screen opens. */
    fun appear() { store.loadPage() }

    /**
     * The link to share. With the page off there is nothing to share: Booking settings open with a notice
     * that says to switch it on, and the result is null.
     */
    fun shareableLink(): String? {
        if (store.page?.enabled == true) return store.link
        router.openBookingSettings()
        requests.showNotice("android.enableBookingLink")
        return null
    }

    /** Opens the QR dialog, or Booking settings when the page is off. */
    fun openQr() { if (shareableLink() != null) router.showBookingQr = true }

    fun setEnabled(value: Boolean) = store.setEnabled(value)

    fun setAutoConfirm(value: Boolean) = store.setAutoConfirm(value)

    fun setClientsOnly(value: Boolean) = store.setClientsOnly(value)
}

@Composable fun bookingSettingsViewModel(dependencies: AppDependencies): BookingSettingsViewModel =
    viewModel(factory = viewModelFactory { initializer { BookingSettingsViewModel(dependencies.bookingSettings, dependencies.session, dependencies.router) } })
