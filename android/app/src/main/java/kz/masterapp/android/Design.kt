@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import kotlinx.serialization.json.*
import java.time.*
import java.time.format.DateTimeFormatter
import java.util.Locale

val Green = Color(0xFF0F9E72)
val Ink = Color(0xFF14181C)
val Soft = Color(0xFFF2F6F4)
val Muted = Color(0xFF7B848D)
val Mint = Color(0xFFE3F3EC)
val Chevron = Color(0xFFC3CBC7)
class Translations(context: Context) {
    private val values = wireJson.parseToJsonElement(context.assets.open("strings.json").bufferedReader().use { it.readText() }).jsonObject
    private val extras = wireJson.parseToJsonElement(context.assets.open("android-strings.json").bufferedReader().use { it.readText() }).jsonObject
    fun text(language: String, key: String, vararg args: Any): String {
        val item = (extras[key] ?: values[key])?.jsonObject
        var value = item?.get(language)?.jsonPrimitive?.content ?: item?.get("en")?.jsonPrimitive?.content ?: key
        return if (args.isEmpty()) value else format(value, args)
    }
}
private val placeholder = Regex("%%|%(\\d+)\\$[@ds]|%[@ds]")
/** The copy's printf subset (as iOS `String(format:)` reads it): `%@`, `%d`, `%s`, positional `%1$@` and `%%`. */
fun format(template: String, args: Array<out Any>): String {
    var next = 0
    return placeholder.replace(template) { match ->
        when {
            match.value == "%%" -> "%"
            match.groupValues[1].isNotEmpty() -> args.getOrNull(match.groupValues[1].toInt() - 1)?.toString() ?: match.value
            else -> args.getOrNull(next++)?.toString() ?: match.value
        }
    }
}
val LocalStrings = staticCompositionLocalOf<(String, Array<out Any>) -> String> { { key, _ -> key } }
val LocalLanguage = staticCompositionLocalOf { "ru" }
@Composable fun s(key: String, vararg args: Any) = LocalStrings.current(key, args)
@Composable fun MasterTheme(content: @Composable () -> Unit) = MaterialTheme(
    colorScheme = lightColorScheme(primary = Green, onPrimary = Color.White, primaryContainer = Mint, onPrimaryContainer = Ink,
        secondary = Green, secondaryContainer = Mint, onSecondaryContainer = Green, surfaceTint = Color.Transparent, background = Soft, surface = Color.White, surfaceVariant = Mint, onSurface = Ink, onBackground = Ink,
        surfaceContainer = Color(0xFFEAF0ED), surfaceContainerHigh = Color(0xFFE3EAE6), surfaceContainerHighest = Color(0xFFDCE5DF),
        onSurfaceVariant = Muted, outlineVariant = Color(0xFFDCE5E0), outline = Color(0xFF748078), error = Color(0xFFB4513A)),
    content = content)
