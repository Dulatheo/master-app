package kz.masterapp.android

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

private fun segment(client: Client): Int {
    val inactive = client.lastVisitAt?.let { instant(it).isBefore(Instant.now().minus(90, ChronoUnit.DAYS)) } == true
    return if (inactive) 3 else if (client.visitCount >= 2) 2 else 1
}
private val segmentKeys = listOf("clients.filterAll", "clientSegment.new", "clientSegment.regular", "clientSegment.longTimeNoSee")
@Composable fun ClientsScreen(state: AppState) {
    LaunchedEffect(Unit) { state.loadClients() }
    var search by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableIntStateOf(0) }
    var adding by rememberSaveable { mutableStateOf(false) }
    val w = state.workspace!!
    val clients = w.clients.filter { client ->
        (client.name.contains(search, true) || client.phone.contains(search.filterNot(Char::isWhitespace))) && (filter == 0 || segment(client) == filter)
    }.sortedBy { it.name.lowercase() }
    val noClients = w.clients.isEmpty() && filter == 0 && search.isBlank()
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("clients.title"))
        Refreshable(state, Modifier.weight(1f)) {
            if (state.clientsLoading && !state.clientsLoaded) {
                Box(Modifier.fillMaxSize().testTag("clients-loading"), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Green)
                }
                return@Refreshable
            }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                if (noClients) {
                    item {
                        Column(Modifier.fillParentMaxHeight(0.85f).fillMaxWidth().padding(horizontal = 12.dp).testTag("clients-empty"),
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)) {
                            Heading(s("clients.emptyTitle"))
                            Text(s("clients.emptySubtitle"), color = Muted, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                            CompactAction(s("clients.addClient"), Modifier.testTag("clients-empty-add"), primary = true) { adding = true }
                        }
                    }
                    return@LazyColumn
                }
                item { Field(s("clients.searchPlaceholder"), search, { search = it }) }
                item {
                    Column { segmentKeys.chunked(2).forEachIndexed { row, keys ->
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { keys.forEachIndexed { col, key ->
                            val index = row * 2 + col
                            FilterChip(filter == index, { filter = index }, { Text(s(key), fontSize = 12.sp) })
                        } }
                    } }
                }
                if (clients.isEmpty()) item {
                    Column(Modifier.fillMaxWidth().padding(vertical = 36.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Heading(s("clients.noResults")); Hint(s("clients.noResultsHint"))
                        CompactAction(s("clients.clearFilters")) { search = ""; filter = 0 }
                    }
                }
                items(clients, key = { it.id }) { client ->
                    CardBlock(Modifier.fillMaxWidth().clickable { state.selectedClient = client.id; state.route = "client" }) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            ClientAvatar(client.name, 42)
                            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                Text(client.name, fontWeight = FontWeight.SemiBold)
                                Hint(client.phone)
                                if (client.blocked) Surface(
                                    modifier = Modifier.padding(top = 4.dp),
                                    color = MaterialTheme.colorScheme.errorContainer,
                                    shape = CircleShape,
                                ) {
                                    Text(s("clients.blockedStatus"), Modifier.padding(horizontal = 8.dp, vertical = 3.dp),
                                        color = MaterialTheme.colorScheme.onErrorContainer, style = MaterialTheme.typography.labelSmall)
                                }
                            }
                            Icon(Icons.Rounded.ChevronRight, null, tint = Muted)
                        }
                    }
                }
            }
        }
        if (!noClients) Box(Modifier.padding(horizontal = 18.dp, vertical = 10.dp)) { Action(s("addClient.title"), !state.busy) { adding = true } }
    }
    if (adding) AddClientDialog(state) { adding = false }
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
@Composable fun ClientDetail(state: AppState, allowBooking: Boolean = true, onBack: () -> Unit = { state.route = "main" }) {
    BackHandler { onBack() }
    val clientId = state.selectedClient
    LaunchedEffect(clientId) { state.loadClients(); if (clientId != null) state.loadClientVisits(clientId) }
    val client = state.workspace!!.clients.find { it.id == clientId }
    if (client == null) {
        if (state.clientsLoaded) LaunchedEffect(Unit) { state.route = "main" }
        else Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Green) }
        return
    }
    var confirmBlock by remember { mutableStateOf(false) }
    val events = state.workspace!!.events.filter { it.clientId == client.id && it.kind == "booking" }
    val next = events.filter { it.active && instant(it.end) > Instant.now() }.minByOrNull { instant(it.start) }
    val context = LocalContext.current
    fun contact(url: String) {
        try { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } catch (e: ActivityNotFoundException) { state.error = ApiFailure(key = "clients.contactUnavailableMessage") }
    }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(client.name, leading = { ToolbarAction(Icons.AutoMirrored.Rounded.ArrowBack, s("registration.back")) { onBack() } }, trailing = { if (allowBooking) CompactAction(s("clients.book")) { state.openBooking(client) } })
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item {
                Column(Modifier.fillMaxWidth().padding(vertical = 10.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    ClientAvatar(client.name, 76); Title(client.name); Hint(client.phone)
                    Surface(color = Mint, shape = CircleShape) { Text(s(segmentKeys[segment(client)]), Modifier.padding(horizontal = 14.dp, vertical = 6.dp), color = Green, fontSize = 12.sp) }
                }
            }
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CompactAction(s("clients.whatsApp"), Modifier.weight(1f), primary = true) { contact("https://wa.me/${client.phone.filter(Char::isDigit)}") }
                    CompactAction(s("clients.call"), Modifier.weight(1f)) { contact("tel:${client.phone}") }
                    Button({ confirmBlock = true }, Modifier.weight(1f).heightIn(min = 48.dp), enabled = !state.busy,
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error, contentColor = MaterialTheme.colorScheme.onError),
                        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 10.dp)) {
                        Text(s(if (client.blocked) "clients.unblockShort" else "clients.blockShort"), maxLines = 1, softWrap = false, style = MaterialTheme.typography.labelSmall)
                    }
                }
            }
            if (next != null) item { CardBlock(Modifier.fillMaxWidth(), color = Mint) {
                SectionLabel(s("clients.upcomingVisit"))
                next.workplace?.let { Hint(it.label) }
                Text("${dateLabel(dayOf(next.start).toString(), LocalLanguage.current)} · ${timeOf(next.start)} · ${next.services.joinToString { it.name }}", fontWeight = FontWeight.SemiBold)
            } }
            if (client.note.isNotBlank()) item { CardBlock(Modifier.fillMaxWidth()) { SectionLabel(s("clients.note")); Text(client.note) } }
            if (client.blocked) item { Hint(s("clients.blocked")) }
            item { Heading(s("android.clientBookings")) }
            if (events.isEmpty()) item { Hint(s("backend.noAppointments")) }
            items(events.sortedByDescending { instant(it.start) }, key = { it.id }) { event ->
                CardBlock(Modifier.fillMaxWidth()) {
                    Heading(event.services.joinToString { it.name })
                    Hint("${dateLabel(dayOf(event.start).toString(), LocalLanguage.current)} · ${timeOf(event.start)}")
                    Text(money(event.cost))
                    event.workplace?.let { Hint(it.label) }
                    if (event.status != "scheduled") Hint(s(if (event.status == "pending") "bookingPage.pending" else "backend.cancelled"))
                }
            }
        }
    }
    if (confirmBlock) Confirm(s(if (client.blocked) "clients.unblockQuestion" else "clients.blockQuestion"),
        s(if (client.blocked) "clients.unblockHint" else "clients.blockHint"),
        s(if (client.blocked) "clients.unblock" else "clients.block"), { confirmBlock = false }) {
        confirmBlock = false
        state.mutate({ it.blockClient(client.id, !client.blocked) })
    }
}
