@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import kz.masterapp.android.shared.BookingSettingsStore
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.graphics.Color
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Search
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kz.masterapp.core.*

@Composable fun ServiceDialog(service: Service, onDismiss: () -> Unit, settings: BookingSettingsStore? = null, busy: Boolean = false, onSave: (Service) -> Unit) {
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Soft) {
            ServiceEditor(service, onDismiss, onSave, Modifier.safeDrawingPadding().imePadding(), settings, busy)
        }
    }
}

/** Catalog sections shown in the service picker; item keys are shared with iOS. */
val serviceCatalog = listOf(
    Triple("hair", "serviceCatalog.hair", listOf("registrationMocks.serviceHaircut", "serviceCatalog.menHaircut", "serviceCatalog.kidsHaircut",
        "registrationMocks.serviceHairColoring", "serviceCatalog.highlights", "registrationMocks.serviceStyling", "serviceCatalog.hairCare",
        "serviceCatalog.hairExtensions", "serviceCatalog.braids")),
    Triple("nails", "serviceCatalog.nails", listOf("registrationMocks.serviceManicure", "registrationMocks.servicePedicure", "serviceCatalog.gelPolish",
        "serviceCatalog.nailExtensions", "serviceCatalog.nailDesign", "serviceCatalog.polishRemoval")),
    Triple("browsLashes", "registrationMocks.serviceBrowsLashes", listOf("serviceCatalog.browShaping", "serviceCatalog.browTint",
        "serviceCatalog.browLamination", "serviceCatalog.lashExtensions", "serviceCatalog.lashLamination")),
    Triple("face", "serviceCatalog.face", listOf("serviceCatalog.facialCleansing", "serviceCatalog.peeling", "serviceCatalog.facialCare", "serviceCatalog.facialMassage")),
    Triple("makeup", "serviceCatalog.makeup", listOf("serviceCatalog.dayMakeup", "serviceCatalog.eveningMakeup", "serviceCatalog.weddingMakeup")),
    Triple("hairRemoval", "serviceCatalog.hairRemoval", listOf("serviceCatalog.sugaring", "serviceCatalog.waxing", "serviceCatalog.laserHairRemoval")),
    Triple("massage", "serviceCatalog.massage", listOf("registrationMocks.serviceRelaxingMassage", "registrationMocks.serviceSportsMassage",
        "registrationMocks.serviceDeepTissueMassage", "registrationMocks.serviceBackNeckMassage", "serviceCatalog.anticelluliteMassage")),
)

