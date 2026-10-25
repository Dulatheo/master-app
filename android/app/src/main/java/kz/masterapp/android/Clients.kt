package kz.masterapp.android

import androidx.compose.material.icons.automirrored.rounded.Notes
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.focus.focusRequester
import androidx.compose.foundation.border
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.Instant
import java.time.temporal.ChronoUnit

/** Chips: everyone not blocked, one group, or the blocked clients. */
private val clientFilters = listOf("all", "new", "regular", "lapsed", "blocked")

/**
 * Client roster (design "Клиенты"): group chips with counts, the selected group's
 * rule with a link to "Группы клиентов", and rows with each client's group.
 * The top bar keeps the app's common header.
 */
@Composable fun ClientsScreen(state: AppState) {
    LaunchedEffect(Unit) { state.loadClients() }
    var search by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableStateOf("all") }
    var adding by rememberSaveable { mutableStateOf(false) }
    var pickingContact by rememberSaveable { mutableStateOf(false) }
    var picked by remember { mutableStateOf<DevicePhone?>(null) }
    val w = state.workspace!!
    val query = search.trim()
    val digits = query.filter(Char::isDigit)
    val clients = w.clients.filter { client ->
        val inFilter = when (filter) { "all" -> !client.blocked; "blocked" -> client.blocked; else -> !client.blocked && client.group == filter }
        inFilter && (query.isEmpty() || client.name.contains(query, true) || (digits.isNotEmpty() && query.none(Char::isLetter) && client.phone.filter(Char::isDigit).contains(digits)))
    }
    val counts = state.clientGroupCounts
    fun count(key: String) = counts?.of(key) ?: when (key) {
        "all" -> w.clients.count { !it.blocked }; "blocked" -> w.clients.count { it.blocked }
        else -> w.clients.count { !it.blocked && it.group == key }
    }
    val noClients = w.clients.isEmpty() && filter == "all" && search.isBlank()
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("clients.title"), trailing = {
            IconButton({ pickingContact = true }, Modifier.testTag("clients-from-contacts"), enabled = !state.busy) {
                Icon(painterResource(R.drawable.ic_contact_import), s("clients.fromContacts"), tint = LocalContentColor.current)
            }
            ToolbarAction(Icons.Rounded.Add, s("addClient.title"), !state.busy) { adding = true }
        })
        Refreshable(state, Modifier.weight(1f), onRefresh = { state.loadClients() }) {
            if (state.clientsLoading && !state.clientsLoaded) {
                Box(Modifier.fillMaxSize().testTag("clients-loading"), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Green)
                }
                return@Refreshable
            }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                if (noClients) {
                    item {
                        Column(Modifier.fillParentMaxHeight(0.85f).fillMaxWidth().padding(horizontal = 30.dp).testTag("clients-empty"),
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)) {
                            Heading(s("clients.emptyTitle"))
                            Text(s("clients.emptySubtitle"), color = Muted, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                            CompactAction(s("clients.addClient"), Modifier.testTag("clients-empty-add"), primary = true) { adding = true }
                        }
                    }
                    return@LazyColumn
                }
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(s("clients.subtitle", plural("client", count("all")), count("new")), Modifier.padding(horizontal = 20.dp),
                            color = Muted, fontSize = 12.5.sp)
                        SearchPill(search) { search = it }
                        Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp).testTag("client-filters"),
                            horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                            clientFilters.forEach { key ->
                                FilterPill(if (key == "all") s("clients.filterAll") else s("clientGroups.$key"), count(key),
                                    if (key == "all") null else groupStyle(key).dot, filter == key) { filter = key }
                            }
                        }
                        GroupRule(state, filter)
                    }
                }
                if (clients.isEmpty()) item {
                    Text(s("clients.noResults"), Modifier.fillMaxWidth().padding(vertical = 56.dp).testTag("clients-no-results"), color = Faint,
                        fontSize = 14.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
                items(clients, key = { it.id }) { client ->
                    ClientRow(client, showStatus = filter == "all" || filter == "blocked") { state.selectedClient = client.id; state.route = "client" }
                }
            }
        }
    }
    if (adding) AddClientDialog(state) { adding = false }
    // The contact list closes first; the confirmation sheet then shows the chosen contact.
    if (pickingContact) DeviceContactsDialog(onDismiss = { pickingContact = false }) { picked = it; pickingContact = false }
    picked?.let { contact -> AddContactSheet(state, contact) { picked = null; search = ""; filter = "all" } }
}

