package kz.masterapp.android.features.support

import kz.masterapp.core.Api
import kz.masterapp.core.SupportContacts

/** The "Help & support" contacts; the backend serves them so they change without a release. */
interface SupportRepository {
    suspend fun contacts(): SupportContacts
}

class ApiSupportRepository(private val api: Api) : SupportRepository {
    override suspend fun contacts(): SupportContacts = api.support()
}
