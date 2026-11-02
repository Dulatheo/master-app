@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import kz.masterapp.android.features.clients.ClientGroupsScreen
import kz.masterapp.android.features.history.HistoryScreen
import kz.masterapp.android.features.promotions.PromotionsScreen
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

private fun availableLink(state: AppState): String? {
    val page = state.workspace?.bookingPage
    if (page?.enabled == true) return state.api?.bookingUrl(page)
    state.tab = 4; state.route = "main"; state.bookingSettings = true; state.notice = "android.enableBookingLink"
    return null
}
fun shareBookingLink(context: Context, state: AppState) {
    val link = availableLink(state) ?: return
    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type = "text/plain"; putExtra(Intent.EXTRA_TEXT, link) }, null))
}
fun openBookingQr(state: AppState) { if (availableLink(state) != null) state.showBookingQr = true }
@Composable fun BookingQr(state: AppState) {
    val page = state.workspace?.bookingPage ?: return
    val link = state.api?.bookingUrl(page) ?: return
    val bitmap = remember(link) {
        val matrix = QRCodeWriter().encode(link, BarcodeFormat.QR_CODE, 600, 600)
        Bitmap.createBitmap(600, 600, Bitmap.Config.ARGB_8888).also { image ->
            val pixels = IntArray(600 * 600) { i -> if (matrix[i % 600, i / 600]) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
            image.setPixels(pixels, 0, 600, 0, 0, 600, 600)
        }
    }
    AlertDialog(onDismissRequest = { state.showBookingQr = false }, title = { Text(s("more.qrSheetTitle")) }, text = {
        Column { Image(bitmap.asImageBitmap(), s("more.showQR"), Modifier.fillMaxWidth().aspectRatio(1f)); Text(link, fontSize = 12.sp) }
    }, confirmButton = { TextButton({ state.showBookingQr = false }) { Text(s("registration.done")) } })
}
@Composable fun MoreScreen(state: AppState) {
    if (state.bookingSettings) { BookingSettingsScreen(state); return }
    if (state.historyScreen) { HistoryScreen(state); return }
    if (state.groupsScreen) { ClientGroupsScreen(state); return }
    if (state.promotionsScreen) { PromotionsScreen(state); return }
    val context = LocalContext.current
    val w = state.workspace!!
    val p = w.master.profile
    var logout by remember { mutableStateOf(false) }
    var about by remember { mutableStateOf(false) }
    var help by remember { mutableStateOf(false) }
    var language by remember { mutableStateOf(false) }
    var publish by remember { mutableStateOf(false) }
    val page = w.bookingPage
    val link = page?.let { state.api!!.bookingUrl(it) }
    val locale = java.util.Locale.forLanguageTag(LocalLanguage.current)
    // "24 за октябрь": completed visits in the current calendar month.
    LaunchedEffect(Unit) { state.loadBookingPage(); state.promotions.load() }
    val monthVisits = state.monthDone
    val historyValue = monthVisits.takeIf { it > 0 }?.let {
        s("more.historyMonth", it, today().format(java.time.format.DateTimeFormatter.ofPattern("LLLL", locale)).lowercase(locale))
    }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("more.title"))
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // Profile
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).clickable(enabled = !state.busy) { state.openProfile() }
                .padding(horizontal = 17.dp, vertical = 15.dp).testTag("more-profile"),
                horizontalArrangement = Arrangement.spacedBy(13.dp), verticalAlignment = Alignment.CenterVertically) {
                if (p.photos.avatar != null) PhotoView(p.photos.avatar, state.api, Modifier.size(52.dp).clip(RoundedCornerShape(18.dp)))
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
            if (link != null && page?.enabled == true) BookingLinkCard(state, link)
            MoreGroup {
                MoreRow(s("history.title"), historyValue) { state.historyScreen = true }; MoreDivider()
                MoreRow(s("more.myServices"), "${p.services.size}") { if (!state.busy) state.openProfile(1) }; MoreDivider()
                MoreRow(s("promotions.title"), state.promotions.activeCount.takeIf { it > 0 }?.toString(), icon = {
                    Box(Modifier.size(26.dp).clip(RoundedCornerShape(8.dp)).background(DiscountFill), contentAlignment = Alignment.Center) { PriceTagIcon(size = 15.dp) }
                }) { state.promotionsScreen = true }; MoreDivider()
                MoreRow(s("places.title"), if (p.workplaces.orEmpty().size > 1) p.workplaces!!.size.toString() else p.workplaces?.firstOrNull()?.address ?: p.address) { if (!state.busy) state.openProfile(2) }; MoreDivider()
                MoreRow(s("more.workSchedule"), if (p.hours.days.isNotEmpty()) s("more.hoursVaries") else "${minuteLabel(p.hours.start)} – ${minuteLabel(p.hours.end)}") { if (!state.busy) state.openProfile(3) }; MoreDivider()
                MoreRow(s("more.notifications")) { state.tab = 3 }; MoreDivider()
                MoreRow(s("more.bookingSettings")) { state.bookingSettings = true }; MoreDivider()
                MoreRow(s("more.bookingPage")) {
                    if (page?.enabled == true && link != null) context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) else publish = true
                }; MoreDivider()
                MoreRow(s("more.clientGroups")) { state.groupsScreen = true }
            }
            MoreGroup { MoreRow(s("more.language"), when (state.language) { "kk" -> "Қазақша"; "en" -> "English"; else -> "Русский" }) { language = true } }
            MoreGroup {
                MoreRow(s("more.helpAndSupport")) { help = true }; MoreDivider()
                MoreRow(s("more.about"), BuildConfig.VERSION_NAME.removeSuffix("-debug")) { about = true }
            }
            Text(s("more.logOut"), Modifier.fillMaxWidth().padding(top = 6.dp).clip(RoundedCornerShape(12.dp)).clickable(enabled = !state.busy) { logout = true }
                .padding(vertical = 12.dp), color = Color(0xFFC0603A), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        }
    }
    if (language) ModalBottomSheet(onDismissRequest = { language = false }, containerColor = Soft) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading(s("more.language"))
            listOf("ru" to "Русский", "kk" to "Қазақша", "en" to "English").forEach { (id, name) ->
                Row(Modifier.fillMaxWidth().clickable { state.chooseLanguage(id); language = false }, verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(state.language == id, { state.chooseLanguage(id); language = false }); Text(name)
                }
            }
        }
    }
    if (logout) Confirm(s("android.logoutTitle"), s("android.logoutBody"), s("more.logOut"), { logout = false }) { logout = false; state.logout() }
    if (publish) Confirm(s("bookingPage.enabled"), s("bookingPage.publicInfo"), s("registration.done"), { publish = false }) { publish = false; state.mutate({ it.setPage(PageSetting(enabled = true)) }) }
    if (about || help) AlertDialog(onDismissRequest = { about = false; help = false }, title = { Text(s(if (help) "more.helpAndSupport" else "more.about")) }, text = { Text(s(if (help) "android.help" else "android.about")) }, confirmButton = { TextButton({ about = false; help = false }) { Text(s("registration.done")) } })
}
private val Chevron = Color(0xFFC3CBC7)
private val RowValue = Color(0xFF9AA2AA)

