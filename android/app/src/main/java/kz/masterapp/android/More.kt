@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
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
@Composable fun SettingsRow(label: String, detail: String? = null, action: () -> Unit) {
    ListItem(
        headlineContent = { Text(label) },
        supportingContent = if (detail.isNullOrBlank()) null else ({ Text(detail) }),
        modifier = Modifier.fillMaxWidth().clickable(onClick = action),
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
    )
}
@Composable fun MoreScreen(state: AppState) {
    if (state.bookingSettings) { BookingSettingsScreen(state); return }
    if (state.history) { HistoryScreen(state); return }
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
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("more.title"))
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CardBlock(Modifier.clickable(enabled = !state.busy) { state.openProfile() }) {
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    PhotoView(p.photos.avatar, state.api, Modifier.size(50.dp))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(p.name, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                        val city = Locations.get(context).display(p.city, "", LocalLanguage.current)
                        Hint(listOfNotNull(s("registrationMocks.specBeautySalon"), city.takeIf { it.isNotBlank() }).joinToString(" · "))
                    }
                    Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Color(0xFFC2CBC7))
                }
            }
            if (link != null && page?.enabled == true) CardBlock(color = Mint) {
                Text(s("more.linkLabel"), fontWeight = FontWeight.Bold, fontSize = 15.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    CompactAction(s("more.copy")) { (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Tolyq", link)); state.notice = "more.copied" }
                    CompactAction(s("home.showQRCode")) { openBookingQr(state) }
                    CompactAction(s("more.share")) { shareBookingLink(context, state) }
                }
            }
            CardBlock(spacing = 0) {
                val completed = appointmentHistory(w.events, HistoryPeriod.MONTH).count { it.matches(HistoryFilter.DONE) }
                SettingsRow(s("history.title"), completed.takeIf { it > 0 }?.toString()) { state.history = true }
            }
            CardBlock(spacing = 0) {
                SettingsRow(s("more.myServices"), "${p.services.size}") { if (!state.busy) state.openProfile(1) }; HorizontalDivider(color = Soft)
                SettingsRow(s("places.title"), if (p.workplaces.orEmpty().size > 1) p.workplaces!!.size.toString() else p.workplaces?.firstOrNull()?.address ?: p.address) { if (!state.busy) state.openProfile(2) }; HorizontalDivider(color = Soft)
                SettingsRow(s("more.workSchedule"), if (p.hours.days.isNotEmpty()) s("more.hoursVaries") else "${minuteLabel(p.hours.start)} – ${minuteLabel(p.hours.end)}") { if (!state.busy) state.openProfile(3) }; HorizontalDivider(color = Soft)
                SettingsRow(s("more.notifications")) { state.tab = 3 }; HorizontalDivider(color = Soft)
                SettingsRow(s("more.bookingSettings")) { state.bookingSettings = true }; HorizontalDivider(color = Soft)
                SettingsRow(s("more.bookingPage")) {
                    if (page?.enabled == true && link != null) context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) else publish = true
                }
            }
            CardBlock(spacing = 0) { SettingsRow(s("more.language"), when (state.language) { "kk" -> "Қазақша"; "en" -> "English"; else -> "Русский" }) { language = true } }
            CardBlock(spacing = 0) {
                SettingsRow(s("more.helpAndSupport")) { help = true }; HorizontalDivider(color = Soft)
                SettingsRow(s("more.about"), BuildConfig.VERSION_NAME.removeSuffix("-debug")) { about = true }
            }
            TextButton({ logout = true }, Modifier.fillMaxWidth(), enabled = !state.busy) { Text(s("more.logOut"), color = MaterialTheme.colorScheme.error) }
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
@Composable private fun BookingSettingsScreen(state: AppState) {
    val page = state.workspace?.bookingPage
    var publish by remember { mutableStateOf(false) }
    val host = page?.let { state.api?.bookingUrl(it) }?.let { Uri.parse(it).host }
    val onlineHint = s("bookingPage.publicInfo") + if (host in setOf("localhost", "127.0.0.1", "::1")) "\n\n" + s("bookingPage.localOnly") else ""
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
