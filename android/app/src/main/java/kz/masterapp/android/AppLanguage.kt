package kz.masterapp.android

import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** The UI language, "ru" until the master picks one, kept in the app's "preferences" file. */
class AppLanguage(private val prefs: SharedPreferences) {
    var current by mutableStateOf(prefs.getString("language", "ru")!!); private set

    fun choose(value: String) { current = value; prefs.edit().putString("language", value).apply() }
}
