package kz.masterapp.android.shared

import kotlinx.coroutines.CoroutineScope

/**
 * The app-wide request rules every feature goes through: one save at a time with the UI held busy,
 * reads that wait for a save and can never undo it, responses from an earlier session dropped, and a
 * 401 signing the master out. Implemented by `AuthSession`.
 */
interface RequestCoordinator {
    /** True while a save runs and the UI is disabled. */
    val busy: Boolean
    /** Where a store launches its reads. */
    val scope: CoroutineScope
    /**
     * A screen read. Waits for a running save; a response made stale by a save, a newer read with the
     * same [key] or another session throws `CancellationException`.
     */
    suspend fun <T> read(key: String, request: suspend () -> T): T
    /** Runs one save without reloading afterwards. Ignored while another save runs. */
    fun save(action: suspend () -> Unit)
    /** Runs one save, then [onSuccess], then re-reads Home and the open screens. */
    fun write(action: suspend () -> Unit, onSuccess: () -> Unit = {})
    /**
     * Re-reads Home and every loaded screen. Only valid inside a [save]: a failure is thrown to the save,
     * unlike [write], which reports it as a soft "saved, but refresh failed" notice.
     */
    suspend fun reload()
    /** Shows a failed request in the shared error alert; a 401 signs out. */
    fun report(error: Throwable)
    /** Shows the plain-text notice alert for [key]. */
    fun showNotice(key: String)
    fun showBanner(key: String)
    /** A success banner whose text takes [args]. */
    fun showBanner(key: String, args: List<Any>)
    /** A success banner with a [subtitle], optionally [dark], whose tap runs [action]. */
    fun showBanner(key: String, subtitle: String?, dark: Boolean, action: (() -> Unit)?)
}
