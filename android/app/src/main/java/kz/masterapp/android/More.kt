@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package kz.masterapp.android

import kz.masterapp.android.features.clientcontact.ClientContactScreen
import kz.masterapp.android.features.subscription.PremiumBadge
import kz.masterapp.android.features.bookings.bookingsViewModel
import kz.masterapp.android.features.bookingsettings.BookingSettingsScreen
import kz.masterapp.android.features.bookingsettings.BookingSettingsViewModel
import kz.masterapp.android.features.bookingsettings.bookingSettingsViewModel
import kz.masterapp.android.features.clients.ClientGroupsScreen
import kz.masterapp.android.features.history.HistoryScreen
import kz.masterapp.android.features.notifications.NotificationSettingsScreen
import kz.masterapp.android.features.expenses.ExpensesScreen
import kz.masterapp.android.features.reports.ReportsScreen
import kz.masterapp.android.features.subscription.SubscriptionFormat
import kz.masterapp.android.features.subscription.SubscriptionScreen
import kz.masterapp.android.features.subscription.SubscriptionStatus
import kz.masterapp.android.features.subscription.status
import kz.masterapp.android.features.promotions.PromotionsScreen
import kz.masterapp.android.features.promotions.promotionsViewModel
import kz.masterapp.android.features.registration.profileViewModel
import kz.masterapp.android.features.support.AppInfo
import kz.masterapp.android.features.support.SupportSheet
import kz.masterapp.android.features.support.openInAppBrowser
import kz.masterapp.android.features.support.siteUrl
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import kz.masterapp.core.*

