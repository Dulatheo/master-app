package kz.masterapp.android.support

import kz.masterapp.android.features.bookingsettings.BookingSettingsRepository
import kz.masterapp.core.*

/** An in-memory booking-settings repository that records its calls, can fail, and can run a hook inside a call. */
class FakeBookingSettingsRepository : BookingSettingsRepository {
    var page: BookingPage? = BookingPage("slug")
    var monthDone = 5
    var services = emptyList<CustomService>()
    var fails = false
    val calls = mutableListOf<String>()
    val settings = mutableListOf<PageSetting>()
    /** Runs inside every call with its name, before the call answers; for example to sign out mid-request. */
    var onCall: (String) -> Unit = {}

    private fun enter(call: String) {
        calls.add(call)
        onCall(call)
        if (fails) throw ApiFailure(status = 500)
    }

    override suspend fun page(): BookingPageView {
        enter("page")
        return BookingPageView(page, monthDone)
    }

    override suspend fun setPage(setting: PageSetting): BookingPage {
        enter("setPage")
        settings.add(setting)
        return BookingPage("answer", enabled = true, autoConfirm = true, clientsOnly = true)
    }

    override suspend fun customServices(): List<CustomService> {
        enter("customServices")
        return services
    }

    override suspend fun createCustomService(name: String): CustomService {
        enter("create:$name")
        return CustomService("created", name)
    }

    override suspend fun deleteCustomService(id: String) { enter("delete:$id") }

    override fun publicUrl(page: BookingPage): String = "https://example.test/book/${page.slug}"
}
