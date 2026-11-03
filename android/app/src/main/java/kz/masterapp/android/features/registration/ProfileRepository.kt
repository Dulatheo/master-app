package kz.masterapp.android.features.registration

import kz.masterapp.core.*

/** The master's profile in feature terms. Callers wrap saves in `RequestCoordinator.save`. */
interface ProfileRepository {
    /** What saving [profile] would do to booked visits; a non-empty list needs the master's confirmation. */
    suspend fun preview(profile: Profile): AddressPreview
    /** Saves [profile]; [confirmationToken] is the token of the preview the master confirmed. */
    suspend fun save(profile: Profile, confirmationToken: String?): ProfileResult
}

class ApiProfileRepository(private val api: Api) : ProfileRepository {
    override suspend fun preview(profile: Profile): AddressPreview = api.previewProfile(profile)
    override suspend fun save(profile: Profile, confirmationToken: String?): ProfileResult = api.profile(profile, confirmationToken)
}
