@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kz.masterapp.core.*

@Composable fun HoursEditor(hours: Hours, onChange: (Hours) -> Unit) {
    var range by rememberSaveable { mutableStateOf<String?>(null) }
    Hint(s("registration.workingHoursSubtitle"))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun").forEachIndexed { day, key ->
            val selected = day in hours.weekdays
            Surface(Modifier.weight(1f).heightIn(min = 48.dp).testTag("workday-$day")
                .toggleable(selected, role = Role.Checkbox) { onChange(hours.copy(weekdays = if (it) (hours.weekdays + day).sorted() else hours.weekdays - day)) },
                color = if (selected) Green else Soft, shape = RoundedCornerShape(14.dp)) {
                Box(contentAlignment = Alignment.Center) { Text(s("weekday.$key"), color = if (selected) MaterialTheme.colorScheme.onPrimary else Muted,
                    style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold) }
            }
        }
    }
    FormCard { FormDisclosureRow(s("registration.workingHours"), "${minuteLabel(hours.start)} — ${minuteLabel(hours.end)}", Modifier.testTag("work-hours")) { range = "work" } }
    FormCard { FormDisclosureRow(s("registration.breakTime"), "${minuteLabel(hours.breakStart)} — ${minuteLabel(hours.breakEnd)}", Modifier.testTag("break-hours")) { range = "break" } }
    if (!validHours(hours)) Text(s("more.hoursValidationHint"), color = MaterialTheme.colorScheme.error)
    CardBlock(color = Mint) {
        Text(s("registration.promoTitle").uppercase(), color = Green, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold)
        Text(s("registration.promoSubtitle"), style = MaterialTheme.typography.bodyMedium)
    }
    range?.let { key ->
        TimeRangeEditor(s(if (key == "work") "registration.workingHours" else "registration.breakTime"),
            if (key == "work") hours.start else hours.breakStart, if (key == "work") hours.end else hours.breakEnd,
            valid = { start, end -> if (key == "work") start < end else start <= end && start >= hours.start && end <= hours.end },
            onDismiss = { range = null }) { start, end ->
            onChange(if (key == "work") hours.copy(start = start, end = end) else hours.copy(breakStart = start, breakEnd = end))
            range = null
        }
    }
}

/** Reusable range sheet; each endpoint uses Android's system time picker. */
@Composable fun TimeRangeEditor(title: String, initialStart: Int, initialEnd: Int, valid: (Int, Int) -> Boolean,
    onDismiss: () -> Unit, onSave: (Int, Int) -> Unit) {
    var start by rememberSaveable { mutableIntStateOf(initialStart) }
    var end by rememberSaveable { mutableIntStateOf(initialEnd) }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Soft) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Heading(title)
            FormCard {
                Column(Modifier.padding(horizontal = 16.dp)) {
                    TimeInput(s("registration.timeFrom"), start) { start = it }
                    FormRowDivider()
                    TimeInput(s("registration.timeTo"), end, true) { end = it }
                }
            }
            if (!valid(start, end)) Text(s("more.hoursValidationHint"), color = MaterialTheme.colorScheme.error)
            Action(s("registration.done"), valid(start, end)) { onSave(start, end) }
        }
    }
}
