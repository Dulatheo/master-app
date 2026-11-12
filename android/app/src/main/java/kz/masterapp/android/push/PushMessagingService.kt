package kz.masterapp.android.push

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kz.masterapp.android.MainActivity
import kz.masterapp.android.R
import kz.masterapp.android.Translations
import kz.masterapp.android.features.notifications.PushTap

/**
 * FCM delivers data-only messages (docs/push-notifications.md): the app builds the notification itself, in
 * the master's language, from `titleKey`, `bodyKey` and the three arguments. A tap opens [MainActivity] with
 * the push's type and ids.
 */
class PushMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) { PushEvents.token(token) }

    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        val tap = PushTap.of(data["type"], data["notificationId"], data["eventId"]) ?: return
        val language = getSharedPreferences("preferences", Context.MODE_PRIVATE).getString("language", "ru") ?: "ru"
        val translations = Translations(this)
        val titleKey = data["titleKey"]?.takeIf { it.startsWith("push.") } ?: return
        val bodyKey = data["bodyKey"]?.takeIf { it.startsWith("push.") } ?: return
        val title = translations.text(language, titleKey)
        val body = pushText(translations.text(language, bodyKey), listOf(data["serviceName"], data["clientName"], data["eventDateTime"]).map { it.orEmpty() })
        PushSetup.createChannel(this, language)
        val intent = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra(PushTap.TYPE, tap.type).putExtra(PushTap.NOTIFICATION, tap.notificationId).putExtra(PushTap.EVENT, tap.eventId)
        val id = (tap.notificationId ?: message.messageId ?: title).hashCode()
        val open = PendingIntent.getActivity(this, id, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, PushSetup.CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(0xFF0F9E72.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .setNumber(data["unreadCount"]?.toIntOrNull() ?: 0)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        if (NotificationManagerCompat.from(this).areNotificationsEnabled()) {
            try { NotificationManagerCompat.from(this).notify(id, notification) } catch (e: SecurityException) { /* Permission revoked meanwhile. */ }
        }
        PushEvents.message()
    }
}

/** Fills `%1$@`-style (or plain `%@`) placeholders of the shared copy, as iOS does for `loc-args`. */
fun pushText(template: String, args: List<String>): String {
    var next = 0
    return Regex("""%(?:(\d)\$)?@""").replace(template) { match ->
        val index = match.groupValues[1].toIntOrNull()?.minus(1) ?: next++
        args.getOrNull(index) ?: ""
    }
}
