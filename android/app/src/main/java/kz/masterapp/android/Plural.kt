package kz.masterapp.android

import androidx.compose.runtime.Composable

/** Russian-style plural forms shared by Kazakh; English uses one / many. */
@Composable fun plural(prefix: String, value: Int): String {
    val form = if (LocalLanguage.current == "en") { if (value == 1) "One" else "Many" } else when {
        value % 100 in 11..14 -> "Many"
        value % 10 == 1 -> "One"
        value % 10 in 2..4 -> "Few"
        else -> "Many"
    }
    return s("plural.$prefix$form", value)
}
