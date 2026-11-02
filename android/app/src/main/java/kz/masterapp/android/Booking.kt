@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android

import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kz.masterapp.core.*
import java.time.LocalDate

@Composable fun BookingScreen(state: AppState) {
    val draft = state.booking
    var discard by remember { mutableStateOf(false) }
    var picker by rememberSaveable { mutableStateOf<String?>(null) }
    var adjusting by remember { mutableStateOf<Service?>(null) }
    var addingService by remember { mutableStateOf(false) }
    var slots by remember { mutableStateOf<List<String>>(emptyList()) }
    var loadedFor by remember { mutableStateOf<Pair<String, Int>?>(null) }
    var slotLoading by remember { mutableStateOf(false) }
    var slotError by remember { mutableStateOf(false) }
    var reload by remember { mutableIntStateOf(0) }
    val minutes = draft.services.sumOf { it.minutes }
    val back = { if (!state.busy) { if (picker != null) picker = null else discard = true } }
    BackHandler { back() }
    LaunchedEffect(draft.day, minutes, draft.bufferMinutes, reload) {
        slots = emptyList(); loadedFor = null; slotError = false
        if (minutes !in 5..720) return@LaunchedEffect
        slotLoading = true
        try {
            slots = state.api!!.availability(draft.day, minutes, draft.bufferMinutes)
            loadedFor = draft.day to minutes
            if (state.booking.start != null && slots.none { instant(it) == instant(state.booking.start!!) }) state.booking = state.booking.copy(start = null)
        } catch (e: CancellationException) { throw e } catch (e: Exception) { slotError = true; state.fail(e) } finally { slotLoading = false }
    }
    val selected = if (draft.isNew) draft.newClient.copy(phone = normalizePhone(draft.newClient.phone).orEmpty(), name = draft.newClient.name.trim()) else draft.client
    val validClient = selected?.name?.isNotBlank() == true && normalizePhone(selected.phone) != null
    var editingDiscount by remember { mutableStateOf(false) }
    val fullCost = draft.services.sumOf { it.priceMinor }
    val dayPromotions = state.promotions.on(draft.day)
    LaunchedEffect(Unit) { state.promotions.load() }
    val discount = draft.discountFor(if (draft.isNew) null else draft.client, dayPromotions)
    val discountOff = discount?.discount?.amountOf(fullCost) ?: 0
    val validServices = draft.services.isNotEmpty() && draft.services.size <= 20 && minutes in 5..720
    val validTime = !slotLoading && !slotError && loadedFor == (draft.day to minutes) && draft.start != null && slots.any { instant(it) == instant(draft.start) }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("newAppointment.title"), leading = { ToolbarAction(Icons.Rounded.Close, s("newAppointment.cancel")) { back() } })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(18.dp).testTag("booking-form"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CardBlock(Modifier.fillMaxWidth().clickable { picker = "client" }) {
                SectionLabel(s("newAppointment.client"))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(if (validClient) selected!!.name else s("newAppointment.clientPlaceholder"), Modifier.weight(1f), fontWeight = FontWeight.SemiBold, color = if (validClient) Ink else Muted)
                    Icon(Icons.Rounded.ChevronRight, null, tint = Muted)
                }
            }
            FormSection(s("newAppointment.servicesSectionLabel"))
            draft.services.forEach { service ->
                CardBlock(Modifier.fillMaxWidth()) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f).clickable { adjusting = service }) {
                            Heading(service.name); Hint("${service.minutes} ${s("home.minutes")} · ${money(service.priceMinor)}")
                            Text(s("newAppointment.adjustPriceAndDuration"), color = Green, style = MaterialTheme.typography.labelMedium)
                        }
                        IconButton({ state.booking = draft.copy(services = draft.services.filterNot { it.id == service.id }, start = null) }) { Icon(Icons.Rounded.Close, s("android.removeService")) }
                    }
                }
            }
            CardBlock(Modifier.fillMaxWidth().clickable { picker = "services" }) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { Icon(Icons.Rounded.AddCircle, null, tint = Green); Text(s("newAppointment.chooseServicesLabel"), color = Green, fontWeight = FontWeight.SemiBold) }
            }
            if (minutes > 720) Hint(s("backend.invalidService"))
            if (draft.services.isNotEmpty()) PriceSection(fullCost, discount, discountOff,
                // The client's own discount lost to a promotion picked automatically.
                (if (draft.isNew) null else draft.client)?.discount?.takeIf { discount?.source == "promotion" && !draft.discountTouched && it.amountOf(fullCost) > 0 }) { editingDiscount = true }
            BufferPicker(draft.bufferMinutes) { state.booking = state.booking.copy(bufferMinutes = it) }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            FormSection(s("newAppointment.date"))
            DateButton(draft.day, { state.booking = state.booking.copy(day = it, start = null) })
            WeekPager(draft.day, { state.booking = state.booking.copy(day = it.toString(), start = null) }, allowPast = false, cardStyle = true)
            }
            val profile = state.workspace!!.master.profile
            val intervals = profile.intervalsOn(java.time.LocalDate.parse(draft.day))
            val addresses = intervals.mapNotNull { interval -> profile.workplaces?.find { it.id == interval.workplaceId } }.distinctBy { it.id }
            val address = when {
                draft.start != null -> profile.workplaceAt(draft.start, minutes)?.label
                addresses.size == 1 -> addresses.first().label
                addresses.isNotEmpty() -> intervals.mapNotNull { interval -> profile.workplaces?.find { it.id == interval.workplaceId }?.let { "${minuteLabel(interval.start)}–${minuteLabel(interval.end)} · ${it.label}" } }.joinToString("\n")
                profile.workIntervals == null -> profile.address.takeIf { it.isNotBlank() }
                else -> null
            }
            val addressLabel = s("newAppointment.addressLabel")
            val addressText = address ?: s("places.noInterval")
            Text(androidx.compose.ui.text.buildAnnotatedString {
                withStyle(androidx.compose.ui.text.SpanStyle(color = Ink, fontWeight = FontWeight.SemiBold)) { append("$addressLabel ") }
                append(addressText)
            }, Modifier.testTag("booking-address"), color = Muted, style = MaterialTheme.typography.bodyMedium)
            FormSection(s("newAppointment.time"))
            when {
                // Same dashed empty state as an empty service list.
                !validServices -> Text(s("newAppointment.chooseServicesHint"), Modifier.fillMaxWidth()
                    .dashedBorder(MaterialTheme.colorScheme.outlineVariant, 20.dp).padding(horizontal = 20.dp, vertical = 26.dp).testTag("time-empty"),
                    color = Muted, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                slotLoading -> CircularProgressIndicator(Modifier.size(24.dp))
                slotError -> TextButton({ reload++ }) { Text(s("backend.retry")) }
                slots.isEmpty() -> Hint(s("newAppointment.noAvailableTimesTitle"))
                else -> slots.chunked(4).forEach { row -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { row.forEach { start -> FilterChip(draft.start?.let { instant(it) == instant(start) } == true, { state.booking = state.booking.copy(start = start) }, { Text(timeOf(start)) }) } } }
            }
            CardBlock(Modifier.fillMaxWidth()) {
                Toggle(s("newAppointment.remindClient"), draft.remindClient) { state.booking = draft.copy(remindClient = it) }
            }
            CardBlock(Modifier.fillMaxWidth()) {
                Field(s("newAppointment.additionalInfoLabel"), draft.note, { state.booking = draft.copy(note = it) }, multiline = true)
            }
        }
        Surface(color = androidx.compose.ui.graphics.Color.White) {
            Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text("$minutes ${s("home.minutes")}", Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
                    Column(horizontalAlignment = Alignment.End) {
                        if (discountOff > 0) Text(money(fullCost), color = Muted, fontSize = 13.sp, textDecoration = androidx.compose.ui.text.style.TextDecoration.LineThrough)
                        Heading(money(fullCost - discountOff))
                    }
                }
                val validation = when { !validClient -> "newAppointment.validationChooseClient"; !validServices -> "newAppointment.validationChooseService"; !validTime -> "newAppointment.validationChooseTime"; else -> null }
                validation?.let { Hint(s(it)) }
                Action(s("newAppointment.create"), validClient && validServices && validTime && !state.busy) {
                    var createdID: String? = null
                    state.mutate({ createdID = it.createBooking(selected!!, draft.services, listOf(draft.start!!), draft.note, draft.remindClient, listOf(draft.start!!).map { start -> state.workspace!!.master.profile.workplaceAt(start, draft.services.sumOf { it.minutes }) },
                        draft.bufferMinutes, discount?.takeIf { discountOff > 0 }).ids.firstOrNull() }, {
                        state.refreshDayAfterSave(draft.day)
                        state.route = "main"; state.showBanner("banner.appointmentAdded", action = {
                            state.scheduleDay = draft.day
                            createdID?.let { state.highlightTimeline(it) }
                        }); state.booking = BookingDraft()
                    })
                }
            }
        }
    }
    if (picker != null) ModalBottomSheet(onDismissRequest = { picker = null }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Soft) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(.88f).imePadding().padding(horizontal = 18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (picker == "services") {
                    TextButton({ picker = null }) { Text(s("registration.cancel")) }
                }
                Text(s(when (picker) { "client" -> "newAppointment.chooseClientTitle"; "services" -> "newAppointment.chooseServicesTitle"; else -> "newAppointment.date" }), Modifier.weight(1f))
                if (picker == "services") {
                    IconButton({ addingService = true }, enabled = !state.busy && state.workspace!!.master.profile.services.size < 100) {
                        Icon(Icons.Rounded.Add, s("registration.addService"))
                    }
                } else TextButton({ picker = null }) { Text(s("registration.done")) }
            }
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (picker == "client") {
                    ClientPickerContent(state) { client, isNew ->
                        state.booking = if (isNew) state.booking.copy(isNew = true, newClient = client) else state.booking.copy(client = client, isNew = false)
                        picker = null
                    }
                } else {
                    // Choose one service and return to the appointment form.
                    if (state.workspace!!.master.profile.services.isEmpty()) EmptyServicesCard()
                    state.workspace!!.master.profile.services.forEach { service ->
                        val chosen = draft.services.find { it.id == service.id }
                        val selectService = {
                            if (chosen == null) state.booking = state.booking.copy(services = state.booking.services + service, start = null)
                            picker = null
                        }
                        CardBlock(Modifier.clickable(enabled = chosen != null || draft.services.size < 20, onClick = selectService)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                RadioButton(chosen != null, onClick = selectService, enabled = chosen != null || draft.services.size < 20)
                                Column { Heading(service.name); Hint("${(chosen ?: service).minutes} ${s("home.minutes")} · ${money((chosen ?: service).priceMinor)}") }
                            }
                        }
                    }
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }
    // Same editor as "My services" in More; the new service is saved and selected for this booking.
    if (addingService) ServiceDialog(Service(), { addingService = false }, state) { created ->
        addingService = false
        val services = state.workspace!!.master.profile.services + created
        state.saveServices(services) {
            if (state.booking.services.size < 20) {
                state.booking = state.booking.copy(services = state.booking.services + created, start = null)
                picker = null
            }
        }
    }
    adjusting?.let { service -> ServiceDialog(service, { adjusting = null }) { updated -> state.booking = state.booking.copy(services = state.booking.services.map { if (it.id == updated.id) updated else it }, start = null); adjusting = null } }
    if (editingDiscount) VisitDiscountSheet(draft.client?.takeIf { !draft.isNew }?.discount, fullCost, discount, { editingDiscount = false }, dayPromotions) {
        state.booking = state.booking.copy(discountChoice = it, discountTouched = true)
    }
    if (discard) Confirm(s("newAppointment.discardTitle"), s("android.discardBody"), s("newAppointment.discardChanges"), { discard = false }) { state.booking = BookingDraft(); state.route = "main" }
}
@Composable fun ClientFields(client: Client, onChange: (Client) -> Unit) {
    var showingContacts by remember { mutableStateOf(false) }
    val fromContacts = s("clients.fromContacts")
    ContactPhoneField(client.phone, trailingIcon = {
        Box(Modifier.size(42.dp).clip(RoundedCornerShape(14.dp)).background(Mint)
            .clickable { showingContacts = true }
            .semantics { contentDescription = fromContacts }, Alignment.Center) {
            Icon(painterResource(R.drawable.ic_contact_import), null, Modifier.size(22.dp), tint = Color.Unspecified)
        }
    }) { onChange(client.copy(phone = it)) }
    Field(s("addClient.name"), client.name, { onChange(client.copy(name = it)) }, maxLength = 200)
    if (showingContacts) DeviceContactsDialog(onDismiss = { showingContacts = false }) { contact ->
        onChange(client.copy(name = contact.name, phone = contactPhoneFormat(contact.phone)))
        showingContacts = false
    }
    Field(s("addClient.note"), client.note, { onChange(client.copy(note = it)) }, multiline = true)
}

