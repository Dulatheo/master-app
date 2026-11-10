package kz.masterapp.android.features.account

import kz.masterapp.android.support.FakeAccountDeletionRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.ApiFailure
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

/** The deletion flow over fakes: the code step, the resend, the end of the session and the errors that keep it. */
class AccountDeletionViewModelTest {
    private val repository = FakeAccountDeletionRepository()
    private val requests = FakeRequestCoordinator()
    private var epoch = 0
    private var ended = 0
    private lateinit var vm: AccountDeletionViewModel

    @Before fun setup() {
        vm = AccountDeletionViewModel(repository, requests, { "+77000000001" }, { epoch }, { ended++ })
    }

    @Test fun theWarningOnlyAsksAndRequestsNothing() {
        vm.showWarning()
        assertTrue(vm.warning)
        assertEquals(0, repository.requested)
        vm.dismissWarning()
        assertFalse(vm.warning)
        assertFalse(vm.codeStep)
    }

    @Test fun continuingRequestsACodeAndOpensTheCodeStep() {
        vm.showWarning()
        vm.continueToCode()
        assertFalse(vm.warning)
        assertTrue(vm.codeStep)
        assertEquals("challenge-1", vm.challengeId)
        assertEquals("+77000000001", vm.phone)
        assertTrue(vm.retryAt.isAfter(java.time.Instant.now()))
    }

    @Test fun aResendReplacesTheChallengeAndTheLatestOneIsConfirmed() {
        vm.continueToCode()
        vm.requestCode()
        assertEquals("challenge-2", vm.challengeId)
        vm.confirm("123456")
        assertEquals(listOf("challenge-2" to "123456"), repository.deleted)
    }

    @Test fun aConfirmedDeleteEndsTheSessionAndClosesTheStep() {
        vm.continueToCode()
        vm.confirm("123456")
        assertEquals(1, ended)
        assertFalse(vm.codeStep)
        assertTrue(requests.reported.isEmpty())
    }

    @Test fun aWrongCodeIsReportedAndKeepsTheMasterSignedInOnTheCodeStep() {
        vm.continueToCode()
        repository.deleteFails = ApiFailure(400, "account.deleteCodeInvalid")
        vm.confirm("000000")
        assertEquals(0, ended)
        assertTrue(vm.codeStep)
        assertEquals(400 to "account.deleteCodeInvalid", (requests.reported.single() as ApiFailure).let { it.status to it.key })
    }

    @Test fun aRateLimitedRequestIsReportedAndDoesNotOpenTheCodeStep() {
        repository.requestFails = ApiFailure(429, "account.deleteCodeRateLimited")
        vm.continueToCode()
        assertFalse(vm.codeStep)
        assertEquals(0, ended)
        assertEquals("account.deleteCodeRateLimited", (requests.reported.single() as ApiFailure).key)
    }

    @Test fun confirmingBeforeAnyChallengeAsksForANewCode() {
        vm.confirm("123456")
        assertEquals("backend.requestCodeAgain", (requests.reported.single() as ApiFailure).key)
        assertEquals(0, ended)
    }

    @Test fun backClosesTheStepWithoutDeleting() {
        vm.continueToCode()
        vm.close()
        assertFalse(vm.codeStep)
        assertTrue(repository.deleted.isEmpty())
    }

    @Test fun aCodeStepFromAnEarlierSessionIsClosed() {
        vm.continueToCode()
        epoch++
        assertFalse(vm.codeStep)
    }
}
