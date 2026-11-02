package kz.masterapp.android.features.bookingsettings

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kz.masterapp.android.AppState
import kz.masterapp.android.shared.BookingSettingsStore
import kz.masterapp.android.shared.RequestCoordinator

/**
 * Booking settings: the three switches of the booking page. A switch sends its one field and the
 * value appears through the reload that follows. The publish confirmation stays in the screen.
 */
class BookingSettingsViewModel(private val store: BookingSettingsStore, private val requests: RequestCoordinator) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val enabled: Boolean get() = store.page?.enabled == true
    val autoConfirm: Boolean get() = store.page?.autoConfirm == true
    val clientsOnly: Boolean get() = store.page?.clientsOnly == true

    fun setEnabled(value: Boolean) = store.setEnabled(value)

    fun setAutoConfirm(value: Boolean) = store.setAutoConfirm(value)

    fun setClientsOnly(value: Boolean) = store.setClientsOnly(value)
}

// TODO(arch): module 8a - AppState still assembles the store and is the request coordinator.
@Composable fun bookingSettingsViewModel(state: AppState): BookingSettingsViewModel =
    viewModel(factory = viewModelFactory { initializer { BookingSettingsViewModel(state.bookingSettings, state) } })