@Composable fun Title(value: String) = Text(value, style = MaterialTheme.typography.headlineMedium)
@Composable fun Heading(value: String) = Text(value, style = MaterialTheme.typography.titleMedium)
@Composable fun Hint(value: String) = Text(value, color = Muted, style = MaterialTheme.typography.bodyMedium)
@Composable fun CardBlock(modifier: Modifier = Modifier, spacing: Int = 12, color: Color = Color.White, content: @Composable ColumnScope.() -> Unit) {
    Card(modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = color)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(spacing.dp), content = content)
    }
}
@Composable fun Action(label: String, enabled: Boolean = true, dark: Boolean = false, destructive: Boolean = false, onClick: () -> Unit) {
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = enabled, colors = ButtonDefaults.buttonColors(containerColor = if (destructive) MaterialTheme.colorScheme.error else if (dark) Ink else Green)) { Text(label, fontWeight = FontWeight.SemiBold) }
}
@Composable fun Field(label: String, value: String, onValue: (String) -> Unit, type: KeyboardType = KeyboardType.Text, multiline: Boolean = false, modifier: Modifier = Modifier, maxLength: Int = 4000) {
    OutlinedTextField(value, { if (it.length <= maxLength) onValue(it) }, modifier.fillMaxWidth(), label = { Text(label) },
        singleLine = !multiline, minLines = if (multiline) 3 else 1, keyboardOptions = KeyboardOptions(keyboardType = type))
}
@Composable fun Toggle(label: String, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f)); Switch(checked, onChange, enabled = enabled)
    }
}
@Composable fun PageTop(title: String, onBack: () -> Unit, trailing: @Composable () -> Unit = {}) {
    ScreenHeader(title, leading = { IconButton(onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, s("registration.back")) } }, trailing = trailing)
}
/** A confirmation dialog; a null [body] shows the title alone. */
@Composable fun Confirm(title: String, body: String?, action: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = body?.let { { Text(it) } },
        confirmButton = { TextButton(onConfirm) { Text(action) } }, dismissButton = { TextButton(onDismiss) { Text(s("registration.cancel")) } })
}
@Composable fun DateButton(day: String, onChange: (String) -> Unit, allowPast: Boolean = false) {
    var show by remember { mutableStateOf(false) }
    OutlinedButton({ show = true }, Modifier.fillMaxWidth()) { Text(dateLabel(day, LocalLanguage.current)) }
    if (show) {
        val current = rememberDatePickerState(initialSelectedDateMillis = LocalDate.parse(day).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli(), selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long): Boolean = allowPast || Instant.ofEpochMilli(utcTimeMillis).atZone(ZoneOffset.UTC).toLocalDate() >= today()
        })
        DatePickerDialog(onDismissRequest = { show = false }, confirmButton = { TextButton({ current.selectedDateMillis?.let { onChange(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().toString()) }; show = false }) { Text(s("calendarPicker.confirm")) } }, dismissButton = { TextButton({ show = false }) { Text(s("registration.cancel")) } }) {
            DatePicker(current)
        }
    }
}
fun dateLabel(day: String, lang: String): String = LocalDate.parse(day).format(DateTimeFormatter.ofPattern("d MMMM, EEEE", Locale.forLanguageTag(lang)))

@Composable fun ScreenHeader(title: String, leading: @Composable () -> Unit = {}, trailing: @Composable () -> Unit = {}) {
    TopAppBar(
        title = { Text(title, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
        navigationIcon = leading, actions = { trailing() },
        colors = TopAppBarDefaults.topAppBarColors(containerColor = Soft),
        windowInsets = WindowInsets(0, 0, 0, 0),
    )
}
@Composable fun ToolbarAction(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, enabled: Boolean = true, action: () -> Unit) {
    IconButton(action, enabled = enabled) { Icon(icon, label) }
}

@Composable fun SectionLabel(value: String) = Text(value, color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.titleSmall)
/** [filled] gives the outlined style an opaque surface for buttons floating over content. */
@Composable fun CompactAction(label: String, modifier: Modifier = Modifier, primary: Boolean = false, enabled: Boolean = true, filled: Boolean = false, action: () -> Unit) {
    if (primary) Button(action, modifier.heightIn(min = 48.dp), enabled = enabled, contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp)) {
        Text(label, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
    } else OutlinedButton(action, modifier.heightIn(min = 48.dp), enabled = enabled, contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
        colors = if (filled) ButtonDefaults.outlinedButtonColors(containerColor = Color.White) else ButtonDefaults.outlinedButtonColors(),
        elevation = if (filled) ButtonDefaults.buttonElevation(defaultElevation = 3.dp) else null) {
        Text(label, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
    }
}
@Composable fun Refreshable(session: kz.masterapp.android.shared.AuthSession, modifier: Modifier = Modifier, refreshing: Boolean = session.refreshing, onRefresh: () -> Unit = { session.refresh() }, content: @Composable BoxScope.() -> Unit) {
    androidx.compose.material3.pulltorefresh.PullToRefreshBox(isRefreshing = refreshing, onRefresh = onRefresh, modifier = modifier.fillMaxSize().then(Modifier.testTag("refresh-area")), content = content)
}

fun serviceTint(service: kz.masterapp.core.Service?): Color = Color(android.graphics.Color.parseColor(service?.resolvedColor ?: kz.masterapp.core.serviceColors.first()))
