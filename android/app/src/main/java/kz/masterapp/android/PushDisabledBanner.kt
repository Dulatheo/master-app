package kz.masterapp.android

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.NotificationsOff
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.features.notifications.PushCenter

private val BannerFill = Color(0xFFFFF1E6)
private val BannerText = Color(0xFF7A4A2A)
private val BannerAccent = Color(0xFFB4531A)

/**
 * The "push notifications are off" card (design "PushDisabledBanner"): shown while the permission is off; the
 * button opens the app's notification settings. On Home ✕ hides it for a month; More → Notifications shows it
 * without ✕ ([dismissible] false), for as long as the permission is off. The app is light-only, so only the light
 * variant of the design is used.
 */
@Composable fun PushDisabledBanner(push: PushCenter, modifier: Modifier = Modifier, dismissible: Boolean = true) {
    val context = LocalContext.current
    Box(modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(BannerFill).testTag("push-banner")) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Box(Modifier.size(36.dp).clip(RoundedCornerShape(12.dp)).background(Color.White), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.NotificationsOff, null, Modifier.size(20.dp), tint = BannerAccent)
                }
                Column(Modifier.weight(1f).padding(end = if (dismissible) 24.dp else 0.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(s("push.banner.title"), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold, lineHeight = 19.sp)
                    Text(s("push.banner.text"), color = BannerText, fontSize = 13.sp, lineHeight = 18.2.sp)
                }
            }
            Text(s("push.banner.openSettings"), Modifier.fillMaxWidth().heightIn(min = 41.dp).clip(CircleShape).background(Green)
                .clickable { openNotificationSettings(context) }.padding(vertical = 11.dp).testTag("push-banner-settings"),
                color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        }
        if (dismissible) Box(Modifier.align(Alignment.TopEnd).padding(10.dp).size(28.dp).clip(CircleShape).background(BannerAccent.copy(alpha = 0.1f))
            .clickable { push.dismissBanner() }.testTag("push-banner-close"), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Close, s("push.banner.close"), Modifier.size(16.dp), tint = BannerAccent)
        }
    }
}

/** The app's page in the system notification settings; the app's details page if a phone has no such screen. */
private fun openNotificationSettings(context: android.content.Context) {
    val notifications = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
    try { context.startActivity(notifications) } catch (e: ActivityNotFoundException) {
        context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
    }
}
