package kz.masterapp.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

val wireJson = Json { ignoreUnknownKeys = true; coerceInputValues = true; encodeDefaults = true; explicitNulls = false }
interface SessionStore {
    fun read(server: String): Session?
    fun write(server: String, session: Session?)
}
class MemorySessionStore : SessionStore {
    private val sessions = mutableMapOf<String, Session>()
    override fun read(server: String): Session? = sessions[server]
    override fun write(server: String, session: Session?) { if (session == null) sessions.remove(server) else sessions[server] = session }
}
class ApiFailure(val status: Int = 0, val key: String = "backend.requestFailed", val detail: String? = null) : IOException(detail ?: key)

fun validApiUrl(raw: String, debug: Boolean): String? {
    val url = raw.trim().toHttpUrlOrNull() ?: return null
    if (url.username.isNotEmpty() || url.password.isNotEmpty() || url.query != null || url.fragment != null) return null
    if (url.encodedPath.trimEnd('/') != "/v1") return null
    // Plain HTTP is accepted only for the loopback mock servers of debug unit tests;
    // the app's network security config forbids cleartext traffic on devices.
    val loopback = url.host == "localhost" || url.host == "127.0.0.1"
    if (!url.isHttps && !(debug && loopback)) return null
    return url.toString().trimEnd('/')
}

