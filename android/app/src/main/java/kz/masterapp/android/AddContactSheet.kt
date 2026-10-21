package kz.masterapp.android

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.Client

private val FieldFill = Color(0xFFF2F6F4)
private val Secondary = Color(0xFF7B848D)
private val Ring = Color(0xFFE3A58C)
private val Faint = Color(0xFF9AA2AA)

/**
 * Design "Добавить клиента из контактов": a bottom sheet confirming the contact picked on the
 * phone. Name and phone can be corrected; "Добавить" stays pale until both are valid.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable fun AddContactSheet(state: AppState, contact: DevicePhone, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(contact.name) }
    var phone by remember { mutableStateOf(KazakhPhone.mask(KazakhPhone.digitsFromContact(contact.phone)).let { TextFieldValue(it, TextRange(it.length)) }) }
    var tried by remember { mutableStateOf(false) }
    val digits = KazakhPhone.digitsFromInput(phone.text)
    val nameValid = name.isNotBlank()
    val duplicate = if (digits.length == 10) state.workspace?.clients?.firstOrNull { it.phone.filter(Char::isDigit) == "7$digits" } else null
    val phoneValid = digits.length == 10 && duplicate == null
    val valid = nameValid && phoneValid
    val initials = name.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.take(2).joinToString("") { it.first().uppercase() }.ifEmpty { "?" }
    val message = when {
        !tried || valid -> null
        !nameValid -> s("contactSheet.nameRequired")
        duplicate != null -> s("addClient.duplicatePhone", duplicate.name)
        else -> s("contactSheet.phoneRequired")
    }
    fun save() {
        if (!valid) { tried = true; return }
        if (state.busy) return
        state.mutate({ it.createClient(Client(name = name.trim(), phone = "+7$digits")) }) { onDismiss(); state.showBanner("banner.clientAdded") }
    }
    ModalBottomSheet(onDismissRequest = { if (!state.busy) onDismiss() }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Color.White, scrimColor = Color(0x6114181C), shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        dragHandle = { Box(Modifier.padding(top = 10.dp, bottom = 16.dp).size(38.dp, 5.dp).clip(CircleShape).background(Color(0xFFDFE5E2))) }) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(start = 20.dp, end = 20.dp, bottom = 30.dp).testTag("contact-sheet")) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(52.dp).clip(RoundedCornerShape(18.dp)).background(Color(0xFFEEF6F3)), contentAlignment = Alignment.Center) {
                    Text(initials, Modifier.testTag("contact-initials"), color = Green, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                }
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(s("contactSheet.title"), color = Ink, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                    Text(s("contactSheet.subtitle"), color = Secondary, fontSize = 13.sp)
                }
            }
            Column(Modifier.padding(top = 18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                SheetField(s("contactSheet.name"), tried && !nameValid) {
                    BasicTextField(name, { name = it }, Modifier.fillMaxWidth().testTag("contact-name"), singleLine = true,
                        textStyle = TextStyle(color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold), cursorBrush = SolidColor(Green),
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                        decorationBox = { input -> Box { if (name.isEmpty()) Text(s("contactSheet.namePlaceholder"), color = Faint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold); input() } })
                }
                SheetField(s("contactSheet.phone"), tried && !phoneValid) {
                    BasicTextField(phone, { next ->
                        val masked = KazakhPhone.mask(KazakhPhone.digitsFromInput(next.text))
                        phone = TextFieldValue(masked, TextRange(masked.length))
                    }, Modifier.fillMaxWidth().testTag("contact-phone"), singleLine = true,
                        textStyle = TextStyle(color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum"),
                        cursorBrush = SolidColor(Green), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                        decorationBox = { input -> Box { if (phone.text.isEmpty()) Text("+7 (___) ___-__-__", color = Faint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold); input() } })
                }
                message?.let { Text(it, Modifier.padding(horizontal = 4.dp).testTag("contact-error"), color = Color(0xFFB0532F), fontSize = 12.5.sp) }
            }
            Row(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SheetPill(s("contactSheet.cancel"), Color(0xFF5B646D), FieldFill, Modifier.weight(1f)) { if (!state.busy) onDismiss() }
                SheetPill(s("contactSheet.add"), Color.White, if (valid) Green else Color(0xFFA9D8C6), Modifier.weight(1f).testTag("contact-add"), ::save)
            }
        }
    }
}

@Composable private fun SheetField(label: String, invalid: Boolean, content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(16.dp)
    Column(Modifier.fillMaxWidth().clip(shape).background(FieldFill).border(1.5.dp, if (invalid) Ring else Color.Transparent, shape)
        .padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 11.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(label, color = Secondary, fontSize = 11.5.sp, fontWeight = FontWeight.Medium)
        content()
    }
}

@Composable private fun SheetPill(label: String, foreground: Color, background: Color, modifier: Modifier, onClick: () -> Unit) {
    Text(label, modifier.clip(CircleShape).background(background).clickable(onClick = onClick).padding(vertical = 15.dp),
        color = foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
}
