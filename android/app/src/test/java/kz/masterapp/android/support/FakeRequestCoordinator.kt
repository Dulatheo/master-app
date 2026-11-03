package kz.masterapp.android.support

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kz.masterapp.android.shared.RequestCoordinator

/**
 * A coordinator for ViewModel tests: reads run at once on an unconfined scope, a write runs its
 * action and then its callback, and a failure is recorded. It does not model waiting for the busy
 * lock or the reload after a save; `ClientsBehaviorTest` pins those through the real coordinator.
 */
class FakeRequestCoordinator : RequestCoordinator {
    override var busy = false
    override val scope = CoroutineScope(Dispatchers.Unconfined)
    val banners = mutableListOf<String>()
    /** The arguments of the banners shown with [showBanner] taking them, in order. */
    val bannerArgs = mutableListOf<List<Any>>()
    val reported = mutableListOf<Throwable>()

    override suspend fun <T> read(key: String, request: suspend () -> T): T = request()

    override fun save(action: suspend () -> Unit) { execute(action) }

    override fun write(action: suspend () -> Unit, onSuccess: () -> Unit) {
        if (execute(action)) onSuccess()
    }

    /** How many times a save asked for the reload that follows it. */
    var reloads = 0
    /** Set to make the reload fail. */
    var reloadFails: Exception? = null
    val notices = mutableListOf<String>()

    override suspend fun reload() {
        reloads++
        reloadFails?.let { throw it }
    }

    override fun report(error: Throwable) { reported.add(error) }

    override fun showNotice(key: String) { notices.add(key) }

    override fun showBanner(key: String) { banners.add(key) }

    override fun showBanner(key: String, args: List<Any>) {
        banners.add(key)
        bannerArgs.add(args)
    }

    /** A banner shown with a subtitle, the dark flag or an action. */
    data class Shown(val key: String, val subtitle: String?, val dark: Boolean, val action: (() -> Unit)?)
    val shown = mutableListOf<Shown>()

    override fun showBanner(key: String, subtitle: String?, dark: Boolean, action: (() -> Unit)?) {
        banners.add(key)
        shown.add(Shown(key, subtitle, dark, action))
    }

    /** True when [action] finished; a cancelled one is dropped silently, a failed one is reported. */
    private fun execute(action: suspend () -> Unit): Boolean {
        if (busy) return false
        busy = true
        try {
            runBlocking { action() }
            return true
        } catch (e: CancellationException) {
            return false
        } catch (e: Exception) {
            reported.add(e)
            return false
        } finally {
            busy = false
        }
    }
}