private val Faint = Color(0xFF9AA2AA)
private val ChipText = Color(0xFF5B646D)

@Composable private fun SearchPill(value: String, onChange: (String) -> Unit) {
    Row(Modifier.padding(horizontal = 16.dp).fillMaxWidth().height(46.dp).clip(CircleShape).background(Color.White).padding(horizontal = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Search, null, Modifier.size(18.dp), tint = Faint)
        Box(Modifier.weight(1f)) {
            if (value.isEmpty()) Text(s("clients.searchPlaceholder"), color = Faint, fontSize = 14.sp)
            androidx.compose.foundation.text.BasicTextField(value, onChange, Modifier.fillMaxWidth().testTag("clients-search"), singleLine = true,
                textStyle = androidx.compose.ui.text.TextStyle(color = Ink, fontSize = 14.sp), cursorBrush = androidx.compose.ui.graphics.SolidColor(Green))
        }
        if (value.isNotEmpty()) Box(Modifier.size(20.dp).clip(CircleShape).background(Color(0xFFDFE5E2)).clickable { onChange("") }, contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Close, s("clients.clearFilters"), Modifier.size(12.dp), tint = ChipText)
        }
    }
}

@Composable private fun FilterPill(label: String, count: Int, dot: Color?, selected: Boolean, onClick: () -> Unit) {
    Row(Modifier.clip(CircleShape).background(if (selected) Green else Color.White).clickable(onClick = onClick).padding(horizontal = 13.dp, vertical = 8.dp)
        .testTag("filter-$label"), horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
        dot?.let { Box(Modifier.size(7.dp).clip(CircleShape).background(if (selected) Color.White else it)) }
        Text(label, color = if (selected) Color.White else ChipText, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        Text("$count", color = (if (selected) Color.White else ChipText).copy(alpha = .7f), fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
    }
}

/** The selected group's rule from the saved thresholds, with "Изменить" leading to the group settings. */
@Composable private fun GroupRule(state: AppState, filter: String) {
    if (filter == "all") return
    val g = state.clientGroups
    val text = when (filter) {
        "new" -> s("clients.ruleNew", plural("day", g.newDays))
        "regular" -> s("clients.ruleRegular", g.regularVisits, plural("day", g.regularDays))
        "lapsed" -> s("clients.ruleLapsed", plural("day", g.lapsedDays))
        else -> s("clients.ruleBlocked")
    }
    val style = groupStyle(filter)
    Row(Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(style.fill).padding(horizontal = 14.dp, vertical = 10.dp)
        .testTag("group-rule"), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f), color = style.text, fontSize = 12.5.sp, lineHeight = 17.sp)
        if (filter != "blocked") Text(s("clients.ruleEdit"), Modifier.clickable { state.tab = 4; state.groupsScreen = true }.testTag("group-rule-edit"),
            color = style.text, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline)
    }
}

