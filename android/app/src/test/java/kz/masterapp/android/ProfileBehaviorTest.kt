package kz.masterapp.android

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kz.masterapp.android.support.importAvatar
import kz.masterapp.android.support.openProfile
import kz.masterapp.android.support.saveProfile
import kz.masterapp.android.support.saveServices
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Pins the profile save, the catalog save and the avatar import through the real `AppViewModel`, a mock
 * server and the real stores: the request order, the confirmation of an address change and the editor
 * policy that outlives it, the races with a sign-out, and a photo failure beside a 401.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ProfileBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private val profileStore get() = dependencies.profileStore
    @Volatile private var master = Master("master", "+77000000001", true)
    @Volatile private var person = Client(id = newId(), name = "Client", phone = "+77000000003")
    /** What the server answers to a profile save. */
    @Volatile private var savedProfile = Profile(firstName = "Saved")
    @Volatile private var addressAffectsVisits = true
    @Volatile private var failSave = false
    @Volatile private var failHome = false
    @Volatile private var holdPreview = false
    @Volatile private var holdHome = false
    @Volatile private var holdClients = false
    @Volatile private var expireClients = false
    private val heldPreview = CountDownLatch(1)
    private val releasePreview = CountDownLatch(1)
    private val heldHome = CountDownLatch(1)
    private val releaseHome = CountDownLatch(1)
    private val heldClients = CountDownLatch(1)
    private val releaseClients = CountDownLatch(1)
    /** "METHOD /path?query" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val key = "${request.method} ${request.path}"
                calls.add(key)
                val body = when {
                    key == "GET /v1/home" -> {
                        if (failHome) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        if (holdHome) { holdHome = false; heldHome.countDown(); check(releaseHome.await(10, TimeUnit.SECONDS)) }
                        wireJson.encodeToString(HomePage(master, day = today().toString()))
                    }
                    key == "GET /v1/marked-days" -> "{\"days\":[]}"
                    key == "GET /v1/booking-requests" -> "{\"items\":[]}"
                    key.startsWith("GET /v1/days/") -> wireJson.encodeToString(DayPage(key.substringAfterLast('/')))
                    key == "GET /v1/clients" -> {
                        val snapshot = wireJson.encodeToString(ClientListPage(listOf(ClientListItem(person.id, person.name, person.phone))))
                        if (holdClients) {
                            holdClients = false
                            heldClients.countDown()
                            check(releaseClients.await(10, TimeUnit.SECONDS))
                            if (expireClients) return MockResponse().setResponseCode(401).setBody("{\"message\":\"Expired\"}")
                        }
                        snapshot
                    }
                    key == "DELETE /v1/auth/session" -> "{\"ok\":true}"
                    key == "POST /v1/profile/preview" -> {
                        if (holdPreview) { holdPreview = false; heldPreview.countDown(); check(releasePreview.await(10, TimeUnit.SECONDS)) }
                        // Moving a workplace touches a booked visit, so the save waits for confirmation.
                        val affected = if (addressAffectsVisits) listOf(AddressImpact(newId(), person.id, person.name, startAt(today().plusDays(1), 600))) else emptyList()
                        wireJson.encodeToString(AddressPreview("token", affected))
                    }
                    key.startsWith("PUT /v1/profile") -> {
                        if (failSave) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        wireJson.encodeToString(ProfileResult(savedProfile, true))
                    }
                    else -> error("Unexpected request $key")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
    }

    @After fun teardown() { releasePreview.countDown(); releaseHome.countDown(); releaseClients.countDown(); store.clear(); server.shutdown() }

    private fun start() {
        val endpoint = server.url("/v1").toString()
        val sessions = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        app = AppViewModel(ApplicationProvider.getApplicationContext<Application>(), sessions, endpoint)
        store.put("app", app)
        // The refresh ends with the waiting list, which lands after the refresh is over.
        until { session.workspace != null && !session.refreshing && calls.contains("GET /v1/booking-requests") }
        calls.clear()
    }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${session.error?.message}; calls=$calls")
    }

    /** Lets anything that would be sent get sent, to show that nothing is. */
    private fun settle() = repeat(15) { shadowOf(Looper.getMainLooper()).idle(); Thread.sleep(10) }

    /** The requests of a save's reload end with the waiting list. */
    private fun untilReloaded() = until { !session.busy && calls.contains("GET /v1/booking-requests") }

    /** The calls without the day reads, which depend on what the screens loaded. */
    private fun saveCalls() = calls.filterNot { it.startsWith("GET /v1/days/") }

    private val reload = listOf("GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests")

    private val place = Workplace(city = "Алматы", address = "Абая 1")
    private val placeProfile = Profile(firstName = "Saved", workplaces = listOf(place), defaultWorkplaceId = place.id)

    /** A complete profile with a new workplace in the draft, saved from the workplaces page the way a workplace edit saves. */
    private fun editWorkplace() {
        dependencies.openProfile(2)
        profileStore.edit(profileStore.draft.copy(workplaces = listOf(place), defaultWorkplaceId = place.id))
        savedProfile = placeProfile
    }

    private fun notAnImage(): Uri = Uri.fromFile(File(ApplicationProvider.getApplicationContext<Application>().cacheDir, "not-an-image.txt").apply { writeText("not an image") })

    private fun image(name: String, color: Int): Uri {
        val file = File(ApplicationProvider.getApplicationContext<Application>().cacheDir, name)
        val bitmap = Bitmap.createBitmap(32, 32, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(color)
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
        bitmap.recycle()
        return Uri.fromFile(file)
    }

    // Request order

    @Test fun aFirstSaveSendsThePreviewThenTheSaveThenTheReloadAndOpensTheWelcomeScreen() {
        master = Master("master", "+77000000001", false)
        addressAffectsVisits = false
        start()
        Assert.assertEquals("profile", router.route)
        // From now on the server says the profile is complete.
        master = Master("master", "+77000000001", true)
        dependencies.saveProfile()
        untilReloaded()
        Assert.assertEquals(listOf("POST /v1/profile/preview", "PUT /v1/profile") + reload, saveCalls())
        Assert.assertEquals("welcome", router.route)
        Assert.assertNull(session.notice)
        Assert.assertNull(session.banner)
        Assert.assertEquals(true, session.workspace?.master?.profileComplete)
        Assert.assertEquals(savedProfile, profileStore.draft)
    }

    @Test fun anEditSavesTheNoticeAndLeavesTheEditorBeforeTheReload() {
        addressAffectsVisits = false
        start()
        dependencies.openProfile()
        dependencies.saveProfile()
        untilReloaded()
        Assert.assertEquals(listOf("POST /v1/profile/preview", "PUT /v1/profile") + reload, saveCalls())
        Assert.assertEquals("main", router.route)
        Assert.assertEquals("android.saved", session.notice)
        Assert.assertNull(session.banner)
    }

    @Test fun editingHoursShowsTheHoursBanner() {
        addressAffectsVisits = false
        start()
        dependencies.openProfile(3)
        dependencies.saveProfile()
        untilReloaded()
        Assert.assertEquals("banner.hoursUpdated", session.banner?.key)
        Assert.assertNull(session.notice)
    }

    @Test fun addingAWorkplaceShowsTheAddressBanner() {
        addressAffectsVisits = false
        start()
        editWorkplace()
        dependencies.saveProfile()
        untilReloaded()
        Assert.assertEquals("banner.addressAdded", session.banner?.key)
        Assert.assertNull(session.notice)
        Assert.assertEquals("main", router.route)
    }

    @Test fun aPreviewWithAffectedVisitsStopsWithAConfirmation() {
        start()
        dependencies.openProfile()
        dependencies.saveProfile()
        until { !session.busy && profileStore.pendingAddressChange != null }
        Assert.assertEquals(listOf("POST /v1/profile/preview"), calls)
        Assert.assertEquals("token", profileStore.pendingAddressChange!!.second.token)
    }

    @Test fun aConfirmedSaveSendsTheTokenAndThenReloads() {
        start()
        dependencies.openProfile()
        dependencies.saveProfile()
        until { !session.busy && profileStore.pendingAddressChange != null }
        dependencies.saveProfile(profileStore.pendingAddressChange!!.second.token)
        untilReloaded()
        Assert.assertEquals(listOf("POST /v1/profile/preview", "POST /v1/profile/preview", "PUT /v1/profile?confirmationToken=token") + reload, saveCalls())
        Assert.assertNull(profileStore.pendingAddressChange)
        Assert.assertEquals("main", router.route)
    }

    // The editor policy outlives the confirmation

    @Test fun aConfirmedWorkplaceEditStaysInTheEditorOnSuccess() {
        start()
        editWorkplace()
        dependencies.saveProfile(stayInEditor = true)
        until { !session.busy && profileStore.pendingAddressChange != null }
        Assert.assertEquals("profile", router.route)
        // The confirmation arrives with the default arguments.
        dependencies.saveProfile(profileStore.pendingAddressChange!!.second.token)
        untilReloaded()
        Assert.assertEquals(listOf("POST /v1/profile/preview", "POST /v1/profile/preview", "PUT /v1/profile?confirmationToken=token") + reload, saveCalls())
        Assert.assertEquals("profile", router.route)
        Assert.assertEquals("banner.addressAdded", session.banner?.key)
        Assert.assertNull(profileStore.pendingAddressChange)
    }

    @Test fun aConfirmedWorkplaceEditStaysInTheEditorOnFailure() {
        start()
        editWorkplace()
        dependencies.saveProfile(stayInEditor = true)
        until { !session.busy && profileStore.pendingAddressChange != null }
        failSave = true
        calls.clear()
        dependencies.saveProfile(profileStore.pendingAddressChange!!.second.token)
        until { !session.busy && session.error != null }
        Assert.assertEquals("profile", router.route)
        Assert.assertEquals(session.workspace!!.master.profile, profileStore.draft)
        Assert.assertNull(profileStore.pendingAddressChange)
        Assert.assertFalse("A failed save is not followed by a reload", calls.contains("GET /v1/home"))
    }

    @Test fun aConfirmedSaveThatDidNotAskToStayLeavesTheEditor() {
        start()
        editWorkplace()
        dependencies.saveProfile()
        until { !session.busy && profileStore.pendingAddressChange != null }
        dependencies.saveProfile(profileStore.pendingAddressChange!!.second.token)
        untilReloaded()
        Assert.assertEquals("main", router.route)
    }

    // Failures and the busy lock

    @Test fun aFailedReloadShowsTheErrorAndNotTheSoftNotice() {
        addressAffectsVisits = false
        start()
        dependencies.openProfile()
        failHome = true
        dependencies.saveProfile()
        until { !session.busy && session.error != null }
        Assert.assertEquals("android.saved", session.notice)
        Assert.assertNotEquals("backend.savedRefreshFailed", session.notice)
        Assert.assertEquals("main", router.route)
    }

    @Test fun aSaveWhileAnotherRunsSendsNothing() {
        start()
        dependencies.openProfile()
        holdPreview = true
        dependencies.saveProfile()
        until { heldPreview.count == 0L }
        dependencies.saveProfile()
        settle()
        Assert.assertEquals(listOf("POST /v1/profile/preview"), calls)
        releasePreview.countDown()
        until { !session.busy }
    }

    // Catalog

    @Test fun savingServicesSendsOnlyTheSaveAndShowsTheBannerBeforeTheCallback() {
        start()
        val service = Service(id = "s1", name = "Cut", minutes = 30, priceMinor = 100_000)
        savedProfile = Profile(services = listOf(service))
        var bannerWhenDone: String? = null
        dependencies.saveServices(listOf(service)) { bannerWhenDone = session.banner?.key }
        until { !session.busy && profileStore.draft.services.isNotEmpty() }
        Assert.assertEquals(listOf("PUT /v1/profile"), calls)
        Assert.assertEquals("banner.serviceAdded", bannerWhenDone)
        Assert.assertEquals(listOf(service), session.workspace!!.master.profile.services)
        Assert.assertEquals(listOf(service), profileStore.draft.services)
    }

    @Test fun savingServicesWithoutAWorkspaceDoesNothing() {
        start()
        session.logout()
        until { !session.busy && !session.signedIn }
        calls.clear()
        dependencies.saveServices(listOf(Service(id = "s1", name = "Cut")))
        settle()
        Assert.assertTrue(calls.isEmpty())
        Assert.assertNull(session.banner)
    }

    // Sign-out races

    @Test fun logoutDropsPendingAddressChange() {
        start()
        dependencies.openProfile()
        dependencies.saveProfile()
        until { !session.busy && profileStore.pendingAddressChange != null }
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertNull("The next account must not see or confirm this save", profileStore.pendingAddressChange)
    }

    @Test fun profileSaveInFlightWhenSessionEndsLeavesNoConfirmation() {
        start()
        dependencies.openProfile()
        holdPreview = true
        dependencies.saveProfile()
        until { heldPreview.count == 0L }
        // What any request answered with 401 does while the save waits.
        session.api!!.clearSession()
        session.fail(ApiFailure(401, "backend.sessionExpired"))
        Assert.assertFalse(session.signedIn)
        releasePreview.countDown()
        until { !session.busy }
        Assert.assertNull("A save from the ended session must not set a confirmation", profileStore.pendingAddressChange)
    }

    @Test fun reloadAfterProfileSaveCannotRepopulateEndedSession() {
        addressAffectsVisits = false
        start()
        dependencies.openProfile()
        holdHome = true
        dependencies.saveProfile()
        until { heldHome.count == 0L }
        // What any request answered with 401 does while the save's reload waits.
        session.api!!.clearSession()
        session.fail(ApiFailure(401, "backend.sessionExpired"))
        releaseHome.countDown()
        until { !session.busy }
        Assert.assertNull("A reload from the ended session must not bring its workspace back", session.workspace)
    }

    // Photo

    @Test fun aPhotoFailureShowsTheErrorAndChangesNothingElse() {
        start()
        dependencies.openProfile()
        val before = profileStore.draft
        dependencies.importAvatar(notAnImage())
        until { !profileStore.photoProcessing }
        Assert.assertEquals("backend.photoInvalid", session.error?.key)
        Assert.assertTrue(session.signedIn)
        Assert.assertNotNull(session.workspace)
        Assert.assertEquals(before.photos.avatar, profileStore.draft.photos.avatar)
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun aSecondImportIsIgnoredWhileOneRuns() {
        start()
        dependencies.openProfile()
        val first = image("first.jpg", android.graphics.Color.GREEN)
        val second = image("second.jpg", android.graphics.Color.RED)
        dependencies.importAvatar(first)
        Assert.assertTrue(profileStore.photoProcessing)
        dependencies.importAvatar(second)
        until { !profileStore.photoProcessing }
        val data = profileStore.draft.photos.avatar?.data
        Assert.assertNotNull(data)
        dependencies.importAvatar(second)
        until { !profileStore.photoProcessing }
        Assert.assertNotEquals("The second file must not have been imported the first time", data, profileStore.draft.photos.avatar?.data)
    }

    @Test fun aPhotoFailureWithA401InFlightDoesNotHideTheSignOut() {
        start()
        dependencies.clients.load()
        until { dependencies.clients.loaded }
        holdClients = true
        expireClients = true
        dependencies.clients.load()
        until { heldClients.count == 0L }
        // What Api does on its own when a request is answered with 401, ahead of the response reaching the store.
        session.api!!.clearSession()
        dependencies.importAvatar(notAnImage())
        until { !profileStore.photoProcessing }
        // The photo error is not a request failure: the session and its data are untouched.
        Assert.assertTrue(session.signedIn)
        Assert.assertNotNull(session.workspace)
        Assert.assertTrue(dependencies.clients.loaded)
        Assert.assertEquals("backend.photoInvalid", session.error?.key)
        releaseClients.countDown()
        until { !session.signedIn }
        Assert.assertNull(session.workspace)
        Assert.assertEquals("backend.sessionExpired", session.error?.key)
    }
}
