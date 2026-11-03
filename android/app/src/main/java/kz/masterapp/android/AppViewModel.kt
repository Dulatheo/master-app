package kz.masterapp.android

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kz.masterapp.android.shared.SecureSessions
import kz.masterapp.core.SessionStore

/**
 * The Activity's owner of [AppDependencies]. Its `viewModelScope` runs the session's coroutines on
 * `Main.immediate` and ends them with the Activity's ViewModel store.
 */
class AppViewModel @JvmOverloads constructor(
    app: Application,
    storage: SessionStore = SecureSessions(app),
    endpoint: String = BuildConfig.API_URL,
) : AndroidViewModel(app) {
    val dependencies = AppDependencies(app, storage, endpoint, viewModelScope)

    // After the dependencies exist, so the first Home answer finds the host.
    init { dependencies.start() }
}
