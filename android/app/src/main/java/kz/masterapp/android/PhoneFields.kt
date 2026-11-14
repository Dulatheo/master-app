package kz.masterapp.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp

@Composable fun AuthPhoneField(number: String, onChange: (String) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Surface(shape = RoundedCornerShape(18.dp), color = MaterialTheme.colorScheme.surface) {
            Text("+7", Modifier.padding(horizontal = 14.dp, vertical = 16.dp), style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Bold)
        }
        Surface(Modifier.weight(1f), shape = RoundedCornerShape(18.dp), color = MaterialTheme.colorScheme.surface) {
            val label = s("addClient.phone")
            BasicTextField(number, onChange, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 16.dp)
                .testTag("phone-input").semantics { contentDescription = label }, singleLine = true,
                textStyle = MaterialTheme.typography.bodyLarge.copy(color = Ink, fontWeight = FontWeight.Bold),
                cursorBrush = SolidColor(Green), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                visualTransformation = remember { KazakhstanPhoneMask() },
                decorationBox = { input -> Box { if (number.isEmpty()) Text(s("auth.phonePlaceholder"), color = Muted, fontWeight = FontWeight.Bold); input() } })
        }
    }
}

/** Format local numbers, but keep explicitly entered international country codes. */
fun contactPhoneFormat(value: String): String {
    var digits = value.filter { it in '0'..'9' }.take(15)
    if (digits.isEmpty()) return if (value.startsWith('+')) "+" else ""
    if (!value.startsWith('+')) {
        if (digits.length == 11 && digits.first() in "78") digits = digits.drop(1)
        digits = "7" + digits.take(10)
    }
    if (!digits.startsWith('7') || digits.length > 11) return "+$digits"
    return buildString {
        append("+7")
        digits.drop(1).forEachIndexed { index, digit ->
            when (index) { 0 -> append(" ("); 3 -> append(") "); 6, 8 -> append(" - ") }
            append(digit)
        }
    }
}

@Composable fun ContactPhoneField(value: String, trailingIcon: @Composable (() -> Unit)? = null, onChange: (String) -> Unit) {
    var editing by remember { mutableStateOf(TextFieldValue(value)) }
    LaunchedEffect(value) { if (editing.text != value) editing = TextFieldValue(value, TextRange(value.length)) }
    OutlinedTextField(editing, { next ->
        val formatted = contactPhoneFormat(next.text)
        val addedPrefix = !next.text.startsWith('+') && next.text.any { it in '0'..'9' } && next.text.count(Char::isDigit) != 11
        val digitsBefore = next.text.take(next.selection.end).count(Char::isDigit) + if (addedPrefix) 1 else 0
        var seen = 0
        val cursor = if (digitsBefore == 0) minOf(next.selection.end, formatted.length) else
            formatted.indexOfFirst { it.isDigit() && ++seen == digitsBefore }.let { if (it < 0) formatted.length else it + 1 }
        editing = TextFieldValue(formatted, TextRange(cursor))
        onChange(formatted)
    }, Modifier.fillMaxWidth().testTag("client-phone"), label = { Text(s("addClient.phone")) },
        placeholder = { Text("+7 (777) 123 - 45 - 67") }, singleLine = true, trailingIcon = trailingIcon,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone))
}

/** Kazakhstan numbers in the "add from contacts" sheet: only the 10 digits after +7 are kept. */
object KazakhPhone {
    /**
     * Digits typed into the masked field. The country code is dropped only where it is unambiguous:
     * after "+" (the mask's own "+7"), in a pasted 11-digit number, or a leading trunk 8.
     * A lone 7 typed into the empty field starts the operator code (700–778), not the country code.
     */
    fun digitsFromInput(value: String): String {
        val digits = value.filter { it in '0'..'9' }
        val first = digits.firstOrNull()
        val countryCode = if (value.startsWith('+')) first == '7' || first == '8'
            else first == '8' || (digits.length == 11 && first == '7')
        return (if (countryCode) digits.drop(1) else digits).take(10)
    }
    /** A number from the address book: "8 705…", "+7 705…", "7705…" or already "705…". */
    fun digitsFromContact(value: String): String {
        val digits = value.filter { it in '0'..'9' }
        return (if (digits.length > 10 && digits.first() in "78") digits.drop(1) else digits).take(10)
    }
    /**
     * "+7 (705", "+7 (705) 812", "+7 (705) 812-34", "+7 (705) 812-34-56".
     * Every separator comes right before a digit, so a masked value never ends with one:
     * backspace always removes a digit instead of a separator the mask would put back.
     */
    fun mask(digits: String): String {
        if (digits.isEmpty()) return ""
        return buildString {
            append("+7 (").append(digits.take(3))
            if (digits.length > 3) append(") ").append(digits.substring(3, minOf(6, digits.length)))
            if (digits.length > 6) append("-").append(digits.substring(6, minOf(8, digits.length)))
            if (digits.length > 8) append("-").append(digits.substring(8, minOf(10, digits.length)))
        }
    }
}
