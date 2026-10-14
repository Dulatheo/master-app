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
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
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
// cards that page horizontally. Confirm / Decline act at once and show the top banner.

private val Label = Color(0xFF5B646D)
private val Faint = Color(0xFF9AA2AA)
private val Badge = Color(0xFFF0A23B)
private val CardBorder = Color(0xFFF6DCB3)
private val Inset = 20.dp

/** Edge-to-edge section; widens itself past the list's 20 dp side padding. */
@Composable fun PendingRequestsSection(state: AppState, requests: List<Event>) {
    Column(Modifier.bleed(Inset).testTag("pending-requests"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.padding(horizontal = Inset), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(s("bookingPage.pending"), color = Ink, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            Box(Modifier.heightIn(min = 20.dp).widthIn(min = 20.dp).clip(CircleShape).background(Badge).padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
                Text("${requests.size}", color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, lineHeight = 20.sp)
            }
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
                    Modifier.heightIn(min = with(density) { tallest.toDp() }).onSizeChanged { if (it.height > tallest) tallest = it.height })
            }
        }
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

@Composable private fun PendingRequestCard(state: AppState, event: Event, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val tint = serviceTint(event.services.firstOrNull())
    val past = instant(event.start) <= Instant.now()
    val shape = RoundedCornerShape(22.dp)
    Column(modifier.fillMaxWidth().clip(shape).background(Color.White).border(1.5.dp, CardBorder, shape)
        .padding(start = 16.dp, end = 16.dp, top = 15.dp, bottom = 14.dp).testTag("request-${event.id}"),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f, fill = false).padding(end = 8.dp).clip(CircleShape).background(tint.copy(alpha = .14f)).padding(start = 8.dp, end = 10.dp, top = 4.dp, bottom = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(tint))
                Text(event.services.joinToString(", ") { it.name }, color = Ink, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            agoLabel(event.createdAt)?.let { Text(it, color = Faint, fontSize = 11.5.sp, fontWeight = FontWeight.Medium, maxLines = 1) }
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(event.clientName, color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (event.clientPhone.isNotBlank()) Text(requestPhone(event.clientPhone), Modifier.clickable {
                try { context.startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + event.clientPhone.filter { it.isDigit() || it == '+' }))) }
                catch (e: ActivityNotFoundException) { state.error = ApiFailure(key = "clients.contactUnavailableMessage") }
            }, color = Green, fontSize = 13.sp, fontWeight = FontWeight.Medium)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("${requestWhen(event.start, locale)} · ${durationLabel(event.minutes)}", Modifier.weight(1f), color = Label, fontSize = 13.sp,
                fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(money(event.cost), color = Ink, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        }
        // Older servers send only the combined note; it still holds the client's text.
        (event.customerNote ?: event.note).takeIf { it.isNotBlank() }?.let { note ->
            Text(buildAnnotatedString {
                pushStyle(SpanStyle(color = Ink, fontWeight = FontWeight.SemiBold)); append(s("request.fromClient") + " "); pop()
                append(note)
            }, Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Soft).padding(horizontal = 11.dp, vertical = 9.dp),
                color = Label, fontSize = 12.5.sp, lineHeight = 17.5.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            RequestButton(s("home.confirm"), Color.White, Green, FontWeight.SemiBold, !state.busy && !past, Modifier.weight(1f).alpha(if (past) .5f else 1f).testTag("request-confirm")) {
                state.mutate({ it.confirm(event.id) }) { state.showBanner("banner.requestConfirmed") }
            }
            RequestButton(s("home.decline"), Label, Soft, FontWeight.Medium, !state.busy, Modifier.weight(1f).testTag("request-decline")) {
                state.mutate({ it.cancel(event.id) }) { state.showBanner("banner.requestDeclined") }
            }
        }
        if (past) Text(s("bookingPage.pastRequest"), color = Faint, fontSize = 11.5.sp)
    }
}

@Composable private fun RequestButton(label: String, foreground: Color, background: Color, weight: FontWeight, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Text(label, modifier.clip(CircleShape).background(background).clickable(enabled = enabled, onClick = onClick).padding(vertical = 11.dp),
        color = foreground, fontSize = 13.sp, fontWeight = weight, textAlign = TextAlign.Center, maxLines = 1)
}

/** Lets a child reach past its parent's horizontal padding, edge to edge. */
private fun Modifier.bleed(inset: Dp) = layout { measurable, constraints ->
    val extra = (inset * 2).roundToPx()
    val width = constraints.maxWidth + extra
    val placeable = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
    layout(constraints.maxWidth, placeable.height) { placeable.place(-inset.roundToPx(), 0) }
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
