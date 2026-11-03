package kz.masterapp.android.shared

import android.net.Uri
import kotlinx.coroutines.CompletableDeferred
import kz.masterapp.android.support.FakeProfileRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The profile store over fakes: the save with its preview, confirmation and reload, the editor policy that
 * outlives a confirmation, the reset counter, the catalog save and the avatar import. The same flows over
 * the real session are pinned in `ProfileBehaviorTest`. The cases run under Robolectric because of `Uri`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ProfileStoreTest {
    private val requests = FakeRequestCoordinator()
    private val repository = FakeProfileRepository()
    private var saved: Profile? = Profile(firstName = "Old")
    private val shown = mutableListOf<ApiFailure>()
    private var prepare: suspend (Uri) -> String = { "data" }
    private lateinit var store: ProfileStore
    private val uri = Uri.parse("content://photo")
    private val impact = AddressImpact(newId(), "c1", "Client", startAt(today().plusDays(1), 600))
    private val place = Workplace(city = "Алматы", address = "Абая 1")

    @Before fun setup() {
        store = ProfileStore(requests, repository, { saved },
            { transform -> saved = transform(Master("m", "+77000000001", false, saved!!)).profile },
            { prepare(it) }, { shown.add(it) })
        store.edit(saved!!)
    }

    private fun save(token: String? = null, stayInEditor: Boolean = false, onSaved: (ProfileSaved) -> Unit = {}) =
        store.save(token, stayInEditor, onSaved)

    @Test fun aSaveSendsThePreviewThenTheSaveAndCallsBackBeforeTheReload() {
        val order = mutableListOf<String>()
        save { order.add("saved:reloads=${requests.reloads}") }
        assertEquals(listOf("preview", "save"), repository.calls)
        assertEquals(listOf("saved:reloads=0"), order)
        assertEquals(1, requests.reloads)
    }

    @Test fun theSavedProfileReplacesTheMasterAndTheDraftAndTellsTheCallerWhatItWas() {
        val edited = Profile(firstName = "New")
        store.edit(edited)
        var done: ProfileSaved? = null
        save { done = it }
        assertEquals(edited, saved)
        assertEquals(edited, store.draft)
        assertEquals(Profile(firstName = "Old"), done!!.before)
        assertEquals(edited, done!!.saved)
    }

    @Test fun aPreviewWithAffectedVisitsStopsBeforeTheSaveAndTheReload() {
        repository.affected = listOf(impact)
        var called = false
        save { called = true }
        assertEquals(listOf("preview"), repository.calls)
        assertFalse(called)
        assertEquals(0, requests.reloads)
        assertEquals("token", store.pendingAddressChange!!.second.token)
        assertFalse(requests.busy)
    }

    @Test fun theConfirmationUsesTheRememberedEditorPolicy() {
        repository.affected = listOf(impact)
        save(stayInEditor = true)
        var done: ProfileSaved? = null
        // The confirming call arrives with the default arguments.
        save("token") { done = it }
        assertEquals("token", repository.saved.single().second)
        assertTrue(done!!.keepEditor)
        assertNull(store.pendingAddressChange)
        assertEquals(1, requests.reloads)
    }

    @Test fun thePolicyIsNotOverwrittenWhileAConfirmationIsPendingButIsAfterwards() {
        repository.affected = listOf(impact)
        save(stayInEditor = true)
        save("token", stayInEditor = false) { assertTrue(it.keepEditor) }
        repository.affected = emptyList()
        var done: ProfileSaved? = null
        save(stayInEditor = false) { done = it }
        assertFalse(done!!.keepEditor)
    }

    @Test fun aFailedConfirmedSaveInTheEditorRollsTheDraftBack() {
        repository.affected = listOf(impact)
        store.edit(Profile(firstName = "Edited"))
        save(stayInEditor = true)
        repository.failsSave = true
        save("token")
        assertEquals(saved, store.draft)
        assertNull(store.pendingAddressChange)
        assertEquals(1, requests.reported.size)
        assertEquals(0, requests.reloads)
    }

    @Test fun aFailedSaveThatLeavesTheEditorKeepsTheDraft() {
        val edited = Profile(firstName = "Edited")
        store.edit(edited)
        repository.failsSave = true
        save(stayInEditor = false)
        assertEquals(edited, store.draft)
        assertEquals(1, requests.reported.size)
    }

    @Test fun aSaveOvertakenByAResetIsCancelled() {
        var called = false
        repository.onCall = { if (it == "preview") store.reset() }
        save { called = true }
        assertEquals(listOf("preview"), repository.calls)
        assertFalse(called)
        assertEquals(0, requests.reloads)
        assertNull(store.pendingAddressChange)
        assertEquals(Profile(), store.draft)
        assertTrue(requests.reported.isEmpty())
    }

    @Test fun aSaveIsIgnoredWhileAnotherRuns() {
        requests.busy = true
        save()
        assertTrue(repository.calls.isEmpty())
    }

    @Test fun aReloadFailureIsThrownToTheSave() {
        requests.reloadFails = ApiFailure(status = 500)
        save()
        assertEquals(1, requests.reported.size)
        assertEquals(listOf("save"), repository.calls.drop(1))
    }

    @Test fun resetClearsTheDraftAndThePendingChange() {
        repository.affected = listOf(impact)
        save()
        store.reset()
        assertEquals(Profile(), store.draft)
        assertNull(store.pendingAddressChange)
    }

    @Test fun cancellingTheReviewIsIgnoredWhileBusyAndOtherwiseRestoresTheSavedProfile() {
        repository.affected = listOf(impact)
        store.edit(Profile(firstName = "Edited"))
        save()
        requests.busy = true
        store.discardAddressChange()
        assertNotNull(store.pendingAddressChange)
        requests.busy = false
        store.discardAddressChange()
        assertNull(store.pendingAddressChange)
        assertEquals(saved, store.draft)
    }

    // Catalog

    @Test fun theCatalogSaveSendsOnlyTheSaveAndReportsTheServicesItReplaced() {
        val before = listOf(Service(id = "a", name = "A"))
        saved = Profile(firstName = "Old", services = before)
        val services = before + Service(id = "b", name = "B")
        var replaced: List<Service>? = null
        store.saveServices(services) { replaced = it }
        assertEquals(listOf("save"), repository.calls)
        assertNull(repository.saved.single().second)
        assertEquals(services, repository.saved.single().first.services)
        assertEquals(before, replaced)
        assertEquals(services, saved!!.services)
        assertEquals(services, store.draft.services)
        assertEquals(0, requests.reloads)
    }

    @Test fun theCatalogSaveDoesNothingWithoutAProfile() {
        saved = null
        var called = false
        store.saveServices(listOf(Service(id = "a"))) { called = true }
        assertTrue(repository.calls.isEmpty())
        assertFalse(called)
    }

    // Photo

    @Test fun aPickedPhotoBecomesTheDraftsAvatar() {
        store.importAvatar(uri)
        assertEquals("data", store.draft.photos.avatar?.data)
        assertFalse(store.photoProcessing)
    }

    @Test fun aPhotoFailureIsShownOnceWithoutTheRequestRules() {
        prepare = { throw IllegalStateException("not an image") }
        val before = store.draft
        store.importAvatar(uri)
        assertEquals(1, shown.size)
        assertEquals("backend.photoInvalid", shown.single().key)
        assertTrue(requests.reported.isEmpty())
        assertFalse(store.photoProcessing)
        assertEquals(before, store.draft)
    }

    @Test fun aSecondImportIsIgnoredWhileOneRuns() {
        val gate = CompletableDeferred<String>()
        prepare = { gate.await() }
        store.importAvatar(uri)
        assertTrue(store.photoProcessing)
        prepare = { "second" }
        store.importAvatar(uri)
        gate.complete("first")
        assertEquals("first", store.draft.photos.avatar?.data)
        assertFalse(store.photoProcessing)
    }
}
