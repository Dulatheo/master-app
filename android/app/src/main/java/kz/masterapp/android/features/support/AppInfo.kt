package kz.masterapp.android.features.support

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import kz.masterapp.android.BuildConfig

/** The installed app's version and the public site, for "Help & support" and the About row in More. */
object AppInfo {
    /** The version without the build-type suffix ("-debug", "-prod"). */
    val version: String get() = BuildConfig.VERSION_NAME.substringBefore('-')

    /** For example "Jazu 0.1.0 (1) · Android 14". Support messages end with it so a reply knows the app and system. */
    val supportLine: String get() = "Jazu $version (${BuildConfig.VERSION_CODE}) · Android ${Build.VERSION.RELEASE}"
}

/** jazu.me in the app's language: Kazakh at the root, Russian at /ru/, English (and any other language) at /en/. */
fun siteUrl(language: String): String = when (language) {
    "kk" -> "https://jazu.me/"
    "ru" -> "https://jazu.me/ru/"
    else -> "https://jazu.me/en/"
}

/** A part of a localized sentence: plain text, or a link to the jazu.me page named by [page] ("terms", "privacy"). */
data class NoticePart(val text: String, val page: String? = null)

/** Splits a sentence whose `[text](terms)` and `[text](privacy)` parts are links, as the iOS notice reads it. */
fun legalNoticeParts(text: String): List<NoticePart> {
    val parts = mutableListOf<NoticePart>()
    var last = 0
    Regex("""\[([^\]]+)\]\((terms|privacy)\)""").findAll(text).forEach { match ->
        if (match.range.first > last) parts += NoticePart(text.substring(last, match.range.first))
        parts += NoticePart(match.groupValues[1], match.groupValues[2])
        last = match.range.last + 1
    }
    if (last < text.length) parts += NoticePart(text.substring(last))
    return parts
}

/**
 * Opens [url] as a Custom Tab, the in-app browser page Chrome and most browsers offer, without the
 * androidx.browser library: the session extra is what marks the intent as a Custom Tab. A browser without
 * Custom Tabs opens the page normally. Returns false when no app can open it.
 */
fun openInAppBrowser(context: Context, url: String): Boolean {
    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
        putExtras(Bundle().apply { putBinder("android.support.customtabs.extra.SESSION", null) })
        putExtra("android.support.customtabs.extra.TOOLBAR_COLOR", 0xFFF2F6F4.toInt())
    }
    return try { context.startActivity(intent); true } catch (e: ActivityNotFoundException) { false }
}