/**
 * "Choose a client": search over existing clients or a new client (name + phone).
 * Shared by New Appointment and the timeline's quick-create sheet; [onPick] gets
 * the client and whether it is new (not saved yet).
 */
@Composable fun ClientPickerContent(state: AppState, onPick: (Client, Boolean) -> Unit) {
    // TODO(arch): module 7 - the picker reads the roster from the shared store directly.
    LaunchedEffect(Unit) { state.clients.load() }
    var isNew by remember { mutableStateOf(false) }
    var newClient by remember { mutableStateOf(Client()) }
    var search by remember { mutableStateOf("") }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Toggle(s("newAppointment.newClientDisclosure"), isNew) { isNew = it }
        if (isNew) {
            ClientFields(newClient) { newClient = it }
            val duplicate = state.clients.items.find { it.phone == normalizePhone(newClient.phone) }
            if (duplicate != null) TextButton({ onPick(duplicate, false) }) { Text(s("newAppointment.useDuplicateClient", duplicate.name)) }
            else Action(s("newAppointment.chooseNewClientButton"), newClient.name.isNotBlank() && normalizePhone(newClient.phone) != null) {
                onPick(newClient.copy(phone = normalizePhone(newClient.phone).orEmpty(), name = newClient.name.trim()), true)
            }
        } else {
            Field(s("newAppointment.searchPrompt"), search, { search = it })
            val clients = state.clients.items.filter { it.name.contains(search, true) || it.phone.contains(search.filterNot(Char::isWhitespace)) }
            if (clients.isEmpty()) Hint(s("newAppointment.noClientsFoundHint"))
            clients.forEach { client -> CardBlock(Modifier.fillMaxWidth().clickable { onPick(client, false) }) { Heading(client.name); Hint(client.phone) } }
        }
    }
}

