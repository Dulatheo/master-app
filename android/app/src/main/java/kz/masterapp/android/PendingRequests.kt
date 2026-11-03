@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PageSize
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.Duration
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.Locale

// "Ожидает подтверждения" on Home (design "Pending Requests"): a count badge and request
// cards that page horizontally. Confirm acts at once; Decline asks first. The banner reports it.

private val Label = Color(0xFF5B646D)
private val Faint = Color(0xFF9AA2AA)
private val Badge = Color(0xFFF0A23B)
private val CardBorder = Color(0xFFF6DCB3)
private val PendingFill = Color(0xFFFDF1DE)
private val PendingText = Color(0xFFA8691A)
private val Divider = Color(0xFFE6ECE9)
private val Inset = 20.dp

/** Edge-to-edge section; widens itself past the list's 20 dp side padding. */
@Composable fun PendingRequestsSection(state: AppState, requests: List<Event>) {
    var opened by remember { mutableStateOf<String?>(null) }
    var declining by remember { mutableStateOf<Event?>(null) }
    Column(Modifier.fillMaxWidth().testTag("pending-requests"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Inset), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(s("bookingPage.pending"), color = Ink, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            Box(Modifier.heightIn(min = 20.dp).widthIn(min = 20.dp).clip(CircleShape).background(Badge).padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
                Text("${requests.size}", color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, lineHeight = 20.sp)
            }
            Spacer(Modifier.weight(1f))
            if (requests.size > 1) Text(s("home.swipeHint"), color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Medium)
        }
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            // Several cards peek at the next one; a single card spans the width.
            val cardWidth = if (requests.size > 1) minOf(300.dp, maxWidth - 60.dp) else maxWidth - Inset * 2
            val pager = rememberPagerState { requests.size }
            // Cards stretch to the tallest one, like the design's flex row.
            var tallest by remember(requests.map { it.id }) { mutableIntStateOf(0) }
            val density = LocalDensity.current
            HorizontalPager(pager, Modifier.fillMaxWidth(), contentPadding = PaddingValues(start = Inset, end = Inset, bottom = 4.dp),
                pageSize = PageSize.Fixed(cardWidth), pageSpacing = 10.dp, verticalAlignment = Alignment.Top,
                snapPosition = EdgeAwareCenter, key = { requests[it].id }) { index ->
                PendingRequestCard(state, requests[index],
                    Modifier.heightIn(min = with(density) { tallest.toDp() }).onSizeChanged { if (it.height > tallest) tallest = it.height },
                    onOpen = { opened = requests[index].id }, onDecline = { declining = requests[index] })
            }
        }
    }
    requests.firstOrNull { it.id == opened }?.let { PendingRequestSheet(state, it, { opened = null }) { declining = it } }
    declining?.let { event ->
        AlertDialog(onDismissRequest = { declining = null }, text = { Text(s("request.declineConfirm", event.clientName)) },
            confirmButton = {
                TextButton({
                    val closeSheet = opened == event.id
                    declining = null
                    // TODO(arch): module 8b - Home's pending list has no ViewModel yet, so it calls the store and keeps the banner here.
                    state.bookingRequests.decline(event.id) { if (closeSheet) opened = null; state.showBanner("banner.requestDeclined") }
                }, Modifier.testTag("decline-confirm")) { Text(s("home.decline")) }
            },
            dismissButton = { TextButton({ declining = null }) { Text(s("registration.cancel")) } })
    }
}

/**
 * Center snapping that keeps the first card against the left inset and the last
 * against the right one (plain Center pulls the first card into the padding).
 */
private val EdgeAwareCenter = object : SnapPosition {
    override fun position(layoutSize: Int, itemSize: Int, beforeContentPadding: Int, afterContentPadding: Int, itemIndex: Int, itemCount: Int): Int = when (itemIndex) {
        0 -> beforeContentPadding
        itemCount - 1 -> layoutSize - afterContentPadding - itemSize
        else -> (layoutSize - itemSize) / 2
    }
}

