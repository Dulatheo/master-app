package kz.masterapp.android.features.clients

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
import kz.masterapp.android.*
import kz.masterapp.android.R
import kz.masterapp.android.shared.AppRouter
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
@Composable fun ClientsScreen(dependencies: AppDependencies) {
    val vm = clientsViewModel(dependencies)
    val router = dependencies.router
    LaunchedEffect(Unit) { vm.load() }
    var search by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableStateOf("all") }
    var adding by rememberSaveable { mutableStateOf(false) }
    var pickingContact by rememberSaveable { mutableStateOf(false) }
    var picked by remember { mutableStateOf<DevicePhone?>(null) }
    // Another screen asked for a group (the report's "haven't visited lately").
    LaunchedEffect(router.clientsFilter) { router.clientsFilter?.let { filter = it; search = ""; router.clientsFilter = null } }
    val clients = vm.visibleClients(filter, search)
    fun count(key: String) = vm.count(key)
    val noClients = vm.showsNoClients(filter, search)
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("clients.title"), trailing = {
            IconButton({ pickingContact = true }, Modifier.testTag("clients-from-contacts"), enabled = !vm.busy) {
                Icon(painterResource(R.drawable.ic_contact_import), s("clients.fromContacts"), tint = LocalContentColor.current)
            }
            ToolbarAction(Icons.Rounded.Add, s("addClient.title"), !vm.busy) { adding = true }
        })
        Refreshable(dependencies.session, Modifier.weight(1f), onRefresh = { vm.load() }) {
            if (vm.loading && !vm.loaded) {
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
                        GroupRule(router, vm, filter)
                    }
                }
                if (clients.isEmpty()) item {
                    Text(s("clients.noResults"), Modifier.fillMaxWidth().padding(vertical = 56.dp).testTag("clients-no-results"), color = Faint,
                        fontSize = 14.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
                items(clients, key = { it.id }) { client ->
                    ClientRow(client, showStatus = filter == "all" || filter == "blocked") { router.openClient(client.id) }
                }
            }
        }
    }
    if (adding) AddClientDialog(vm) { adding = false }
    // The contact list closes first; the confirmation sheet then shows the chosen contact.
    if (pickingContact) DeviceContactsDialog(onDismiss = { pickingContact = false }) { picked = it; pickingContact = false }
    picked?.let { contact -> AddContactSheet(vm, contact) { picked = null; search = ""; filter = "all" } }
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
@Composable private fun GroupRule(router: AppRouter, vm: ClientsViewModel, filter: String) {
    if (filter == "all") return
    val g = vm.groups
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
        if (filter != "blocked") Text(s("clients.ruleEdit"), Modifier.clickable { router.openGroupsFromClients() }.testTag("group-rule-edit"),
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
@Composable fun AddClientDialog(vm: ClientsViewModel, onDismiss: () -> Unit) {
    var client by remember { mutableStateOf(Client()) }
    AlertDialog(onDismissRequest = { if (!vm.busy) onDismiss() }, title = { Text(s("addClient.title")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) { ClientFields(client) { client = it } }
    }, confirmButton = { TextButton({ vm.addClient(client, onDismiss) }, enabled = !vm.busy && client.name.isNotBlank() && normalizePhone(client.phone) != null) { Text(s("addClient.save")) } }, dismissButton = { TextButton(onDismiss, enabled = !vm.busy) { Text(s("addClient.cancel")) } })
}
