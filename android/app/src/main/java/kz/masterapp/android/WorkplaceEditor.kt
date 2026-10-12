package kz.masterapp.android

import android.Manifest
import android.content.Context
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import kz.masterapp.core.Profile

@Composable fun WorkplaceEditor(profile: Profile, onChange: (Profile) -> Unit) {
    val context = LocalContext.current
    val language = LocalLanguage.current
    val locations = remember { Locations.get(context) }
    var picking by rememberSaveable { mutableStateOf(false) }
    var detecting by remember { mutableStateOf(false) }
    var detected by rememberSaveable { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    val current by rememberUpdatedState(profile)
    LaunchedEffect(attempt) {
        if (attempt == 0) return@LaunchedEffect
        detecting = true
        val found = detectLocation(context)
        detecting = false
        if (current.city.isNotBlank() || current.region.isNotBlank()) return@LaunchedEffect
        when (found) {
            is Locations.FoundPlace -> { onChange(current.copy(city = found.place.names[0], region = found.place.region?.first().orEmpty())); detected = true }
            is Locations.FoundRegion -> { onChange(current.copy(region = found.region.names[0])); detected = true }
            null -> Unit
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted -> if (granted) attempt++ }
    // Suggest the current settlement once per install, only while nothing is chosen.
    LaunchedEffect(Unit) {
        if (profile.city.isNotBlank() || profile.region.isNotBlank()) return@LaunchedEffect
        val prefs = context.getSharedPreferences("preferences", Context.MODE_PRIVATE)
        if (hasLocationPermission(context)) attempt++
        else if (!prefs.getBoolean("locationAsked", false)) {
            prefs.edit().putBoolean("locationAsked", true).apply()
            permission.launch(Manifest.permission.ACCESS_COARSE_LOCATION)
        }
    }
    val location = locations.display(profile.city, profile.region, language)
    Hint(s("registration.workplaceSubtitle"))
    FormCard {
        FormDisclosureRow(s("registration.city"), location.ifBlank { s(if (detecting) "location.detecting" else "location.placeholder") },
            Modifier.testTag("workplace-city"), placeholder = location.isBlank()) { picking = true }
        if (detected) Box(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp)) { Hint(s("location.detectedHint")) }
        FormRowDivider()
        FormFieldRow(s("registration.address"), profile.address, s("registration.addressPlaceholder"), { onChange(profile.copy(address = it)) }, Modifier.testTag("workplace-address"), maxLength = 300)
        FormRowDivider()
        FormFieldRow(s("registration.apartment"), profile.apartment, s("registration.apartmentPlaceholder"), { onChange(profile.copy(apartment = it)) }, maxLength = 50)
        FormRowDivider()
        Row {
            Box(Modifier.weight(1f)) { FormFieldRow(s("registration.floor"), profile.floor, s("registration.dashPlaceholder"), { onChange(profile.copy(floor = it)) }, Modifier.testTag("workplace-floor"), maxLength = 50) }
            Box(Modifier.weight(1f)) { FormFieldRow(s("registration.entrance"), profile.entrance, s("registration.dashPlaceholder"), { onChange(profile.copy(entrance = it)) }, Modifier.testTag("workplace-entrance"), maxLength = 50) }
        }
    }
    FormCard {
        FormFieldRow(s("registration.additionalInfo"), profile.additionalInfo, s("registration.additionalInfoPlaceholder"),
            { onChange(profile.copy(additionalInfo = it)) }, maxLength = 2000, imeAction = ImeAction.Default, multiline = true)
    }
    if (picking) LocationPicker(profile.region.takeIf { profile.city.isBlank() }?.let { locations.region(it) }, { picking = false }) { place ->
        onChange(current.copy(city = place.names[0], region = place.region?.first().orEmpty()))
        detected = false
        picking = false
    }
}