@Composable private fun ClientRow(client: Client, showStatus: Boolean, onClick: () -> Unit) {
    val locale = java.util.Locale.forLanguageTag(LocalLanguage.current)
    fun short(at: String) = dayOf(at).format(java.time.format.DateTimeFormatter.ofPattern("d MMM", locale)).replace(".", "")
    val meta = when {
        client.visitCount == 0 || client.lastVisitAt == null -> s("clients.noVisitsYet")
        client.visitCount == 1 -> s("clients.metaFirst", plural("visit", 1), short(client.firstVisitAt ?: client.lastVisitAt!!))
        else -> s("clients.metaLast", plural("visit", client.visitCount), short(client.lastVisitAt!!))
    }
    val initials = client.name.trim().split(Regex("\\s+")).take(2).mapNotNull { it.firstOrNull()?.uppercaseChar() }.joinToString("")
    Row(Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Color.White).clickable(onClick = onClick)
        .padding(horizontal = 14.dp, vertical = 11.dp).testTag("client-${client.id}"), horizontalArrangement = Arrangement.spacedBy(13.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(44.dp).clip(RoundedCornerShape(15.dp)).background(if (client.blocked) Color(0xFFF2F2F2) else Color(0xFFEEF6F3)), contentAlignment = Alignment.Center) {
            Text(initials, color = if (client.blocked) Faint else Green, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(client.name, color = if (client.blocked) Muted else Ink, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            Text(meta, color = Muted, fontSize = 12.5.sp, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        }
        // Inside a group every row shares it, so the pill shows only under All and Blocked.
        val status = (if (client.blocked) "blocked" else client.group)?.takeIf { showStatus }
        // The discount sits under the group pill, so the name keeps its width.
        if (status != null || client.discount != null) Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (status != null) {
                val style = groupStyle(status)
                Row(Modifier.clip(CircleShape).background(style.fill).padding(horizontal = 9.dp, vertical = 4.dp).testTag("status-$status"),
                    horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(6.dp).clip(CircleShape).background(style.dot))
                    Text(s(if (status == "blocked") "clients.blockedStatus" else "clientSegment.${if (status == "lapsed") "longTimeNoSee" else status}"),
                        color = style.text, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                }
            }
            client.discount?.let { DiscountBadge(it.badge(), Modifier.testTag("discount-badge-${client.id}")) }
        }
    }
}
@Composable private fun ClientAvatar(name: String, size: Int) {
    val initials = name.trim().split(Regex("\\s+")).take(2).mapNotNull { it.firstOrNull()?.uppercaseChar() }.joinToString("")
    Box(Modifier.size(size.dp).background(Green, CircleShape), contentAlignment = Alignment.Center) { Text(initials, color = Color.White, fontWeight = FontWeight.Bold, fontSize = (size / 3).sp) }
}
@Composable fun AddClientDialog(state: AppState, onDismiss: () -> Unit) {
    var client by remember { mutableStateOf(Client()) }
    AlertDialog(onDismissRequest = { if (!state.busy) onDismiss() }, title = { Text(s("addClient.title")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) { ClientFields(client) { client = it } }
    }, confirmButton = { TextButton({ state.mutate({ it.createClient(client.copy(name = client.name.trim(), phone = normalizePhone(client.phone)!!)) }, onDismiss) }, enabled = !state.busy && client.name.isNotBlank() && normalizePhone(client.phone) != null) { Text(s("addClient.save")) } }, dismissButton = { TextButton(onDismiss, enabled = !state.busy) { Text(s("addClient.cancel")) } })
}
/**
 * Client card (design "Карточка клиента"): contact and group, the next visit, an editable
 * note, totals over completed visits, and the visit history with "Repeat". The top bar
 * keeps the app's common header; "•••" opens the system dropdown menu.
 */
@Composable fun ClientDetail(state: AppState, allowBooking: Boolean = true, onBack: () -> Unit = { state.route = "main" }) {
    BackHandler { onBack() }
    val clientId = state.selectedClient
    LaunchedEffect(clientId) { if (clientId != null) { state.loadClientCard(clientId); state.loadClientVisits(clientId) } }
    val client = state.workspace!!.clients.find { it.id == clientId }
    if (client == null) {
        if (state.clientsLoaded) LaunchedEffect(Unit) { state.route = "main" }
        else Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Green) }
        if (clientId != null && !state.clientsLoaded) LaunchedEffect(Unit) { state.loadClients() }
        return
    }
    val card = state.clientCard?.takeIf { it.client.id == client.id }
    val canBook = allowBooking && !client.blocked
    var confirmBlock by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var editingDiscount by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var detail by remember { mutableStateOf<String?>(null) }
    val events = state.workspace!!.events.filter { it.clientId == client.id && it.kind == "booking" }
    val next = card?.next?.let { n -> events.firstOrNull { it.id == n.id } ?: n }?.takeIf { it.active }
        ?: events.filter { it.active && instant(it.end) > Instant.now() }.minByOrNull { instant(it.start) }
    val context = LocalContext.current
    fun contact(url: String) {
        try { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } catch (e: ActivityNotFoundException) { state.error = ApiFailure(key = "clients.contactUnavailableMessage") }
    }
    fun setBlocked(blocked: Boolean) = state.mutate({ it.blockClient(client.id, blocked) }) {
        state.showBanner(if (blocked) "banner.clientBlocked" else "banner.clientUnblocked"); state.loadClientCard(client.id)
    }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(client.name, leading = { ToolbarAction(Icons.AutoMirrored.Rounded.ArrowBack, s("registration.back")) { onBack() } }, trailing = {
            Box {
                ToolbarAction(Icons.Rounded.MoreVert, s("clientCard.edit")) { menu = true }
                DropdownMenu(menu, { menu = false }, Modifier.testTag("client-menu")) {
                    if (canBook) DropdownMenuItem({ Text(s("clientCard.bookMenu")) }, { menu = false; state.openBooking(client) },
                        leadingIcon = { Icon(Icons.Rounded.CalendarMonth, null) })
                    DropdownMenuItem({ Text(s("clientCard.edit")) }, { menu = false; editing = true }, leadingIcon = { Icon(Icons.Rounded.Edit, null) })
                    DropdownMenuItem({ Text(s(if (client.discount == null) "discount.menuAdd" else "discount.menuEdit"), color = DiscountText) },
                        { menu = false; editingDiscount = true }, leadingIcon = { PriceTagIcon(size = 18.dp) }, modifier = Modifier.testTag("menu-discount"))
                    if (client.blocked) DropdownMenuItem({ Text(s("clients.unblock"), color = Color(0xFF0B7A58)) }, { menu = false; setBlocked(false) },
                        leadingIcon = { Icon(Icons.Rounded.LockOpen, null, tint = Color(0xFF0B7A58)) })
                    else DropdownMenuItem({ Text(s("clients.block"), color = BlockedRed) }, { menu = false; confirmBlock = true },
                        leadingIcon = { Icon(Icons.Rounded.Block, null, tint = BlockedRed) }, modifier = Modifier.testTag("menu-block"))
                }
            }
        })
        Refreshable(state, Modifier.weight(1f), onRefresh = { state.loadClientCard(client.id); state.loadClientVisits(client.id) }) {
            LazyColumn(Modifier.fillMaxSize().testTag("client-card"), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                item { CardHeader(client) }
                item {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CardPill(s("clients.whatsApp"), Color.White, Green, Modifier.weight(1f)) { contact("https://wa.me/${client.phone.filter(Char::isDigit)}") }
                        CardPill(s("clients.call"), Color(0xFF0B7A58), Color.White, Modifier.weight(1f)) { contact("tel:${client.phone}") }
                    }
                }
                if (client.blocked) item {
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Color(0xFFFBEAE3)).padding(horizontal = 16.dp, vertical = 13.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(s("clientCard.blockedBanner"), Modifier.weight(1f), color = Color(0xFF8F3F20), fontSize = 13.sp)
                        Text(s("clients.unblockShort"), Modifier.clickable(enabled = !state.busy) { setBlocked(false) }, color = BlockedRed, fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold, textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline)
                    }
                }
                item { NextVisit(next, card != null, canBook, { detail = it.id }) { state.openBooking(client) } }
                item { NoteCard(state, client, card?.client?.note ?: client.note) }
                client.discount?.let { discount -> item { DiscountCard(discount) { editingDiscount = true } } }
                card?.stats?.takeIf { it.visitCount > 0 }?.let { stats -> item { StatsCard(stats) } }
                item { VisitHistory(state, events, canBook, { detail = it.id }) { state.openBooking(client, services = state.repeatServices(it)) } }
            }
        }
    }
    if (confirmBlock) Confirm(s("clients.blockQuestion"), s("clients.blockHint"), s("clients.block"), { confirmBlock = false }) {
        confirmBlock = false; setBlocked(true)
    }
    if (editing) ClientEditDialog(state, client) { editing = false }
    if (editingDiscount) ClientDiscountSheet(state, client) { editingDiscount = false }
    events.firstOrNull { it.id == detail }?.let { event -> AppointmentSheet(state, event) { detail = null } }
}

