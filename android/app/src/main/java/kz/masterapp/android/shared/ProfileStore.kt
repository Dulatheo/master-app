package kz.masterapp.android.shared

import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kz.masterapp.android.features.registration.ProfileRepository
import kz.masterapp.core.*

/** What a profile save tells its caller: the profile before, the one the server accepted, and whether the editor stays open. */
class ProfileSaved(val before: Profile?, val saved: Profile, val keepEditor: Boolean)

/**
 * The profile draft the registration and the settings screens edit, the avatar import, the confirmation of
 * an address change, and the two saves (the whole profile, and the service catalog alone). [repository] is
 * null without an `Api`. [profileOf] is the master's saved profile from the session; [updateMaster] replaces
 * it with what the server accepted. [preparePhoto] decodes and shrinks a picked image; a failure is shown
 * with [showError] directly, because a photo is not a request and must not run the sign-out rules.
 */
class ProfileStore(
    private val requests: RequestCoordinator,
    private val repository: ProfileRepository?,
    private val profileOf: () -> Profile?,
    private val updateMaster: ((Master) -> Master) -> Unit,
    private val preparePhoto: suspend (Uri) -> String,
    private val showError: (ApiFailure) -> Unit,
) {
    /** The profile being edited: the registration form, or the open settings page. */
    var draft by mutableStateOf(Profile()); private set
    var photoProcessing by mutableStateOf(false); private set
    /** The saved draft and the preview of the visits it moves; set while the master reviews them. */
    var pendingAddressChange by mutableStateOf<Pair<Profile, AddressPreview>?>(null); internal set

    /**
     * Whether the save that raised the pending confirmation stays in the editor. Set from the caller only when
     * no confirmation is pending, so the confirming save, which arrives with default arguments, keeps it.
     * A sign-out does not reset it.
     */
    private var addressSaveStaysInEditor = false
    /** Bumped when the session ends; a save that started before it must not touch the state of the next one. */
    private var resetCount = 0

    private val connected: ProfileRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    /** Starts editing [profile] (the saved one, or the one a Home answer brought). */
    fun edit(profile: Profile) { draft = profile }

    fun update(change: (Profile) -> Profile) { draft = change(draft) }

    /** The review dialog's cancel: ignored while a save runs; the draft goes back to the saved profile. */
    fun discardAddressChange() {
        if (requests.busy) return
        pendingAddressChange = null
        draft = profileOf()!!
    }

    /** The session ended: the draft and a pending confirmation belong to no one. */
    fun reset() {
        resetCount++
        draft = Profile()
        pendingAddressChange = null
    }

    /** Decodes [uri] and makes it the draft's avatar. A second import is ignored while one runs. */
    fun importAvatar(uri: Uri) {
        // Returning from the system picker can overlap the ON_RESUME refresh.
        if (photoProcessing) return
        photoProcessing = true
        requests.scope.launch {
            try {
                val data = preparePhoto(uri)
                draft = draft.copy(photos = draft.photos.copy(avatar = Photo(data = data)))
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { showError(ApiFailure(key = "backend.photoInvalid")) }
            finally { photoProcessing = false }
        }
    }

    /**
     * Saves the draft (or the one under review): the preview, then the save with [confirmationToken], then the
     * reload. A preview that moves booked visits and has another token stops with [pendingAddressChange] set.
     * [onSaved] runs once the server accepted the profile, before the reload. Ignored while another save runs.
     */
    fun save(confirmationToken: String?, stayInEditor: Boolean, onSaved: (ProfileSaved) -> Unit) {
        if (requests.busy) return
        if (pendingAddressChange == null) addressSaveStaysInEditor = stayInEditor
        val started = resetCount
        requests.save {
            val keepEditor = addressSaveStaysInEditor
            val before = profileOf()
            try {
                val source = pendingAddressChange?.first ?: draft
                val preview = connected.preview(source)
                // A save that outlives its session must not leave a confirmation for the next account.
                if (started != resetCount) throw CancellationException()
                if (preview.affected.isNotEmpty() && confirmationToken != preview.token) {
                    pendingAddressChange = source to preview
                    return@save
                }
                val result = connected.save(source, confirmationToken)
                if (started != resetCount) throw CancellationException()
                updateMaster { it.copy(profile = result.profile, profileComplete = true) }
                draft = result.profile
                pendingAddressChange = null
                onSaved(ProfileSaved(before, result.profile, keepEditor))
                requests.reload()
            } catch (error: Exception) {
                if (keepEditor && started == resetCount) { draft = profileOf()!!; pendingAddressChange = null }
                throw error
            }
        }
    }

    /** Settings service changes persist at once. [onSaved] receives the services as they were before. */
    fun saveServices(services: List<Service>, onSaved: (List<Service>) -> Unit) = requests.save {
        val current = profileOf() ?: return@save
        val result = connected.save(current.copy(services = services), null)
        updateMaster { it.copy(profile = result.profile) }
        draft = result.profile
        onSaved(current.services)
    }
}