/** White rounded group of rows, as in the design (padding 2 × 18). */
@Composable private fun MoreGroup(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 18.dp, vertical = 2.dp), content = content)
}
@Composable private fun MoreDivider() = HorizontalDivider(color = Color(0xFFF1F5F3))
@Composable private fun MoreRow(label: String, value: String? = null, icon: (@Composable () -> Unit)? = null, action: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = action).padding(vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        icon?.invoke()
        // Label keeps its full width; the value takes what is left and ends with "…".
        Text(label, color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, maxLines = 1)
        Text(value.orEmpty(), Modifier.weight(1f), color = RowValue, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.End)
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(20.dp), tint = Chevron)
    }
}

/** "Клиенты записываются к вам сами": steps, the link with Copy, Share and QR. */
@Composable private fun BookingLinkCard(state: AppState, link: String) {
    val context = LocalContext.current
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
                (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Tolyq", link))
                state.showBanner("banner.linkCopied")
            }.padding(horizontal = 14.dp, vertical = 9.dp).testTag("more-copy"), color = Color.White, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
        }
        Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            LinkPill(s("more.share"), Color.White, Green, Modifier.weight(1f)) { shareBookingLink(context, state) }
            LinkPill(s("more.showQR"), Color(0xFF0B7A58), Color.White, Modifier.weight(1f)) { openBookingQr(state) }
        }
    }
}
@Composable private fun LinkPill(label: String, foreground: Color, background: Color, modifier: Modifier, onClick: () -> Unit) {
    Text(label, modifier.clip(CircleShape).background(background).clickable(onClick = onClick).padding(vertical = 10.dp),
        color = foreground, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
}

@Composable private fun BookingSettingsScreen(state: AppState) {
    val page = state.workspace?.bookingPage
    var publish by remember { mutableStateOf(false) }
    val onlineHint = s("bookingPage.publicInfo")
    BackHandler { state.bookingSettings = false }
    Column(Modifier.fillMaxSize()) {
        PageTop(s("more.bookingSettings"), onBack = { state.bookingSettings = false })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp)) {
            CardBlock {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Toggle(s("bookingPage.enabled"), page?.enabled == true, !state.busy) { enabled -> if (enabled) publish = true else state.mutate({ it.setPage(PageSetting(enabled = false)) }) }
                    Text(onlineHint, color = Muted, style = MaterialTheme.typography.bodySmall)
                }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Toggle(s("bookingPage.autoConfirm"), page?.autoConfirm == true, !state.busy) { enabled -> state.mutate({ it.setPage(PageSetting(autoConfirm = enabled)) }) }
                    Text(s("bookingPage.approvalHint"), color = Muted, style = MaterialTheme.typography.bodySmall)
                }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Toggle(s("bookingPage.clientsOnly"), page?.clientsOnly == true, !state.busy) { enabled -> state.mutate({ it.setPage(PageSetting(clientsOnly = enabled)) }) }
                    Text(s("bookingPage.clientsOnlyHint"), color = Muted, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
    if (publish) Confirm(s("bookingPage.enabled"), s("bookingPage.publicInfo"), s("registration.done"), { publish = false }) { publish = false; state.mutate({ it.setPage(PageSetting(enabled = true)) }) }
}
