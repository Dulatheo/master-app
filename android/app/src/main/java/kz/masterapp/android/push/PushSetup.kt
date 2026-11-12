package kz.masterapp.android.push

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import kotlinx.coroutines.suspendCancellableCoroutine
import kz.masterapp.android.BuildConfig
import kz.masterapp.android.Translations
import kz.masterapp.android.features.notifications.PushPlatform
import kz.masterapp.core.DeviceInfo
import com.google.firebase.messaging.FirebaseMessaging
import androidx.core.app.NotificationManagerCompat
import kotlin.coroutines.resume

/**
 * Firebase without the google-services plugin: the build's Firebase app comes from Gradle properties
 * (`MASTERAPP_FIREBASE_*`, see android/README.md). A build without them has no push, and nothing else changes.
 */
object PushSetup {
    const val CHANNEL = "bookings"

    /** True when Firebase is configured for this build and now running. */
    fun start(context: Context): Boolean {
        if (FirebaseApp.getApps(context).isNotEmpty()) return true
        if (BuildConfig.FIREBASE_APP_ID.isBlank() || BuildConfig.FIREBASE_PROJECT_ID.isBlank() ||
            BuildConfig.FIREBASE_API_KEY.isBlank() || BuildConfig.FIREBASE_SENDER_ID.isBlank()) return false
        val options = FirebaseOptions.Builder()
            .setApplicationId(BuildConfig.FIREBASE_APP_ID)
            .setProjectId(BuildConfig.FIREBASE_PROJECT_ID)
            .setApiKey(BuildConfig.FIREBASE_API_KEY)
            .setGcmSenderId(BuildConfig.FIREBASE_SENDER_ID)
            .build()
        return runCatching { FirebaseApp.initializeApp(context, options) }.isSuccess
    }

    /** The channel pushes are shown in, named in the master's language. */
    fun createChannel(context: Context, language: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val name = Translations(context).text(language, "push.channelName")
        context.getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_HIGH))
    }
}

/** Delivers what the messaging service hears to the running app, on the main thread. */
object PushEvents {
    private val main = Handler(Looper.getMainLooper())
    @Volatile var onToken: ((String) -> Unit)? = null
    @Volatile var onMessage: (() -> Unit)? = null

    fun token(value: String) = main.post { onToken?.invoke(value) }
    fun message() = main.post { onMessage?.invoke() }
}

class AndroidPushPlatform(private val context: Context) : PushPlatform {
    override fun notificationsEnabled(): Boolean = NotificationManagerCompat.from(context).areNotificationsEnabled()

    override val asksPermission: Boolean get() = Build.VERSION.SDK_INT >= 33

    override suspend fun token(): String? {
        if (!PushSetup.start(context)) return null
        return suspendCancellableCoroutine { continuation ->
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                continuation.resume(if (task.isSuccessful) task.result else null)
            }
        }
    }

    override fun clearShown() = NotificationManagerCompat.from(context).cancelAll()

    override fun deviceInfo(): DeviceInfo {
        val maker = Build.MANUFACTURER.orEmpty().replaceFirstChar { it.uppercase() }
        val model = Build.MODEL.orEmpty()
        val name = if (model.startsWith(maker, ignoreCase = true)) model else "$maker $model".trim()
        return DeviceInfo(name.ifBlank { "Android" }.take(100), "Android ${Build.VERSION.RELEASE}".take(50),
            "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})".take(50))
    }
}