class Api(rawUrl: String, debug: Boolean, private val store: SessionStore, private val http: OkHttpClient = OkHttpClient.Builder()
    .connectTimeout(15, TimeUnit.SECONDS).readTimeout(25, TimeUnit.SECONDS).callTimeout(30, TimeUnit.SECONDS)
    .followRedirects(false).followSslRedirects(false).build(), debugLog: ((String) -> Unit)? = null) {
    private val trafficLog = if (debug) debugLog else null
    private fun log(message: () -> String) { trafficLog?.let { sink -> runCatching { sink(message()) } } }
    val baseUrl = validApiUrl(rawUrl, debug) ?: throw ApiFailure(key = "android.serverInvalid")
    // No local expiry check: the server moves a session's end forward on every request, so the stored
    // expiresAt is only the end as of sign-in. A session that really ended answers 401, which signs out.
    var session: Session? = store.read(baseUrl)
        private set
    // Retain one request ID per logical payload after ambiguous transport failures.
    private val pending = mutableMapOf<String, String>()
    fun clearSession() { store.write(baseUrl, null); session = null; pending.clear() }
    fun bookingUrl(page: BookingPage): String = baseUrl.removeSuffix("/v1") + "/book/" + page.slug
    private suspend fun bytes(method: String, route: String, body: String? = null, authenticated: Boolean = true): ByteArray = withContext(Dispatchers.IO) {
        val request = Request.Builder().url("$baseUrl/$route").header("Accept", "application/json")
        if (authenticated) {
            val current = session ?: throw ApiFailure(401, "backend.sessionExpired")
            request.header("Authorization", "Bearer ${current.token}")
        }
        request.method(method, body?.toRequestBody("application/json; charset=utf-8".toMediaType())
            ?: if (method in listOf("POST", "PUT")) "{}".toRequestBody("application/json".toMediaType()) else null)
        val built = request.build()
        val trace = java.util.UUID.randomUUID().toString().take(8)
        val started = System.nanoTime()
        log { "[$trace] --> $method ${HttpDebugLog.url(built.url)}\n${HttpDebugLog.body((body ?: if (method in listOf("POST", "PUT")) "{}" else null)?.toByteArray())}" }
        try {
            http.newCall(built).execute().use { response ->
                val data = response.body?.bytes() ?: throw ApiFailure(key = "backend.invalidResponse")
                log { "[$trace] <-- ${response.code} $method ${HttpDebugLog.url(built.url)} (${(System.nanoTime() - started) / 1_000_000} ms)\n${HttpDebugLog.body(data)}" }
                if (!response.isSuccessful) {
                    if (authenticated && response.code == 401) clearSession()
                    val payload = runCatching { wireJson.parseToJsonElement(data.decodeToString()).jsonObject }.getOrNull()
                    val detail = runCatching { payload?.get("message")?.jsonPrimitive?.content }.getOrNull()
                    // A localization key shows the error in the master's language instead of the server's text.
                    val key = runCatching { payload?.get("key")?.jsonPrimitive?.content }.getOrNull()
                    if (key != null && !(response.code == 401 && authenticated)) throw ApiFailure(response.code, key)
                    throw ApiFailure(response.code, if (response.code == 401 && authenticated) "backend.sessionExpired" else "backend.requestFailed", detail)
                }
                data
            }
        } catch (e: ApiFailure) { throw e } catch (e: IOException) {
            log { "[$trace] !! $method ${HttpDebugLog.url(built.url)} ${e.javaClass.simpleName} (${(System.nanoTime() - started) / 1_000_000} ms)" }
            throw ApiFailure(key = "backend.connection")
        }
    }
    private suspend inline fun <reified T> read(method: String, route: String, body: String? = null, authenticated: Boolean = true): T {
        val data = bytes(method, route, body, authenticated)
        return try { wireJson.decodeFromString<T>(data.decodeToString()) } catch (e: Exception) { throw ApiFailure(key = "backend.invalidResponse") }
    }
    suspend fun appConfig(version: String): AppUpdateResponse = read("GET", "app-config?platform=android&version=$version", authenticated = false)
    suspend fun requestCode(phone: String): Challenge = read("POST", "auth/request-code", wireJson.encodeToString(RequestCode(phone)), false)
    suspend fun verify(challenge: String, code: String): AuthResponse {
        val result: AuthResponse = read("POST", "auth/verify", wireJson.encodeToString(VerifyCode(challenge, code)), false)
        val next = Session(result.token, result.expiresAt, result.master.id)
        store.write(baseUrl, next)
        session = next
        return result
    }
    /** Public: the sign-in and registration screens show it before there is a session. */
    suspend fun support(): SupportContacts = read("GET", "support", authenticated = false)
    suspend fun logout() { read<OkResult>("DELETE", "auth/session"); clearSession() }
    /** Asks for the code that confirms deleting the account; a bad answer is a 429 or 400, never a 401. */
    suspend fun accountDeletionCode(): Challenge = read("POST", "account/deletion-code")
    /** Deletes the account. The server ends every session of the master, so there is no `DELETE auth/session`: the local session is only cleared. */
    suspend fun deleteAccount(challengeId: String, code: String) {
        read<OkResult>("POST", "account/delete", buildJsonObject { put("challengeId", challengeId); put("code", code) }.toString())
        clearSession()
    }
    suspend fun workspace(): Workspace = read("GET", "workspace")
    suspend fun home(): HomePage = read("GET", "home")
    suspend fun markedDays(): List<String> = read<MarkedDays>("GET", "marked-days").days
    suspend fun day(day: String): DayPage = read("GET", "days/$day")
    suspend fun clients(): List<Client> = clientList().items
    suspend fun clientList(): ClientList = read<ClientListPage>("GET", "clients").let { page -> ClientList(page.items.map { it.asClient() }, page.groups, page.counts) }
    /** Thresholds and counts; [preview] counts with unsaved values. */
    suspend fun clientGroups(preview: ClientGroupSettings? = null): ClientGroupsPage = read("GET", "client-groups" +
        (preview?.let { "?newDays=${it.newDays}&regularVisits=${it.regularVisits}&regularDays=${it.regularDays}&lapsedDays=${it.lapsedDays}" } ?: ""))
    suspend fun saveClientGroups(settings: ClientGroupSettings): ClientGroupsPage = read("PUT", "client-groups", wireJson.encodeToString(settings))
    suspend fun clientCard(id: String): ClientCardPage = read("GET", "clients/$id")
    suspend fun updateClient(id: String, update: ClientUpdate): OkResult = read("PUT", "clients/$id", wireJson.encodeToString(update))
    suspend fun clientVisits(id: String): List<Event> = read<EventPage>("GET", "clients/$id/visits").items
    suspend fun history(period: String = "all", filter: String = "all", cursor: String? = null): HistoryPage =
        read("GET", "history?period=$period&filter=$filter&limit=20" + (cursor?.let { "&cursor=" + java.net.URLEncoder.encode(it, "UTF-8") } ?: ""))
    suspend fun bookingPageView(): BookingPageView = read("GET", "booking-page")
    suspend fun customServices(): List<CustomService> = read<CustomServicePage>("GET", "custom-services").items
    suspend fun closedDays(): List<String> = read<ClosedDayPage>("GET", "closed-days").days
    /** Bookings still waiting for the master. Home asks for these apart from the full snapshot. */
    suspend fun bookingRequests(): List<Event> = read<BookingRequestPage>("GET", "booking-requests").items
    /** Requests, cancellations and the clients' confirmations (`confirmations=1`: this app knows them), newest first. */
    suspend fun notifications(filter: String, cursor: String? = null, limit: Int = 20): NotificationPage {
        val cursorQuery = cursor?.let { "&cursor=" + java.net.URLEncoder.encode(it, Charsets.UTF_8) } ?: ""
        return read("GET", "notifications?filter=$filter&limit=$limit&confirmations=1$cursorQuery")
    }
    /** Free starts; with [buffer], the break after the visit has to be free too. */
    suspend fun availability(day: String, minutes: Int, buffer: Int = 0): List<String> =
        read<Availability>("GET", "availability?day=$day&minutes=$minutes" + (if (buffer > 0) "&buffer=$buffer" else "")).starts
    suspend fun previewProfile(profile: Profile): AddressPreview = read("POST", "profile/preview", profileBody(profile))
    suspend fun profile(profile: Profile, confirmationToken: String? = null): ProfileResult =
        read("PUT", "profile" + (confirmationToken?.let { "?confirmationToken=$it" } ?: ""), profileBody(profile))
    private fun profileBody(profile: Profile): String {
        // Explicit nulls matter for clearing date, specialty, experience and avatar.
        val body = wireJson.encodeToJsonElement(profile).jsonObject.toMutableMap()
        body["dateOfBirth"] = profile.dateOfBirth?.let(::JsonPrimitive) ?: JsonNull
        body["specialization"] = profile.specialization?.let(::JsonPrimitive) ?: JsonNull
        body["experienceIndex"] = profile.experienceIndex?.let(::JsonPrimitive) ?: JsonNull
        body["photos"] = JsonObject(body.getValue("photos").jsonObject + ("avatar" to (profile.photos.avatar?.let { wireJson.encodeToJsonElement(it) } ?: JsonNull)))
        return JsonObject(body).toString()
    }
    suspend fun photo(id: String): ByteArray = bytes("GET", "photos/$id")
    suspend fun setPage(setting: PageSetting): BookingPage = read("PUT", "booking-page", wireJson.encodeToString(setting))
    suspend fun closeDay(day: String, closed: Boolean): OkResult = read("PUT", "closed-days/$day", wireJson.encodeToString(CloseDay(closed)))
    suspend fun confirm(id: String): OkResult = read("PUT", "bookings/$id/confirm")
    suspend fun cancel(id: String): OkResult = read("PUT", "bookings/$id/cancel")
    /** Marks a finished visit as a no-show, or restores it as completed. */
    suspend fun restore(id: String): OkResult = read("PUT", "bookings/$id/restore")
    suspend fun attendance(id: String, noShow: Boolean): OkResult = read("PUT", "bookings/$id/attendance", "{\"noShow\":$noShow}")
    /** What a completed visit came to, in minor units; null goes back to services minus the discount. */
    suspend fun bookingAmount(id: String, amountMinor: Long?): JsonObject =
        read("PUT", "bookings/$id/amount", buildJsonObject { put("amountMinor", amountMinor) }.toString())
    /** The master's note on one visit; an empty note removes it. */
    suspend fun bookingNote(id: String, note: String): OkResult = read("PUT", "bookings/$id/note", buildJsonObject { put("note", note) }.toString())
    private suspend inline fun <reified T> create(route: String, payload: JsonObject): T {
        val fingerprint = session?.masterId + route + MessageDigest.getInstance("SHA-256").digest(payload.toString().toByteArray()).joinToString("") { "%02x".format(it) }
        val requestId = pending.getOrPut(fingerprint) { newId() }
        val body = JsonObject(payload + ("requestId" to JsonPrimitive(requestId))).toString()
        return try { read<T>("POST", route, body).also { pending.remove(fingerprint) } }
        catch (error: ApiFailure) { if (error.status in 400..499) pending.remove(fingerprint); throw error }
    }
    suspend fun blockClient(id: String, blocked: Boolean): OkResult =
        read("PUT", "clients/$id/block", buildJsonObject { put("blocked", blocked) }.toString())
    /** Deletes the client with their visit history; the server answers 409 while a visit is upcoming. */
    suspend fun deleteClient(id: String): OkResult = read("DELETE", "clients/$id")
    suspend fun createClient(client: Client): IdResult = create("clients", buildJsonObject { put("client", contactJson(client)) })
    /** The client as the server accepts it: no read-only fields. */
    private fun contactJson(client: Client) = JsonObject(wireJson.encodeToJsonElement(client).jsonObject - "blocked" - "discount")
    suspend fun promotions(): PromotionsPage = read("GET", "promotions")
    /** Creates ([id] null) or edits a promotion. */
    suspend fun savePromotion(id: String?, input: PromotionInput): Promotion =
        if (id == null) read("POST", "promotions", wireJson.encodeToString(input)) else read("PUT", "promotions/$id", wireJson.encodeToString(input))
    suspend fun stopPromotion(id: String): Promotion = read("PUT", "promotions/$id/stop", "{}")
    suspend fun deletePromotion(id: String): OkResult = read("DELETE", "promotions/$id")
    /** One month ("YYYY-MM") of expenses, or the master's current month when [month] is null. */
    suspend fun expenses(month: String?): ExpenseMonth = read("GET", if (month == null) "expenses" else "expenses?month=$month")
    /** One month of the report, or the master's current month when [month] is null. */
    suspend fun report(month: String?): ReportMonth = read("GET", if (month == null) "reports/month" else "reports/month?month=$month")
    /** The master's Jazu Premium plan. */
    suspend fun subscription(): SubscriptionPlan = read("GET", "subscription")
    /** Hands a Google Play purchase to the server, which checks it with Google and acknowledges it; returns the plan. */
    suspend fun googlePurchase(purchaseToken: String): SubscriptionPlan =
        read("POST", "subscriptions/google", buildJsonObject { put("purchaseToken", purchaseToken) }.toString())
    /** Creates ([id] null) or edits an expense; the answer has no month to occur in. */
    suspend fun saveExpense(id: String?, input: ExpenseInput): Expense =
        if (id == null) read("POST", "expenses", wireJson.encodeToString(input)) else read("PUT", "expenses/$id", wireJson.encodeToString(input))
    suspend fun stopExpense(id: String): Expense = read("PUT", "expenses/$id/stop", "{}")
    suspend fun deleteExpense(id: String): OkResult = read("DELETE", "expenses/$id")
    /** Sets the client's "Персональная скидка", or removes it when [discount] is null. */
    suspend fun clientDiscount(id: String, discount: ClientDiscount?): OkResult =
        if (discount == null) read("DELETE", "clients/$id/discount") else read("PUT", "clients/$id/discount", wireJson.encodeToString(discount))
    /** [reminderLead]: when the reminder goes out (one of [reminderLeads]); null: the master's default. */
    suspend fun createBooking(client: Client, services: List<Service>, starts: List<String>, note: String, remindClient: Boolean = false, expectedWorkplaces: List<Workplace?>? = null, bufferMinutes: Int = 0, discount: VisitDiscount? = null, reminderLead: String? = null): BookingResult = create("bookings", buildJsonObject {
        expectedWorkplaces?.let { put("expectedWorkplaces", wireJson.encodeToJsonElement(it)) }
        put("client", contactJson(client)); put("services", wireJson.encodeToJsonElement(services)); put("starts", wireJson.encodeToJsonElement(starts)); put("note", note); put("remindClient", remindClient)
        if (remindClient) reminderLead?.let { put("reminderLead", it) }
        if (bufferMinutes > 0) put("bufferMinutes", bufferMinutes)
        discount?.let { put("discount", buildJsonObject {
            put("source", it.source)
            if (it.source == "custom") { put("kind", it.discount.kind); put("value", it.discount.value) }
            it.promotion?.let { promotion -> put("id", promotion.id) }
        }) }
    })
    suspend fun createBreak(start: String, minutes: Int): IdResult = create("breaks", buildJsonObject { put("start", start); put("minutes", minutes) })
    suspend fun createCustomService(name: String): CustomService = create("custom-services", buildJsonObject { put("name", name) })
    suspend fun deleteCustomService(id: String): OkResult = read("DELETE", "custom-services/$id")
    /** Registers this session's FCM token; a new token replaces the old one. `confirmations`: this app shows `booking_confirmed` pushes. */
    suspend fun registerPushDevice(token: String): OkResult =
        read("PUT", "push-devices/current", buildJsonObject { put("platform", "android"); put("token", token); put("confirmations", true) }.toString())
    /** Stops pushes to this session's phone. */
    suspend fun removePushDevice(): OkResult = read("DELETE", "push-devices/current")
    /** When reminders go out by default. */
    suspend fun reminderSettings(): ReminderSettings = read("GET", "reminder-settings")
    suspend fun saveReminderSettings(settings: ReminderSettings): ReminderSettings = read("PUT", "reminder-settings", wireJson.encodeToString(settings))
    /** The reminders' "Message me" button: whether it shows and the number it opens. */
    suspend fun clientContact(): ClientContact = read("GET", "client-contact")
    suspend fun saveClientContact(contact: ClientContact): ClientContact = read("PUT", "client-contact", wireJson.encodeToString(contact))
    suspend fun pushSettings(): PushSettings = read("GET", "push-settings")
    suspend fun savePushSettings(settings: PushSettings): PushSettings = read("PUT", "push-settings", wireJson.encodeToString(settings))
    /** Marks one notification read; the answer is how many stay unread. */
    suspend fun markNotificationRead(id: String): Int = read<UnreadCount>("PUT", "notifications/$id/read?confirmations=1").unreadCount
    /** One visit in any status, for a push about a visit the app has not loaded. */
    suspend fun booking(id: String): Event = read("GET", "bookings/$id")
    suspend fun reportDevice(info: DeviceInfo): OkResult = read("PUT", "auth/session/device", wireJson.encodeToString(info))
}
