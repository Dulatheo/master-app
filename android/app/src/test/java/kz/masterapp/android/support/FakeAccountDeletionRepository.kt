package kz.masterapp.android.support

import kz.masterapp.android.features.account.AccountDeletionRepository
import kz.masterapp.core.*

/** An in-memory account deletion repository that records its calls and can fail. */
class FakeAccountDeletionRepository : AccountDeletionRepository {
    var requestFails: ApiFailure? = null
    var deleteFails: ApiFailure? = null
    var requested = 0
    val deleted = mutableListOf<Pair<String, String>>()

    override suspend fun requestCode(): Challenge {
        requestFails?.let { throw it }
        requested++
        return Challenge("challenge-$requested", "2099-01-01T00:00:00Z", 60)
    }

    override suspend fun delete(challengeId: String, code: String) {
        deleteFails?.let { throw it }
        deleted.add(challengeId to code)
    }
}
