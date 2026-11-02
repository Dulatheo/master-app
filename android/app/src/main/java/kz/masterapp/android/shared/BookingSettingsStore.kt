package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kz.masterapp.android.features.bookingsettings.BookingSettingsRepository
import kz.masterapp.core.*

/**
 * The master's booking page and custom services, shared by Booking settings, More (link, QR, share),
 * Notifications (auto-confirm), the "All set" screen and the service picker. [repository] is null
 * without an `Api`. [monthDone] receives the month's completed-visit count that comes with the page.
 */
// TODO(arch): module 6 - [monthDone] reaches back into AppState until the bookings store owns it.
class BookingSettingsStore(
    private val requests: RequestCoordinator,
    private val repository: BookingSettingsRepository?,
    private val monthDone: (Int) -> Unit,
) {
    /** Null until the first page answer. */
    var page by mutableStateOf<BookingPage?>(null); private set
    var customServices by mutableStateOf<List<CustomService>>(emptyList()); private set
    /** True once the page has been read; a save's reload re-reads it only then. */
    var pageLoaded = false; private set
    var servicesLoaded = false; private set
    /** Bumped by every sign-out; a custom-service save that started before it must not change the list. */
    private var resetCount = 0

    /** The public booking link, null without a page. */
    val link: String? get() = page?.let { repository?.publicUrl(it) }

    private val connected: BookingSettingsRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    // Reads

    fun loadPage(): Job? {
        val repo = repository ?: return null
        return requests.scope.launch {
            try { applyPage(requests.read("booking-page") { repo.page() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
        }
    }

    fun loadCustomServices(): Job? {
        val repo = repository ?: return null
        return requests.scope.launch {
            try { applyServices(requests.read("custom-services") { repo.customServices() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
        }
    }

    /** The page read by a save that is running, straight from the server. */
    suspend fun pageDuringSave(): BookingPageView = connected.page()

    /** The custom services read by a save that is running, straight from the server. */
    suspend fun customServicesDuringSave(): List<CustomService> = connected.customServices()

    // Saves

    /** Each switch sends one field; the new value appears through the reload that follows. */
    fun setEnabled(value: Boolean) = requests.write({ connected.setPage(PageSetting(enabled = value)) })

    fun setAutoConfirm(value: Boolean) = requests.write({ connected.setPage(PageSetting(autoConfirm = value)) })

    fun setClientsOnly(value: Boolean) = requests.write({ connected.setPage(PageSetting(clientsOnly = value)) })

    /**
     * Saves a custom service right away, without a reload. If a sign-out happened while the request
     * was running, the service is not inserted, but [onAdded] still runs (it only touches the caller's
     * local state). This differs from `ClientsStore`, which cancels and so skips its callback.
     */
    fun addCustomService(name: String, onAdded: (CustomService) -> Unit = {}) = requests.save {
        val repo = connected
        val epoch = resetCount
        val created = repo.createCustomService(name.trim())
        if (epoch == resetCount) customServices = customServices.filterNot { it.id == created.id } + created
        onAdded(created)
    }

    /** A 404 counts as deleted; after a sign-out the list is left alone. */
    fun deleteCustomService(id: String) = requests.save {
        val repo = connected
        val epoch = resetCount
        repo.deleteCustomService(id)
        if (epoch == resetCount) customServices = customServices.filterNot { it.id == id }
    }

    // Updates from the session

    fun applyPage(view: BookingPageView) {
        page = view.bookingPage
        monthDone(view.monthDone)
        pageLoaded = true
    }

    fun applyServices(items: List<CustomService>) {
        customServices = items
        servicesLoaded = true
    }

    /** Sign-out: nothing of this master stays, and the next account re-reads on its first load. */
    fun reset() {
        resetCount++
        page = null
        customServices = emptyList()
        pageLoaded = false
        servicesLoaded = false
    }
}
