package kz.masterapp.core

import kotlinx.serialization.json.*
import okhttp3.HttpUrl

/** Only used by an explicitly enabled debug sink. Never dump headers or raw non-JSON bodies. */
internal object HttpDebugLog {
    private val hidden = setOf("code", "otp", "password", "secret", "authorization", "cookie", "setcookie", "apikey", "phone", "clientphone", "email", "data")
    private fun redact(value: JsonElement): JsonElement = when (value) {
        is JsonObject -> JsonObject(value.mapValues { (key, item) ->
            val normalized = key.lowercase().filter { it.isLetterOrDigit() }
            if (normalized in hidden || normalized.contains("token") || normalized.contains("secret") || normalized.contains("password")) JsonPrimitive("[hidden]") else redact(item)
        })
        is JsonArray -> JsonArray(value.map(::redact))
        else -> value
    }
    fun body(bytes: ByteArray?): String {
        if (bytes == null || bytes.isEmpty()) return "<empty>"
        if (bytes.size > 1_048_576) return "<body omitted: ${bytes.size} bytes>"
        val safe = runCatching {
            val json = Json { prettyPrint = true }
            val parsed = json.parseToJsonElement(bytes.decodeToString())
            require(parsed is JsonObject || parsed is JsonArray)
            json.encodeToString(JsonElement.serializer(), redact(parsed))
        }.getOrElse { return "<non-JSON body: ${bytes.size} bytes>" }
        return if (safe.length > 16_000) safe.take(16_000) + "\n<truncated>" else safe
    }
    fun url(url: HttpUrl): String = url.newBuilder().apply {
        for (name in url.queryParameterNames) if (name !in setOf("day", "minutes", "services")) setQueryParameter(name, "[hidden]")
    }.build().toString()
}
