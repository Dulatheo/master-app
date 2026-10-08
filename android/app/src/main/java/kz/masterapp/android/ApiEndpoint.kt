package kz.masterapp.android

import android.os.Build
import java.net.URI

internal fun isAndroidEmulator(): Boolean =
    Build.HARDWARE in setOf("goldfish", "ranchu") ||
        Build.PRODUCT.startsWith("sdk_gphone") || Build.PRODUCT.startsWith("sdk_phone") ||
        Build.MODEL.startsWith("Android SDK built for")

/** The standard Android emulator reaches the host loopback through 10.0.2.2. */
internal fun apiEndpoint(configured: String, debug: Boolean, emulator: Boolean): String {
    if (!debug || !emulator) return configured
    val uri = runCatching { URI(configured) }.getOrNull() ?: return configured
    val host = uri.host?.lowercase() ?: return configured
    val ip = host.split('.').mapNotNull { it.toIntOrNull() }
    val privateIp = ip.size == 4 && ip.all { it in 0..255 } &&
        (ip[0] == 10 || ip[0] == 127 || (ip[0] == 192 && ip[1] == 168) || (ip[0] == 172 && ip[1] in 16..31))
    val local = host == "localhost" || host.endsWith(".local") || host == "[::1]" || privateIp
    if (uri.scheme != "http" || !local || uri.userInfo != null || uri.query != null || uri.fragment != null) return configured
    return URI("http", null, "10.0.2.2", uri.port, uri.path, null, null).toString()
}
