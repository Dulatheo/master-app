@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.ui.unit.sp
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kz.masterapp.android.features.registration.ProfileViewModel
import kz.masterapp.android.features.registration.profileViewModel
import kz.masterapp.core.*
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

@Composable fun RegistrationAbout(dependencies: AppDependencies) {
    val vm = profileViewModel(dependencies)
    val p = vm.draft
    ProfileAvatar(dependencies, vm)
    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(24.dp)) {
        FormFieldRow(s("registration.firstName"), p.firstName, s("registration.firstNamePlaceholder"),
            { value -> vm.update { it.copy(firstName = value) } }, Modifier.testTag("registration-first-name"))
        FormRowDivider()
        FormFieldRow(s("registration.lastName"), p.lastName, s("registration.lastNamePlaceholder"),
            { value -> vm.update { it.copy(lastName = value) } }, Modifier.testTag("registration-last-name"))
        FormRowDivider()
        BirthDateField(p.dateOfBirth) { value -> vm.update { it.copy(dateOfBirth = value) } }
        FormRowDivider()
        FormFieldRow(s("registration.email"), p.email, s("registration.emailPlaceholder"),
            { value -> vm.update { it.copy(email = value) } }, Modifier.testTag("registration-email"),
            type = KeyboardType.Email, maxLength = 254, imeAction = ImeAction.Done)
    }
    // Sign-in number: read-only for now (changing it will come later).
    vm.phone?.takeIf { it.isNotBlank() }?.let { phone ->
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(24.dp)) {
                Row(Modifier.fillMaxWidth().testTag("profile-phone"), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) {
                        FormRow(s("profile.phone")) {
                            Text("+7 " + KazakhstanPhoneMask().filter(androidx.compose.ui.text.AnnotatedString(nationalPhone(phone))).text.text,
                                color = Ink, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
                        }
                    }
                    Icon(Icons.Rounded.Lock, null, Modifier.padding(end = 16.dp).size(18.dp), tint = Muted)
                }
            }
            Text(s("profile.phoneHint"), Modifier.padding(horizontal = 4.dp), color = Muted, fontSize = 12.sp)
        }
    }
}

@Composable private fun ProfileAvatar(dependencies: AppDependencies, vm: ProfileViewModel) {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let(vm::importAvatar) }
    val focus = LocalFocusManager.current
    val photo = vm.draft.photos.avatar
    val enabled = !vm.busy && !vm.photoProcessing
    val select = { focus.clearFocus(); picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
    CardBlock {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Surface(onClick = select, enabled = enabled, modifier = Modifier.size(76.dp).testTag("registration-avatar"),
                shape = RoundedCornerShape(16.dp), color = Mint) {
                if (photo != null) PhotoView(photo, dependencies.session.api, Modifier.fillMaxSize())
                else Box(contentAlignment = Alignment.Center) { Icon(Icons.Rounded.PhotoCamera, s("registration.photoUpload"), tint = Muted) }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(s("registration.photoTitle"), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
                Text(s("registration.photoSubtitle"), style = MaterialTheme.typography.bodySmall, color = Muted)
                Text(s(if (vm.photoProcessing) "android.photoBusy" else "backend.photosSaveHint"), style = MaterialTheme.typography.bodySmall, color = Muted)
                TextButton(select, enabled = enabled, contentPadding = PaddingValues(0.dp)) {
                    Text(s(if (photo == null) "registration.photoUpload" else "registration.photoChange"))
                }
                if (photo != null) TextButton({ vm.update { it.copy(photos = it.photos.copy(avatar = null)) } },
                    enabled = enabled, contentPadding = PaddingValues(0.dp)) { Text(s("backend.removePhoto"), color = MaterialTheme.colorScheme.error) }
            }
        }
    }
}

@Composable private fun BirthDateField(value: String?, onChange: (String) -> Unit) {
    var show by rememberSaveable { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    val displayed = value?.let { runCatching { LocalDate.parse(it) }.getOrNull() } ?: today().minusYears(25)
    val formatted = displayed.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(Locale.forLanguageTag(LocalLanguage.current)))
    FormRow(s("registration.dateOfBirth"), Modifier.testTag("registration-birth-date"), onClick = { focus.clearFocus(); show = true }) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(formatted, Modifier.weight(1f), color = Green, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
            Icon(Icons.Rounded.CalendarMonth, null, tint = Muted, modifier = Modifier.size(20.dp))
        }
    }
    if (show) {
        val lastDay = today()
        val picker = rememberDatePickerState(
            initialSelectedDateMillis = displayed.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli(),
            yearRange = 1900..lastDay.year,
            selectableDates = object : SelectableDates {
                override fun isSelectableDate(utcTimeMillis: Long) = Instant.ofEpochMilli(utcTimeMillis).atZone(ZoneOffset.UTC).toLocalDate() <= lastDay
                override fun isSelectableYear(year: Int) = year <= lastDay.year
            },
        )
        DatePickerDialog(onDismissRequest = { show = false }, confirmButton = {
            TextButton({ picker.selectedDateMillis?.let { onChange(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().toString()) }; show = false },
                enabled = picker.selectedDateMillis != null) { Text(s("registration.done")) }
        }, dismissButton = { TextButton({ show = false }) { Text(s("registration.cancel")) } }) {
            DatePicker(picker, title = { Text(s("registration.dateOfBirth"), Modifier.padding(24.dp)) })
        }
    }
}

@Composable fun RegistrationProgress(current: Int, total: Int) {
    val description = s("android.step", current + 1, total)
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp).testTag("registration-progress")
        .semantics { contentDescription = description; progressBarRangeInfo = ProgressBarRangeInfo(current.toFloat(), 0f..(total - 1).toFloat(), total - 2) },
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
        repeat(total) { index ->
            val width by animateDpAsState(if (index == current) 22.dp else 5.dp, tween(250), label = "step-width")
            val color by animateColorAsState(if (index == current) Green else MaterialTheme.colorScheme.outlineVariant, tween(250), label = "step-color")
            Box(Modifier.size(width, 5.dp).background(color, CircleShape))
        }
    }
}
