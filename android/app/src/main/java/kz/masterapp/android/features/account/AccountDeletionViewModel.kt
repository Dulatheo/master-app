package kz.masterapp.android.features.account

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.ApiFailure
import java.time.Instant

/**
 * "Delete account" in Profile: the warning, the code request and the confirmed delete. It feeds the shared
 * `VerificationCodeStep` with `DeleteAccount`. 400 and 429 are shown through the shared error alert and keep the
 * master signed in; a confirmed delete ends the session locally through [endSession]. [epochOf] changes whenever
 * the session's data is dropped, which closes a code step left over from an earlier session.
 */
class AccountDeletionViewModel(
    private val repository: AccountDeletionRepository?,
    private val requests: RequestCoordinator,
    private val phoneOf: () -> String?,
    private val epochOf: () -> Int,
    private val endSession: () -> Unit,
) : ViewModel() {
    var warning by mutableStateOf(false); private set
    /** The session epoch the code step was opened in; null while it is closed. */
    private var openedIn by mutableStateOf<Int?>(null)
    /** The latest challenge; a resend replaces it. */
    var challengeId by mutableStateOf<String?>(null); private set
    var retryAt by mutableStateOf(Instant.EPOCH); private set
    val busy: Boolean get() = requests.busy
    val phone: String get() = phoneOf().orEmpty()
    val codeStep: Boolean get() = openedIn != null && openedIn == epochOf()

    fun showWarning() { warning = true }

    fun dismissWarning() { warning = false }

    /** The warning's confirm: asks for a code, and opens the code step only when it is sent. */
    fun continueToCode() {
        warning = false
        requestCode()
    }

    /** The code step's resend: a new challenge replaces the old one. */
    fun requestCode() = requests.save {
        val api = repository ?: throw ApiFailure(key = "android.serverInvalid")
        val next = api.requestCode()
        challengeId = next.challengeId
        retryAt = Instant.now().plusSeconds(next.retryAfterSeconds.toLong())
        openedIn = epochOf()
    }

    fun confirm(code: String) = requests.save {
        val api = repository ?: throw ApiFailure(key = "android.serverInvalid")
        val id = challengeId ?: throw ApiFailure(key = "backend.requestCodeAgain")
        api.delete(id, code)
        close()
        endSession()
    }

    /** Leaves the code step without deleting. */
    fun close() {
        openedIn = null
        challengeId = null
    }
}

@Composable fun accountDeletionViewModel(dependencies: AppDependencies): AccountDeletionViewModel =
    viewModel(factory = viewModelFactory {
        initializer {
            AccountDeletionViewModel(dependencies.accountDeletionRepository, dependencies.session,
                { dependencies.session.workspace?.master?.phone }, { dependencies.session.epoch }, dependencies.session::endAfterAccountDeletion)
        }
    })
