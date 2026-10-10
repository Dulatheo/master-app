@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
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

@Composable fun ServiceDialog(service: Service, onDismiss: () -> Unit, onSave: (Service) -> Unit) {
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Soft) {
            ServiceEditor(service, onDismiss, onSave, Modifier.safeDrawingPadding().imePadding())
        }
    }
}

/** Same editor for catalog services and per-appointment adjustments. */
@Composable fun ServiceEditor(service: Service, onDismiss: () -> Unit, onSave: (Service) -> Unit, modifier: Modifier = Modifier) {
    var name by rememberSaveable(service.id) { mutableStateOf(service.name) }
    var price by rememberSaveable(service.id) { mutableStateOf(if (service.name.isBlank() && service.priceMinor == 0L) "" else priceInput(service.priceMinor)) }
    var duration by rememberSaveable(service.id) { mutableStateOf<Int?>(if (service.name.isBlank()) null else service.minutes) }
    var page by rememberSaveable { mutableStateOf("form") }
    var custom by rememberSaveable { mutableStateOf("") }
    val editing = service.name.isNotBlank()
    val durations = listOf(30, 45, 60, 90, 120, 180)
    val durationKeys = listOf("duration30min", "duration45min", "duration1h", "duration1h30min", "duration2h", "duration3h")
    BackHandler { if (page == "form") onDismiss() else page = "form" }
    Column(modifier.fillMaxSize()) {
        ScreenHeader(s(when (page) { "custom-name" -> "registration.customServiceTitle"; "duration" -> "registration.customDurationTitle"; "services" -> "registration.serviceSheetTitle"; else -> if (editing) "android.edit" else "registration.addServiceTitle" }),
            leading = { TextButton({ if (page == "form") onDismiss() else page = "form" }) { Text(s("registration.cancel")) } })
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
                            Box(Modifier.weight(1f)) { FormFieldRow(s("registration.price"), price, "0", { price = it }, Modifier.testTag("service-price"), KeyboardType.Decimal, 12, ImeAction.Done, textStyle = MaterialTheme.typography.headlineSmall) }
                            Text(s("registration.currency"), Modifier.padding(end = 20.dp), style = MaterialTheme.typography.titleLarge, color = Muted)
                        }
                    }
                    if (parsePrice(price.ifBlank { "0" }) == null) Text(s("backend.invalidService"), color = MaterialTheme.colorScheme.error)
                }
                "services" -> {
                    FormCard {
                        listOf("serviceHaircut", "serviceHairColoring", "serviceStyling", "serviceManicure", "servicePedicure", "serviceBrowsLashes").forEach { key ->
                            val title = s("registrationMocks.$key")
                            TextButton({ name = title; page = "form" }, Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text(title) }
                        }
                        TextButton({ custom = name; page = "custom-name" }, Modifier.fillMaxWidth()) { Text(s("registration.addCustomOption")) }
                    }
                }
                else -> FormCard {
                    FormFieldRow(s(if (page == "duration") "registration.minutes" else "registration.service"), custom,
                        s(if (page == "duration") "registration.minutes" else "registration.customServicePlaceholder"), { custom = it }, Modifier.testTag("service-custom"),
                        if (page == "duration") KeyboardType.Number else KeyboardType.Text, if (page == "duration") 3 else 200, ImeAction.Done)
                }
            }
        }
        Surface(color = MaterialTheme.colorScheme.surface) {
            Box(Modifier.padding(20.dp)) {
                when (page) {
                    "form" -> Action(s(if (editing) "more.saveChanges" else "registration.saveService"), name.isNotBlank() && duration in 5..720 && parsePrice(price.ifBlank { "0" }) != null, dark = true) {
                        onSave(service.copy(name = name.trim(), minutes = duration!!, priceMinor = parsePrice(price.ifBlank { "0" })!!))
                    }
                    "services" -> TextButton({ page = "form" }) { Text(s("registration.cancel")) }
                    else -> Action(s("registration.done"), if (page == "duration") custom.toIntOrNull() in 5..720 else custom.isNotBlank()) {
                        if (page == "duration") duration = custom.toInt() else name = custom.trim()
                        page = "form"
                    }
                }
            }
        }
    }
}

@Composable private fun DurationChip(label: String, selected: Boolean, onClick: () -> Unit) {
    FilterChip(selected, onClick, label = { Text(label, fontSize = 12.sp) }, shape = RoundedCornerShape(14.dp), border = null,
        colors = FilterChipDefaults.filterChipColors(containerColor = Soft, selectedContainerColor = Green, selectedLabelColor = MaterialTheme.colorScheme.onPrimary))
}