private val BlockedRed = Color(0xFFB0532F)
private val Label = Color(0xFF5B646D)
private val Line = Color(0xFFEEF2F0)
private val RowLine = Color(0xFFF1F5F3)

@Composable private fun CardHeader(client: Client) {
    val initials = client.name.trim().split(Regex("\\s+")).take(2).mapNotNull { it.firstOrNull()?.uppercaseChar() }.joinToString("")
    Row(Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, top = 14.dp, bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(64.dp).clip(RoundedCornerShape(22.dp)).background(if (client.blocked) Color(0xFFF2F2F2) else Color(0xFFEEF6F3)), contentAlignment = Alignment.Center) {
            Text(initials, color = if (client.blocked) Faint else Green, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(client.name, color = Ink, fontSize = 21.sp, fontWeight = FontWeight.Bold)
            Text(requestPhone(client.phone), color = Muted, fontSize = 13.sp)
            val status = if (client.blocked) "blocked" else client.group
            if (status != null || client.discount != null) Row(Modifier.padding(top = 5.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically) {
                if (status != null) {
                    val style = groupStyle(status)
                    Text(s(if (status == "blocked") "clients.blockedStatus" else "clientSegment.${if (status == "lapsed") "longTimeNoSee" else status}"),
                        Modifier.clip(CircleShape).background(style.fill).padding(horizontal = 10.dp, vertical = 4.dp).testTag("card-status-$status"),
                        color = style.text, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                }
                client.discount?.let { DiscountBadge(it.badge(), Modifier.testTag("card-discount-badge")) }
            }
        }
    }
}

@Composable private fun CardPill(label: String, foreground: Color, background: Color, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Text(label, modifier.clip(CircleShape).background(background).clickable(onClick = onClick).padding(vertical = 13.dp),
        color = foreground, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
}

@Composable private fun Eyebrow(text: String) =
    Text(text.uppercase(), color = Faint, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)

private fun locale(language: String) = java.util.Locale.forLanguageTag(language)

/** "21 авг", with the year when it isn't this year and [year] is set. */
@Composable private fun shortDay(at: String, year: Boolean): String {
    val day = dayOf(at)
    val pattern = if (year && day.year != today().year) "d MMM yyyy" else "d MMM"
    return day.format(java.time.format.DateTimeFormatter.ofPattern(pattern, locale(LocalLanguage.current))).replace(".", "")
}

@Composable private fun NextVisit(next: Event?, loaded: Boolean, canBook: Boolean, open: (Event) -> Unit, book: () -> Unit) {
    if (next != null) {
        val language = LocalLanguage.current
        val day = dayOf(next.start)
        val weekday = day.format(java.time.format.DateTimeFormatter.ofPattern("EEE", locale(language))).replace(".", "").let { if (language == "en") it else it.lowercase() }
        val date = day.format(java.time.format.DateTimeFormatter.ofPattern("d MMMM", locale(language)))
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).clickable { open(next) }.padding(horizontal = 18.dp, vertical = 15.dp)
            .testTag("card-next")) {
            Eyebrow(s("clientCard.upcoming"))
            Text("$weekday, $date · ${timeOf(next.start)} – ${timeOf(next.end)}", Modifier.padding(top = 7.dp), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
            Row(Modifier.fillMaxWidth().padding(top = 9.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(serviceTint(next.services.firstOrNull())))
                Text(next.services.joinToString(" + ") { it.name }, Modifier.weight(1f), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.Medium, maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                Text(money(next.cost), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            }
            next.workplace?.let { Text(it.label, Modifier.padding(top = 5.dp), color = Muted, fontSize = 12.5.sp) }
        }
    } else if (loaded) {
        Row(Modifier.fillMaxWidth().dashedBorder(Color(0xFFCFDAD5), 22.dp).padding(start = 18.dp, end = 16.dp, top = 14.dp, bottom = 14.dp).testTag("card-no-next"),
            verticalAlignment = Alignment.CenterVertically) {
            Text(s("clientCard.noUpcoming"), Modifier.weight(1f), color = Muted, fontSize = 14.sp)
            if (canBook) Text(s("clientCard.book"), Modifier.clip(CircleShape).background(Mint).clickable(onClick = book).padding(horizontal = 14.dp, vertical = 9.dp),
                color = Color(0xFF0B7A58), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable private fun NoteCard(state: AppState, client: Client, note: String) {
    var editing by remember { mutableStateOf(false) }
    var draft by remember { mutableStateOf("") }
    var expanded by remember { mutableStateOf(false) }
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    val text = note.trim()
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White)
        .clickable(enabled = !editing) { draft = text; editing = true }.padding(horizontal = 18.dp, vertical = 15.dp).testTag("card-note")) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { Eyebrow(s("clientCard.note")) }
            Icon(Icons.Rounded.Edit, null, Modifier.size(16.dp), tint = Faint)
        }
        if (editing) {
            LaunchedEffect(Unit) { focus.requestFocus() }
            androidx.compose.foundation.text.BasicTextField(draft, { draft = it }, Modifier.padding(top = 10.dp).fillMaxWidth().heightIn(min = 128.dp)
                .clip(RoundedCornerShape(14.dp)).background(Color(0xFFF6F9F8)).padding(horizontal = 14.dp, vertical = 12.dp).focusRequester(focus).testTag("note-field"),
                textStyle = androidx.compose.ui.text.TextStyle(color = Ink, fontSize = 14.sp, lineHeight = 20.sp), cursorBrush = androidx.compose.ui.graphics.SolidColor(Green))
            Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CardPill(s("clientCard.cancel"), Label, Soft, Modifier.weight(1f)) { editing = false }
                CardPill(s("clientCard.save"), Color.White, Green, Modifier.weight(1f).testTag("note-save")) {
                    if (!state.busy) state.updateClient(client.id, ClientUpdate(client.name, client.phone, draft.trim()), "banner.noteSaved") { editing = false }
                }
            }
        } else if (text.isEmpty()) {
            Text(s("clientCard.notePlaceholder"), Modifier.padding(top = 7.dp), color = Faint, fontSize = 14.sp, lineHeight = 20.sp)
        } else {
            var overflow by remember { mutableStateOf(false) }
            Text(text, Modifier.padding(top = 7.dp), color = Ink, fontSize = 14.sp, lineHeight = 20.sp, maxLines = if (expanded) Int.MAX_VALUE else 4,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, onTextLayout = { if (!expanded) overflow = it.hasVisualOverflow })
            if (overflow && !expanded) Text(s("clientCard.more"), Modifier.padding(top = 4.dp).clickable { expanded = true }, color = Green, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable private fun StatsCard(stats: ClientCardStats) {
    fun grouped(value: Long) = money(value).removeSuffix(" ₸")
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(start = 8.dp, end = 8.dp, top = 16.dp, bottom = 14.dp).testTag("card-stats")) {
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
            Stat("${stats.visitCount}", visitWord(stats.visitCount), Modifier.weight(1f))
            Box(Modifier.width(1.dp).fillMaxHeight().background(Line))
            Stat(grouped(stats.totalMinor), s("clientCard.sum"), Modifier.weight(1f))
            Box(Modifier.width(1.dp).fillMaxHeight().background(Line))
            Stat(grouped(Math.round(stats.averageMinor / 10_000.0) * 10_000), s("clientCard.average"), Modifier.weight(1f))
        }
        Column(Modifier.padding(start = 10.dp, end = 10.dp, top = 14.dp)) {
            HorizontalDivider(color = Line)
            Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                val weeks = stats.intervalWeeks
                if (weeks != null && stats.topService != null) Text(
                    (if (weeks == 1) s("clientCard.everyWeek") else s("clientCard.everyWeeks", plural("week", weeks))) + s("clientCard.topService", stats.topService!!),
                    color = Label, fontSize = 13.sp, lineHeight = 18.sp)
                stats.firstVisitAt?.let { first ->
                    Text(s("clientCard.firstVisit", shortDay(first, true)) + (if (stats.visitCount > 1) stats.lastVisitAt?.let { s("clientCard.lastVisit", shortDay(it, true)) } ?: "" else ""),
                        color = Faint, fontSize = 11.5.sp)
                }
            }
        }
    }
}

@Composable private fun visitWord(value: Int): String {
    val form = if (LocalLanguage.current == "en") { if (value == 1) "One" else "Many" } else when {
        value % 100 in 11..14 -> "Many"; value % 10 == 1 -> "One"; value % 10 in 2..4 -> "Few"; else -> "Many"
    }
    return s("clientCard.visitWord$form")
}

@Composable private fun Stat(value: String, label: String, modifier: Modifier) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(value, color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        Text(label, color = Faint, fontSize = 11.sp, fontWeight = FontWeight.Medium, maxLines = 1)
    }
}

/** Past visits: completed, missed, and cancellations whose time has come. */
@Composable private fun VisitHistory(state: AppState, events: List<Event>, canBook: Boolean, open: (Event) -> Unit, repeat: (Event) -> Unit) {
    val now = Instant.now()
    val past = events.filter { it.status != "pending" }.filter {
        when (it.appointmentStatus(now)) {
            AppointmentStatus.DONE, AppointmentStatus.NO_SHOW -> true
            AppointmentStatus.CANCELLED -> instant(it.start) <= now
            else -> false
        }
    }.sortedByDescending { instant(it.start) }
    var filter by remember { mutableStateOf("all") }
    var showAll by remember { mutableStateOf(false) }
    fun matches(e: Event, f: String) = when (f) {
        "cancelled" -> e.status == "cancelled"; "no_show" -> e.status == "no_show"; "notes" -> e.note.isNotBlank(); else -> true
    }
    val filtered = past.filter { matches(it, filter) }
    val shown = if (showAll) filtered else filtered.take(5)
    Column {
        Row(Modifier.fillMaxWidth().padding(start = 6.dp, end = 6.dp, top = 10.dp, bottom = 8.dp), verticalAlignment = Alignment.Bottom) {
            Text(s("clientCard.history"), Modifier.weight(1f), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
            if (past.isNotEmpty()) Text("${past.size}", color = Faint, fontSize = 13.sp, fontWeight = FontWeight.Medium)
        }
        if (past.isNotEmpty()) Row(Modifier.padding(bottom = 10.dp).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf("all" to "clientCard.filterAll", "cancelled" to "clientCard.filterCancelled", "no_show" to "clientCard.filterNoShow",
                "notes" to "clientCard.filterNotes").forEach { (key, label) ->
                val selected = filter == key
                Row(Modifier.clip(CircleShape).background(if (selected) Ink else Color.White).clickable { filter = key; showAll = false }
                    .padding(horizontal = 13.dp, vertical = 7.dp).testTag("history-$key"), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(s(label), color = if (selected) Color.White else Label, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Text("${past.count { matches(it, key) }}", color = (if (selected) Color.White else Label).copy(alpha = .7f), fontSize = 12.sp)
                }
            }
        }
        if (filtered.isEmpty()) {
            Text(s(when (filter) { "cancelled" -> "clientCard.emptyCancelled"; "no_show" -> "clientCard.emptyNoShow"; "notes" -> "clientCard.emptyNotes"; else -> "clientCard.empty" }),
                Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(24.dp).testTag("history-empty"),
                color = Faint, fontSize = 14.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        } else Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 16.dp, vertical = 2.dp)) {
            shown.forEachIndexed { index, event ->
                if (index > 0) HorizontalDivider(color = RowLine)
                HistoryRow(event, canBook, open, repeat)
            }
            if (filtered.size > 5) {
                HorizontalDivider(color = RowLine)
                Text(if (showAll) s("clientCard.collapse") else s("clientCard.showAll", filtered.size), Modifier.fillMaxWidth().clickable { showAll = !showAll }
                    .padding(vertical = 13.dp).testTag("history-more"), color = Green, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold,
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
        }
    }
}

@Composable private fun HistoryRow(event: Event, canBook: Boolean, open: (Event) -> Unit, repeat: (Event) -> Unit) {
    val status = event.appointmentStatus()
    val off = status.off
    val day = dayOf(event.start)
    Column(Modifier.fillMaxWidth().clickable { open(event) }.padding(vertical = 12.dp).testTag("history-${event.id}")) {
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.widthIn(min = 48.dp)) {
                Text(shortDay(event.start, false), color = Ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                if (day.year != today().year) Text("${day.year}", color = Faint, fontSize = 11.sp)
            }
            Box(Modifier.width(3.dp).fillMaxHeight().clip(RoundedCornerShape(2.dp)).background(if (off) OffBar else serviceTint(event.services.firstOrNull())))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(event.services.joinToString(" + ") { it.name }, color = if (off) Label else Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                Text(money(event.cost), color = Muted, fontSize = 12.5.sp,
                    textDecoration = if (off) androidx.compose.ui.text.style.TextDecoration.LineThrough else null)
            }
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                val (label, fill, text) = when (status) {
                    AppointmentStatus.CANCELLED -> Triple(s("history.statusCancelled"), Color(0xFFF1F3F5), Muted)
                    AppointmentStatus.NO_SHOW -> Triple(s("history.statusNoShow"), Color(0xFFFBEAE3), BlockedRed)
                    else -> Triple(s("clientCard.statusDone"), Mint, Color(0xFF0B7A58))
                }
                Text(label, Modifier.clip(CircleShape).background(fill).padding(horizontal = 9.dp, vertical = 4.dp), color = text, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                if (status == AppointmentStatus.DONE && canBook) Text(s("clientCard.repeat"),
                    Modifier.clip(CircleShape).border(1.dp, Color(0xFFCFE5DA), CircleShape).clickable { repeat(event) }.padding(horizontal = 9.dp, vertical = 4.dp)
                        .testTag("repeat-${event.id}"), color = Color(0xFF0B7A58), fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
        }
        // Icon under the date column, text aligned with the service name.
        if (event.note.isNotBlank()) Row(Modifier.padding(top = 6.dp).testTag("history-note-${event.id}"), verticalAlignment = Alignment.Top) {
            Box(Modifier.width(61.dp).padding(top = 2.dp, end = 8.dp), contentAlignment = Alignment.TopEnd) {
                Icon(Icons.AutoMirrored.Rounded.Notes, null, Modifier.size(13.dp), tint = Faint)
            }
            Text(event.note.trim(), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp,
                fontStyle = androidx.compose.ui.text.font.FontStyle.Italic, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        }
    }
}

/** "Изменить данные": name, phone and note, full screen like the other editors. */
@Composable private fun ClientEditDialog(state: AppState, client: Client, onDismiss: () -> Unit) {
    var draft by remember { mutableStateOf(client.copy(phone = contactPhoneFormat(client.phone))) }
    val phone = normalizePhone(draft.phone)
    androidx.compose.ui.window.Dialog({ if (!state.busy) onDismiss() }, androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Soft) {
            Column(Modifier.safeDrawingPadding().imePadding()) {
                PageTop(s("clientCard.editTitle"), { if (!state.busy) onDismiss() }) {
                    TextButton({ state.updateClient(client.id, ClientUpdate(draft.name.trim(), phone!!, draft.note.trim()), "banner.clientUpdated", onDismiss) },
                        enabled = !state.busy && draft.name.isNotBlank() && phone != null, modifier = Modifier.testTag("edit-save")) { Text(s("clientCard.save")) }
                }
                Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) { ClientFields(draft) { draft = it } }
            }
        }
    }
}

/** "Персональная скидка" in the client card: between the note and the totals; tap to edit. */
@Composable private fun DiscountCard(discount: kz.masterapp.core.ClientDiscount, onEdit: () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).clickable(onClick = onEdit)
        .padding(horizontal = 18.dp, vertical = 15.dp).testTag("client-discount"), horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically) {
        val badge = discount.badge()
        Box(Modifier.size(64.dp, 52.dp).clip(RoundedCornerShape(16.dp)).background(DiscountFill), contentAlignment = Alignment.Center) {
            Text(badge, color = DiscountText, fontSize = if (badge.length <= 4) 21.sp else 15.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(s("discount.title").uppercase(), color = Faint, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)
            if (discount.note.isNotBlank()) Text(discount.note, Modifier.padding(top = 3.dp), color = Ink, fontSize = 14.sp)
            Text(s("discount.allServices"), color = Faint, fontSize = 12.sp)
        }
        Icon(Icons.Rounded.Edit, null, Modifier.size(16.dp), tint = Faint)
    }
}
