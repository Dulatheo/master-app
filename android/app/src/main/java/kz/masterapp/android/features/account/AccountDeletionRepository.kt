package kz.masterapp.android.features.account

import kz.masterapp.core.*

/** Account deletion in feature terms: a code request and the confirmed delete. */
interface AccountDeletionRepository {
    /** Asks for the confirmation code. */
    suspend fun requestCode(): Challenge
    /** Deletes the account and clears the local token; the server has ended every session. */
    suspend fun delete(challengeId: String, code: String)
}

class ApiAccountDeletionRepository(private val api: Api) : AccountDeletionRepository {
    override suspend fun requestCode(): Challenge = api.accountDeletionCode()
    override suspend fun delete(challengeId: String, code: String) = api.deleteAccount(challengeId, code)
}