/** Same editor for catalog services and per-appointment adjustments. [settings] enables the master's own saved services; [busy] is the shared save lock. */
@Composable fun ServiceEditor(service: Service, onDismiss: () -> Unit, onSave: (Service) -> Unit, modifier: Modifier = Modifier, settings: BookingSettingsStore? = null, busy: Boolean = false) {
    var color by rememberSaveable(service.id) { mutableStateOf(service.resolvedColor) }
    var name by rememberSaveable(service.id) { mutableStateOf(service.name) }
    var price by rememberSaveable(service.id) { mutableStateOf(if (service.name.isBlank() && service.priceMinor == 0L) "" else priceInput(service.priceMinor)) }
    var duration by rememberSaveable(service.id) { mutableStateOf<Int?>(if (service.name.isBlank()) null else service.minutes) }
    var page by rememberSaveable { mutableStateOf("form") }
    var custom by rememberSaveable { mutableStateOf("") }
    var query by rememberSaveable { mutableStateOf("") }
    var deleting by remember { mutableStateOf<CustomService?>(null) }
    LaunchedEffect(Unit) { settings?.loadCustomServices() }
    val customServices = settings?.customServices.orEmpty()
    val back = { page = when { page.startsWith("section:") || page == "own" -> "services"; page == "custom-name" && settings != null -> "services"; else -> "form" } }
    val editing = service.name.isNotBlank()
    val durations = listOf(30, 45, 60, 90, 120, 180)
    val durationKeys = listOf("duration30min", "duration45min", "duration1h", "duration1h30min", "duration2h", "duration3h")
    BackHandler { if (page == "form") onDismiss() else back() }
    Column(modifier.fillMaxSize()) {
        val section = serviceCatalog.firstOrNull { "section:" + it.first == page }
        ScreenHeader(when { section != null -> s(section.second); page == "own" -> s("serviceCatalog.custom"); else -> s(when (page) { "custom-name" -> "registration.customServiceTitle"; "duration" -> "registration.customDurationTitle"; "services" -> "registration.serviceSheetTitle"; else -> if (editing) "registration.editServiceTitle" else "registration.addServiceTitle" }) },
            leading = { TextButton({ if (page == "form") onDismiss() else back() }) { Text(s(if (section != null || page == "own") "registration.back" else "registration.cancel")) } })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            when (page) {
                "form" -> {
                    FormCard {
                        FormDisclosureRow(s("registration.service"), name.ifBlank { s("registration.servicePlaceholder") },
                            Modifier.testTag("beauty-service-suggestions"), placeholder = name.isBlank()) { page = "services" }
                        FormRowDivider()
                        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            FormLabel(s("registration.duration"))
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                durations.forEachIndexed { index, minutes ->
                                    DurationChip(s("registrationMocks.${durationKeys[index]}"), duration == minutes) { duration = minutes }
                                }
                                if (duration != null && duration !in durations) DurationChip("$duration ${s("home.minutes")}", true) { custom = duration.toString(); page = "duration" }
                                DurationChip(s("registration.customDuration"), false) { custom = duration?.toString().orEmpty(); page = "duration" }
                            }
                        }
                    }
                    FormCard {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.weight(1f)) { FormFieldRow(s("registration.price"), price, "0", { price = it.filterNot(Char::isWhitespace) }, Modifier.testTag("service-price"), KeyboardType.Decimal, 16, ImeAction.Done, textStyle = MaterialTheme.typography.headlineSmall, visualTransformation = remember { PriceGroupingTransformation() }) }
                            Text(s("registration.currency"), Modifier.padding(end = 20.dp), style = MaterialTheme.typography.titleLarge, color = Muted)
                        }
                    }
                    FormCard {
                        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            SectionLabel(s("service.color"))
                            serviceColors.chunked(4).forEachIndexed { row, colors ->
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                                    colors.forEachIndexed { column, hex ->
                                        val label = s("service.color.${row * 4 + column}")
                                        Box(Modifier.size(48.dp).background(Color(android.graphics.Color.parseColor(hex)), CircleShape)
                                            .selectable(selected = color == hex, role = Role.RadioButton, onClick = { color = hex })
                                            .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
                                            if (color == hex) Text("✓", color = Color.White, style = MaterialTheme.typography.titleLarge)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if (parsePrice(price.ifBlank { "0" }) == null) Text(s("backend.invalidService"), color = MaterialTheme.colorScheme.error)
                }
                "services" -> {
                    TextField(query, { if (it.length <= 200) query = it }, Modifier.fillMaxWidth().testTag("service-search"),
                        placeholder = { Text(s("serviceCatalog.searchPlaceholder")) }, leadingIcon = { Icon(Icons.Rounded.Search, null) },
                        shape = RoundedCornerShape(14.dp), colors = TextFieldDefaults.colors(
                            focusedContainerColor = MaterialTheme.colorScheme.surface, unfocusedContainerColor = MaterialTheme.colorScheme.surface,
                            focusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent, unfocusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent), singleLine = true)
                    val typed = query.trim()
                    if (typed.isEmpty()) FormCard {
                        serviceCatalog.forEachIndexed { index, (id, title, items) ->
                            if (index > 0) FormRowDivider()
                            CatalogSectionRow(s(title), items.size, Modifier.testTag("service-section-$id")) { page = "section:$id" }
                        }
                        if (settings != null) { FormRowDivider(); CatalogSectionRow(s("serviceCatalog.custom"), customServices.size, Modifier.testTag("service-section-own")) { page = "own" } }
                    } else {
                        val all = serviceCatalog.flatMap { it.third }.map { s(it) } + customServices.map { it.name }
                        val results = all.filter { it.contains(typed, ignoreCase = true) }.distinctBy { it.lowercase() }
                        FormCard {
                            results.forEach { title -> ServiceOption(title, title == name) { name = title; page = "form" } }
                            if (results.isEmpty()) Box(Modifier.padding(16.dp)) { Hint(s("location.noResults")) }
                        }
                    }
                    FormCard { TextButton({ custom = typed.ifEmpty { name }; page = "custom-name" }, Modifier.fillMaxWidth().testTag("service-add-custom")) { Text(s("registration.addCustomOption"), Modifier.fillMaxWidth()) } }
                }
                "own" -> {
                    FormCard {
                        customServices.forEach { item ->
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Box(Modifier.weight(1f)) { ServiceOption(item.name, item.name == name) { name = item.name; page = "form" } }
                                TextButton({ deleting = item }, enabled = !busy) { Text(s("registration.deleteService"), color = MaterialTheme.colorScheme.error) }
                            }
                        }
                        if (customServices.isEmpty()) Box(Modifier.padding(16.dp)) { Hint(s("serviceCatalog.customEmpty")) }
                    }
                    FormCard { TextButton({ custom = ""; page = "custom-name" }, Modifier.fillMaxWidth()) { Text(s("registration.addCustomOption"), Modifier.fillMaxWidth()) } }
                }
                else -> if (section != null) {
                    FormCard { section.third.forEachIndexed { index, key -> if (index > 0) FormRowDivider(); val title = s(key); ServiceOption(title, title == name) { name = title; page = "form" } } }
                    FormCard { TextButton({ custom = ""; page = "custom-name" }, Modifier.fillMaxWidth()) { Text(s("registration.addCustomOption"), Modifier.fillMaxWidth()) } }
                } else FormCard {
                    FormFieldRow(s(if (page == "duration") "registration.minutes" else "registration.service"), custom,
                        s(if (page == "duration") "registration.minutes" else "registration.customServicePlaceholder"), { custom = it }, Modifier.testTag("service-custom"),
                        if (page == "duration") KeyboardType.Number else KeyboardType.Text, if (page == "duration") 3 else 200, ImeAction.Done)
                }
            }
        }
        deleting?.let { item -> Confirm(s("registration.deleteServiceQuestion", item.name), s("registration.deleteServiceHint"), s("registration.deleteService"), { deleting = null }) {
            settings?.deleteCustomService(item.id); deleting = null
        } }
        if (page == "form" || page == "duration" || page == "custom-name") Surface(color = MaterialTheme.colorScheme.surface) {
            Box(Modifier.padding(20.dp)) {
                when (page) {
                    "form" -> Action(s(if (editing) "more.saveChanges" else "registration.saveService"), name.isNotBlank() && duration in 5..720 && parsePrice(price.ifBlank { "0" }) != null, dark = true) {
                        onSave(service.copy(name = name.trim(), minutes = duration!!, priceMinor = parsePrice(price.ifBlank { "0" })!!, color = color))
                    }
                    else -> Action(s("registration.done"), (if (page == "duration") custom.toIntOrNull() in 5..720 else custom.isNotBlank()) && !busy) {
                        when {
                            page == "duration" -> { duration = custom.toInt(); page = "form" }
                            settings != null -> settings.addCustomService(custom.trim()) { created -> name = created.name; page = "form" }
                            else -> { name = custom.trim(); page = "form" }
                        }
                    }
                }
            }
        }
    }
}

@Composable private fun ServiceOption(title: String, selected: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = if (selected) Green else Ink)
        if (selected) Text("✓", color = Green)
    }
}

@Composable private fun DurationChip(label: String, selected: Boolean, onClick: () -> Unit) {
    FilterChip(selected, onClick, label = { Text(label, fontSize = 12.sp) }, shape = RoundedCornerShape(14.dp), border = null,
        colors = FilterChipDefaults.filterChipColors(containerColor = Soft, selectedContainerColor = Green, selectedLabelColor = MaterialTheme.colorScheme.onPrimary))
}

@Composable private fun CatalogSectionRow(title: String, count: Int, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Row(modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = Ink)
        Text(count.toString(), color = Muted, style = MaterialTheme.typography.bodyMedium)
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Muted)
    }
}