fun shareBookingLink(context: Context, settings: BookingSettingsViewModel) {
    val link = settings.shareableLink() ?: return
    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type = "text/plain"; putExtra(Intent.EXTRA_TEXT, link) }, null))
}
@Composable fun BookingQr(dependencies: AppDependencies) {
    val router = dependencies.router
    val link = bookingSettingsViewModel(dependencies).link ?: return
    val bitmap = remember(link) {
        val matrix = QRCodeWriter().encode(link, BarcodeFormat.QR_CODE, 600, 600)
        Bitmap.createBitmap(600, 600, Bitmap.Config.ARGB_8888).also { image ->
            val pixels = IntArray(600 * 600) { i -> if (matrix[i % 600, i / 600]) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
            image.setPixels(pixels, 0, 600, 0, 0, 600, 600)
        }
    }
    AlertDialog(onDismissRequest = { router.showBookingQr = false }, title = { Text(s("more.qrSheetTitle")) }, text = {
        Column { Image(bitmap.asImageBitmap(), s("more.showQR"), Modifier.fillMaxWidth().aspectRatio(1f)); Text(link, fontSize = 12.sp) }
    }, confirmButton = { TextButton({ router.showBookingQr = false }) { Text(s("registration.done")) } })
}
@Composable fun MoreScreen(dependencies: AppDependencies) {
    val router = dependencies.router
    val session = dependencies.session
    if (router.bookingSettingsScreen) { BookingSettingsScreen(dependencies); return }
    if (router.historyScreen) { HistoryScreen(dependencies); return }
    if (router.groupsScreen) { ClientGroupsScreen(dependencies); return }
    if (router.promotionsScreen) { PromotionsScreen(dependencies); return }
    if (router.expensesScreen) { ExpensesScreen(dependencies); return }
    // Above the report: the paywall's "View subscription" opens it from there too.
    if (router.subscriptionScreen) { SubscriptionScreen(dependencies); return }
    if (router.reportScreen) { ReportsScreen(dependencies); return }
    if (router.notificationSettingsScreen) { NotificationSettingsScreen(dependencies); return }
    if (router.clientContactScreen) { ClientContactScreen(dependencies); return }
    val context = LocalContext.current
    val settings = bookingSettingsViewModel(dependencies)
    val promotions = promotionsViewModel(dependencies)
    val bookings = bookingsViewModel(dependencies)
    val profile = profileViewModel(dependencies)
    val appLanguage = dependencies.language
    val w = session.workspace!!
    val p = w.master.profile
    var logout by remember { mutableStateOf(false) }
    var help by remember { mutableStateOf(false) }
    var language by remember { mutableStateOf(false) }
    var publish by remember { mutableStateOf(false) }
    val pageEnabled = settings.enabled
    val link = settings.link
    val locale = java.util.Locale.forLanguageTag(LocalLanguage.current)
    // "24 за октябрь": completed visits in the current calendar month.
    LaunchedEffect(Unit) { settings.appear(); promotions.load(); dependencies.subscription.load() }
    val monthVisits = bookings.monthDone
    val historyValue = monthVisits.takeIf { it > 0 }?.let {
        s("more.historyMonth", it, today().format(java.time.format.DateTimeFormatter.ofPattern("LLLL", locale)).lowercase(locale))
    }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("more.title"))
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // Profile
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).clickable(enabled = !session.busy) { profile.openProfile() }
                .padding(horizontal = 17.dp, vertical = 15.dp).testTag("more-profile"),
                horizontalArrangement = Arrangement.spacedBy(13.dp), verticalAlignment = Alignment.CenterVertically) {
                if (p.photos.avatar != null) PhotoView(p.photos.avatar, session.api,Modifier.size(52.dp).clip(RoundedCornerShape(18.dp)))
                else Box(Modifier.size(52.dp).clip(RoundedCornerShape(18.dp)).background(Color(0xFFEEF6F3)), contentAlignment = Alignment.Center) {
                    Text(listOfNotNull(p.firstName.firstOrNull(), p.lastName.firstOrNull()).joinToString("").uppercase().ifEmpty { "?" },
                        color = Green, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(p.name, color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    val city = Locations.get(context).display(p.city, "", LocalLanguage.current)
                    Text(listOfNotNull(s("registrationMocks.specBeautySalon"), city.takeIf { it.isNotBlank() }).joinToString(" · "),
                        color = Muted, fontSize = 12.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Chevron)
            }
            if (link != null && pageEnabled) BookingLinkCard(dependencies, link)
            MoreGroup {
                SubscriptionRow(dependencies); MoreDivider()
                MoreRow(s("report.title"), badge = s("report.new")) { router.reportScreen = true }; MoreDivider()
                MoreRow(s("history.title"), historyValue) { router.historyScreen = true }; MoreDivider()
                MoreRow(s("more.myServices"), "${p.services.size}") { if (!session.busy) profile.openProfile(1) }; MoreDivider()
                MoreRow(s("promotions.title"), promotions.activeCount.takeIf { it > 0 }?.toString(), icon = {
                    Box(Modifier.size(26.dp).clip(RoundedCornerShape(8.dp)).background(DiscountFill), contentAlignment = Alignment.Center) { PriceTagIcon(size = 15.dp) }
                }, premium = dependencies.subscription.isLocked) { router.promotionsScreen = true }; MoreDivider()
                MoreRow(s("expenses.title")) { router.expensesScreen = true }; MoreDivider()
                MoreRow(s("places.title"), if (p.workplaces.orEmpty().size > 1) p.workplaces!!.size.toString() else p.workplaces?.firstOrNull()?.address ?: p.address) { if (!session.busy) profile.openProfile(2) }; MoreDivider()
                MoreRow(s("more.workSchedule"), if (p.hours.days.isNotEmpty()) s("more.hoursVaries") else "${minuteLabel(p.hours.start)} – ${minuteLabel(p.hours.end)}") { if (!session.busy) profile.openProfile(3) }; MoreDivider()
                MoreRow(s("more.notifications")) { router.notificationSettingsScreen = true }; MoreDivider()
                // The reminders' "Write to the master" button; reminders themselves are Premium.
                MoreRow(s("clientContact.title"), modifier = Modifier.testTag("more-client-contact"), premium = dependencies.subscription.isLocked) { router.clientContactScreen = true }; MoreDivider()
                MoreRow(s("more.bookingSettings")) { router.bookingSettingsScreen = true }; MoreDivider()
                MoreRow(s("more.bookingPage")) {
                    if (pageEnabled && link != null) context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) else publish = true
                }; MoreDivider()
                MoreRow(s("more.clientGroups"), premium = dependencies.subscription.isLocked) { router.groupsScreen = true }
            }
            MoreGroup { MoreRow(s("more.language"), when (appLanguage.current) { "kk" -> "Қазақша"; "en" -> "English"; else -> "Русский" }) { language = true } }
            MoreGroup {
                MoreRow(s("more.helpAndSupport")) { help = true }; MoreDivider()
                MoreRow(s("more.appTour"), modifier = Modifier.testTag("more-app-tour")) { router.openAppTour() }; MoreDivider()
                // About opens jazu.me in an in-app browser tab; the row shows the installed version.
                MoreRow(s("more.about"), AppInfo.version) { openInAppBrowser(context, siteUrl(appLanguage.current)) }
            }
            Text(s("more.logOut"), Modifier.fillMaxWidth().padding(top = 6.dp).clip(RoundedCornerShape(12.dp)).clickable(enabled = !session.busy) { logout = true }
                .padding(vertical = 12.dp), color = Color(0xFFC0603A), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        }
    }
    if (language) ModalBottomSheet(onDismissRequest = { language = false }, containerColor = Soft) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading(s("more.language"))
            listOf("ru" to "Русский", "kk" to "Қазақша", "en" to "English").forEach { (id, name) ->
                Row(Modifier.fillMaxWidth().clickable { appLanguage.choose(id); language = false }, verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(appLanguage.current == id, { appLanguage.choose(id); language = false }); Text(name)
                }
            }
        }
    }
    if (logout) Confirm(s("more.logOutConfirmTitle"), null, s("more.logOut"), { logout = false }) { logout = false; session.logout() }
    if (publish) Confirm(s("bookingPage.enabled"), s("bookingPage.publicInfo"), s("registration.done"), { publish = false }) { publish = false; settings.setEnabled(true) }
    if (help) SupportSheet(dependencies) { help = false }
}
private val RowValue = Color(0xFF9AA2AA)

