package kz.masterapp.android.features.bookingsettings

import kz.masterapp.android.BuildConfig
import kz.masterapp.core.*

/** Booking page and custom-service data in feature terms. Callers wrap saves in `RequestCoordinator`. */
interface BookingSettingsRepository {
    /** The booking page (null until the master has one) with the month's completed-visit count. */
    suspend fun page(): BookingPageView
    /** Changes the fields set in [setting]; the other fields keep their values. */
    suspend fun setPage(setting: PageSetting): BookingPage
    suspend fun customServices(): List<CustomService>
    suspend fun createCustomService(name: String): CustomService
    /** A service that is already gone (404) counts as deleted. */
    suspend fun deleteCustomService(id: String)
    /** The link clients open to book. */
    fun publicUrl(page: BookingPage): String
}

/** [bookingOrigin] is the public site that serves `/book/<slug>` (release: https://jazu.me); empty means the API host. */
class ApiBookingSettingsRepository(private val api: Api, private val bookingOrigin: String = BuildConfig.BOOKING_URL) : BookingSettingsRepository {
    override suspend fun page(): BookingPageView = api.bookingPageView()
    override suspend fun setPage(setting: PageSetting): BookingPage = api.setPage(setting)
    override suspend fun customServices(): List<CustomService> = api.customServices()
    override suspend fun createCustomService(name: String): CustomService = api.createCustomService(name)
    override suspend fun deleteCustomService(id: String) {
        try { api.deleteCustomService(id) } catch (e: ApiFailure) { if (e.status != 404) throw e }
    }
    override fun publicUrl(page: BookingPage): String =
        if (bookingOrigin.isEmpty()) api.bookingUrl(page) else bookingOrigin.trimEnd('/') + "/book/" + page.slug
}
