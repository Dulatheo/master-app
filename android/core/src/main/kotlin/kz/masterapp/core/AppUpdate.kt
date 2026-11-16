package kz.masterapp.core

import kotlinx.serialization.Serializable

@Serializable data class AppUpdateResponse(val update: AppUpdateOffer? = null)
@Serializable data class AppUpdateOffer(val mode: String, val targetVersion: String, val storeUrl: String, val texts: Map<String, AppUpdateCopy>)
@Serializable data class AppUpdateCopy(val title: String, val message: String, val update: String, val skip: String)

/**
 * The installed version as the server compares it: `major.minor.patch`. A build suffix ("1.0.0-prod") is dropped,
 * missing parts are `0` ("1.1" → "1.1.0") and parts after the third are ignored. iOS does the same.
 */
fun canonicalAppVersion(raw: String): String {
    val parts = raw.substringBefore('-').substringBefore('+').trim().split('.').filter { it.isNotEmpty() }.take(3)
    return (parts + List(3 - parts.size) { "0" }).joinToString(".")
}
