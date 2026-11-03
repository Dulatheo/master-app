package kz.masterapp.android.support

import kz.masterapp.android.features.registration.ProfileRepository
import kz.masterapp.core.*

/** An in-memory profile repository that records its calls and can ask for a confirmation or fail. */
class FakeProfileRepository : ProfileRepository {
    /** The visits the preview says a save would move; non-empty makes the first save ask for the master's confirmation. */
    var affected = emptyList<AddressImpact>()
    var previewToken = "token"
    var failsPreview = false
    var failsSave = false
    val calls = mutableListOf<String>()
    /** The profiles that were saved, each with the confirmation token it was sent with. */
    val saved = mutableListOf<Pair<Profile, String?>>()
    /** Runs inside every call with its name, before the call answers. */
    var onCall: (String) -> Unit = {}

    override suspend fun preview(profile: Profile): AddressPreview {
        calls.add("preview")
        onCall("preview")
        if (failsPreview) throw ApiFailure(status = 500)
        return AddressPreview(previewToken, affected)
    }

    override suspend fun save(profile: Profile, confirmationToken: String?): ProfileResult {
        calls.add("save")
        onCall("save")
        if (failsSave) throw ApiFailure(status = 500)
        saved.add(profile to confirmationToken)
        return ProfileResult(profile, true)
    }
}