/** White rounded group of rows, as in the design (padding 2 × 18). */
@Composable private fun MoreGroup(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 18.dp, vertical = 2.dp), content = content)
}
@Composable private fun MoreDivider() = HorizontalDivider(color = Color(0xFFF1F5F3))
@Composable private fun MoreRow(label: String, value: String? = null, badge: String? = null, icon: (@Composable () -> Unit)? = null, modifier: Modifier = Modifier,
                                premium: Boolean = false, action: () -> Unit) {
    Row(modifier.fillMaxWidth().clickable(onClick = action).padding(vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        icon?.invoke()
        // Label keeps its full width; the value takes what is left and ends with "…".
        Text(label, color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, maxLines = 1)
        if (badge != null) Text(badge, Modifier.clip(androidx.compose.foundation.shape.CircleShape).background(Green).padding(horizontal = 8.dp, vertical = 2.dp), color = Color.White, fontSize = 10.5.sp, fontWeight = FontWeight.Bold)
        if (premium) PremiumBadge()
        Text(value.orEmpty(), Modifier.weight(1f), color = RowValue, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.End)
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(20.dp), tint = Chevron)
    }
}

/** Subscription: the plan at a glance. Without a running plan the tap goes straight to the paywall. */
@Composable private fun SubscriptionRow(dependencies: AppDependencies) {
    val store = dependencies.subscription
    val router = dependencies.router
    val plan = store.plan
    val language = LocalLanguage.current
    Row(Modifier.fillMaxWidth().clickable { if (store.status?.isRunning == true) router.subscriptionScreen = true else router.openPaywall() }
        .padding(vertical = 14.dp).testTag("more-subscription"), horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(s("subscription.title"), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, maxLines = 1)
        Spacer(Modifier.weight(1f))
        if (plan == null && store.phase != "failed") {
            Box(Modifier.size(120.dp, 14.dp).clip(RoundedCornerShape(7.dp)).background(Color(0xFFEEF1F0)))
        } else {
            val until = SubscriptionFormat.parse(plan?.expiresAt)?.let { SubscriptionFormat.shortDate(it, language) }.orEmpty()
            val (value, color) = when (plan?.status) {
                null -> s("subscription.moreFailed") to SubscriptionFailed
                SubscriptionStatus.Free -> s("subscription.moreFree") to RowValue
                SubscriptionStatus.Trial -> s("subscription.moreTrial", until) to SubscriptionRunning
                SubscriptionStatus.Active -> s("subscription.morePremium", until) to SubscriptionRunning
                SubscriptionStatus.Canceled -> s("subscription.morePremium", until) to RowValue
                SubscriptionStatus.Expired -> s("subscription.moreExpired") to SubscriptionFailed
            }
            Text(value, color = color, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(20.dp), tint = Chevron)
    }
}
private val SubscriptionRunning = Color(0xFF0B7A58)
private val SubscriptionFailed = Color(0xFFB0532F)

/** "Клиенты записываются к вам сами": steps, the link with Copy, Share and QR. */
@Composable private fun BookingLinkCard(dependencies: AppDependencies, link: String) {
    val context = LocalContext.current
    val settings = bookingSettingsViewModel(dependencies)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Mint).padding(horizontal = 17.dp, vertical = 16.dp).testTag("more-link")) {
        Text(s("more.linkTitle"), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.16).sp)
        Text(s("more.linkSubtitle"), Modifier.padding(top = 4.dp), color = Color(0xFF3F6B5C), fontSize = 13.sp, lineHeight = 18.sp)
        Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
            listOf("more.linkStep1", "more.linkStep2", "more.linkStep3").forEachIndexed { index, key ->
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(20.dp).clip(CircleShape).background(Color.White), contentAlignment = Alignment.Center) {
                        Text("${index + 1}", color = Color(0xFF0B7A58), fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    }
                    Text(s(key), color = Ink, fontSize = 13.sp, lineHeight = 17.sp)
                }
            }
        }
        Row(Modifier.padding(top = 13.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.White).padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(link.substringAfter("://"), Modifier.weight(1f), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(s("more.copy"), Modifier.clip(RoundedCornerShape(12.dp)).background(Green).clickable {
                (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Jazu", link))
                dependencies.session.showBanner("banner.linkCopied")
            }.padding(horizontal = 14.dp, vertical = 9.dp).testTag("more-copy"), color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
        }
        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            LinkPill(s("more.share"), Color.White, Green, Modifier.weight(1f)) { shareBookingLink(context, settings) }
            LinkPill(s("more.showQR"), Color(0xFF0B7A58), Color.White, Modifier.weight(1f)) { settings.openQr() }
        }
    }
}
@Composable private fun LinkPill(label: String, foreground: Color, background: Color, modifier: Modifier, onClick: () -> Unit) {
    Text(label, modifier.clip(CircleShape).background(background).clickable(onClick = onClick).padding(vertical = 10.dp),
        color = foreground, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
}
