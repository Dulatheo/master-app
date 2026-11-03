package kz.masterapp.android.features.registration

import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * The one-time intro and the step of the profile pages (registration pages through four; settings open
 * one). [prefs] is the app's "preferences" file. A sign-out does not reset [step].
 */
class RegistrationFlow(private val prefs: SharedPreferences) {
    /** Intro slides run once per install, before the first phone entry. */
    var introSeen by mutableStateOf(prefs.getBoolean("introSeen", false)); private set
    var step by mutableIntStateOf(0)

    fun finishIntro() { introSeen = true; prefs.edit().putBoolean("introSeen", true).apply() }
}