/** Name and "5 мин назад", the service, then when and how long; the phone and the client's note are in the sheet a tap opens. */
@Composable private fun PendingRequestCard(state: AppState, event: Event, modifier: Modifier = Modifier, onOpen: () -> Unit, onDecline: () -> Unit) {
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val past = instant(event.start) <= Instant.now()
    val shape = RoundedCornerShape(20.dp)
    Column(modifier.fillMaxWidth().clip(shape).background(Color.White).border(1.5.dp, CardBorder, shape).clickable(onClick = onOpen)
        .padding(horizontal = 14.dp, vertical = 12.dp).testTag("request-${event.id}"),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.weight(1f)) {
                Text(event.clientName, color = Ink, fontSize = 15.5.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(Modifier.padding(top = 3.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(serviceTint(event.services.firstOrNull())))
                    Text(event.services.joinToString(", ") { it.name }, color = Label, fontSize = 12.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Text("${requestWhen(event.start, locale)} · ${durationLabel(event.minutes)}", Modifier.padding(top = 2.dp), color = Ink, fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            agoLabel(event.createdAt)?.let { Text(it, Modifier.padding(top = 3.dp), color = Faint, fontSize = 11.5.sp, fontWeight = FontWeight.Medium, maxLines = 1) }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            RequestButton(s("home.confirm"), Color.White, Green, FontWeight.SemiBold, !state.busy && !past, Modifier.weight(1f).alpha(if (past) .5f else 1f).testTag("request-confirm")) {
                state.bookingRequests.confirm(event.id) { state.showBanner("banner.requestConfirmed") }
            }
            RequestButton(s("home.decline"), Label, Soft, FontWeight.Medium, !state.busy, Modifier.weight(1f).testTag("request-decline"), onClick = onDecline)
        }
        if (past) Text(s("bookingPage.pastRequest"), color = Faint, fontSize = 11.5.sp)
    }
}

/**
 * Everything about a request (design: tap on a request card): phone to call, how long ago it
 * came, service, time, price and the client's note, with the same Confirm / Decline.
 * Decline asks first. The sheet closes after either action; the banner reports it.
 */
@Composable private fun PendingRequestSheet(state: AppState, event: Event, onDismiss: () -> Unit, onDecline: () -> Unit) {
    val context = LocalContext.current
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val past = instant(event.start) <= Instant.now()
    androidx.compose.material3.ModalBottomSheet(onDismissRequest = onDismiss,
        sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Color.White, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, bottom = 24.dp).testTag("request-sheet")) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(event.clientName, color = Ink, fontSize = 21.sp, fontWeight = FontWeight.Bold)
                    if (event.clientPhone.isNotBlank()) Text(requestPhone(event.clientPhone), Modifier.clickable {
                        try { context.startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + event.clientPhone.filter { it.isDigit() || it == '+' }))) }
                        catch (e: ActivityNotFoundException) { state.error = ApiFailure(key = "clients.contactUnavailableMessage") }
                    }, color = Green, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                }
                Text(agoLabel(event.createdAt)?.let { s("request.pendingAgo", it) } ?: s("request.pendingStatus"),
                    Modifier.clip(CircleShape).background(PendingFill).padding(horizontal = 10.dp, vertical = 4.dp),
                    color = PendingText, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
            Column(Modifier.padding(top = 18.dp).fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Soft).padding(horizontal = 14.dp, vertical = 4.dp)) {
                SheetRow(s("history.detailService")) {
                    Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(8.dp).clip(CircleShape).background(serviceTint(event.services.firstOrNull())))
                        Text(event.services.joinToString(", ") { it.name }, color = Ink, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
                    }
                }
                SheetDivider()
                SheetRow(s("request.when")) { SheetValue(requestWhen(event.start, locale)) }
                SheetDivider()
                SheetRow(s("request.duration")) { SheetValue(durationLabel(event.minutes)) }
                SheetDivider()
                event.workplace?.let { SheetRow(s("history.detailAddress")) { SheetValue(it.label) }; SheetDivider() }
                SheetRow(s("history.detailPrice")) { SheetValue(money(event.cost), FontWeight.Bold) }
            }
            (event.customerNote ?: event.note).takeIf { it.isNotBlank() }?.let { note ->
                Text(buildAnnotatedString {
                    pushStyle(SpanStyle(color = Ink, fontWeight = FontWeight.SemiBold)); append(s("request.fromClient") + " "); pop()
                    append(note)
                }, Modifier.padding(top = 12.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Soft).padding(horizontal = 14.dp, vertical = 11.dp),
                    color = Label, fontSize = 13.sp, lineHeight = 19.sp)
            }
            Row(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                RequestButton(s("home.confirm"), Color.White, Green, FontWeight.Bold, !state.busy && !past, Modifier.weight(1f).alpha(if (past) .5f else 1f).testTag("sheet-confirm"), 15.dp, 14.5f) {
                    state.bookingRequests.confirm(event.id) { onDismiss(); state.showBanner("banner.requestConfirmed") }
                }
                RequestButton(s("home.decline"), Label, Soft, FontWeight.SemiBold, !state.busy, Modifier.weight(1f).testTag("sheet-decline"), 15.dp, 14.5f, onDecline)
            }
            if (past) Text(s("bookingPage.pastRequest"), Modifier.padding(top = 8.dp), color = Faint, fontSize = 12.sp)
        }
    }
}