/** "Перерыв после услуги": time to clean up and prepare, closed for online booking. */
@Composable private fun BufferPicker(value: Int, onChange: (Int) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        FormSection(s("newAppointment.bufferTitle"))
        CardBlock(Modifier.fillMaxWidth()) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf(0, 10, 15, 30, 45).forEach { minutes ->
                    val selected = value == minutes
                    Text(if (minutes == 0) s("newAppointment.bufferNone") else s("common.minutesShort", minutes),
                        Modifier.weight(1f).clip(RoundedCornerShape(12.dp)).background(if (selected) Ink else Soft).clickable { onChange(minutes) }
                            .padding(vertical = 9.dp).testTag("buffer-$minutes"),
                        color = if (selected) Color.White else Ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 1)
                }
            }
            Hint(s("newAppointment.bufferHint"))
        }
    }
}

/** Section headings of the booking form: larger and dark, unlike the in-card field labels. */
@Composable private fun FormSection(text: String) = Text(text, color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)

/** "Услуги 15 000 ₸" and the discount for this visit, with "Изменить" / "Добавить". */
@Composable private fun PriceSection(fullCost: Long, discount: VisitDiscount?, off: Long, lostPersonal: kz.masterapp.core.ClientDiscount?, onChange: () -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 18.dp).testTag("booking-price")) {
        Row(Modifier.fillMaxWidth().padding(vertical = 12.dp)) {
            Text(s("newAppointment.servicesSectionLabel"), Modifier.weight(1f), color = Muted, fontSize = 14.sp)
            Text(money(fullCost), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        }
        HorizontalDivider(color = Color(0xFFEEF2F0))
        if (discount != null && off > 0) Column(Modifier.padding(top = 12.dp, bottom = 13.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                DiscountBadge(discount.discount.badge())
                Text(when (discount.source) { "personal" -> s("discount.title"); "promotion" -> s("promotions.label", discount.promotion!!.name); else -> s("discount.custom") },
                    Modifier.weight(1f), color = Ink, fontSize = 14.sp,
                    fontWeight = FontWeight.Medium, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                Text("−" + money(off), color = DiscountText, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(lostPersonal?.let { s("promotions.bestHint", it.badge()) } ?: s("discount.changeHint"), Modifier.weight(1f).testTag("discount-hint"),
                    color = Color(0xFF9AA2AA), fontSize = 12.sp, lineHeight = 16.sp)
                Text(s("discount.change"), Modifier.clickable(onClick = onChange).testTag("booking-discount-change"), color = Green, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        } else Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(s("discount.label"), color = Muted, fontSize = 14.sp)
            Text(s("discount.none"), Modifier.weight(1f), color = Color(0xFF9AA2AA), fontSize = 14.sp, fontWeight = FontWeight.Medium)
            Text(s("discount.add"), Modifier.clickable(onClick = onChange).testTag("booking-discount-add"), color = Green, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}