@Composable private fun SheetRow(title: String, value: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 11.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Label, fontSize = 13.5.sp)
        Spacer(Modifier.weight(1f))
        value()
    }
}

@Composable private fun SheetValue(value: String, weight: FontWeight = FontWeight.SemiBold) =
    Text(value, color = Ink, fontSize = 13.5.sp, fontWeight = weight, textAlign = TextAlign.End)

@Composable private fun SheetDivider() = Box(Modifier.fillMaxWidth().height(1.dp).background(Divider))

@Composable private fun RequestButton(label: String, foreground: Color, background: Color, weight: FontWeight, enabled: Boolean, modifier: Modifier,
                                      padding: Dp = 10.dp, size: Float = 13f, onClick: () -> Unit) {
    Text(label, modifier.clip(CircleShape).background(background).clickable(enabled = enabled, onClick = onClick).padding(vertical = padding),
        color = foreground, fontSize = size.sp, fontWeight = weight, textAlign = TextAlign.Center, maxLines = 1)
}

/** "+7 701 482 15 60" as in the design; other numbers stay as entered. */
fun requestPhone(value: String): String {
    val digits = value.filter { it.isDigit() }
    if (digits.length != 11 || digits[0] != '7') return value
    return "+7 ${digits.substring(1, 4)} ${digits.substring(4, 7)} ${digits.substring(7, 9)} ${digits.substring(9, 11)}"
}

/** "сб 6 сент, 14:00". */
fun requestWhen(start: String, locale: Locale): String {
    val day = dayOf(start)
    val weekday = day.format(DateTimeFormatter.ofPattern("EEE", locale)).replace(".", "").lowercase(locale)
    val month = day.format(DateTimeFormatter.ofPattern("d MMM", locale)).replace(".", "")
    return "$weekday $month, ${timeOf(start)}"
}

/** "5 мин назад", "2 ч назад", "3 дн назад". */
@Composable private fun agoLabel(createdAt: String?, now: Instant = Instant.now()): String? {
    val created = createdAt?.let { runCatching { instant(it) }.getOrNull() } ?: return null
    val minutes = Duration.between(created, now).toMinutes().coerceAtLeast(0)
    return when {
        minutes < 1 -> s("request.agoNow")
        minutes < 60 -> s("request.agoMinutes", minutes)
        minutes < 24 * 60 -> s("request.agoHours", minutes / 60)
        else -> s("request.agoDays", minutes / (24 * 60))
    }
}
