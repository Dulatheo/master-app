package kz.masterapp.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import java.time.Duration
import java.time.Instant

/** Keeps only national digits in state; formatting never becomes part of the API payload. */
class KazakhstanPhoneMask : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val raw = text.text.take(10)
        val formatted = buildString {
            raw.forEachIndexed { index, digit ->
                when (index) { 0 -> append('('); 3 -> append(") "); 6, 8 -> append(" - ") }
                append(digit)
            }
            if (raw.length == 3) append(')')
        }
        return TransformedText(AnnotatedString(formatted), object : OffsetMapping {
            override fun originalToTransformed(offset: Int): Int {
                if (offset == 0) return if (formatted.isEmpty()) 0 else 1
                var count = 0
                formatted.forEachIndexed { index, char -> if (char.isDigit() && ++count == offset) return index + 1 }
                return formatted.length
            }
            override fun transformedToOriginal(offset: Int) = formatted.take(offset).count(Char::isDigit).coerceAtMost(raw.length)
        })
    }
}
fun nationalPhone(value: String): String {
    val digits = value.filter { it in '0'..'9' }
    return (if (digits.length == 11 && (digits.startsWith('7') || digits.startsWith('8'))) digits.drop(1) else digits).take(10)
}
@Composable fun AuthScreen(state: AppState) {
    var number by rememberSaveable { mutableStateOf(nationalPhone(state.phone)) }
    var code by rememberSaveable(state.challenge?.challengeId) { mutableStateOf("") }
    val verification = state.challenge != null
    var remaining by remember { mutableLongStateOf(0) }
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(state.challenge?.challengeId, state.retryAt) {
        if (verification) { focus.requestFocus(); keyboard?.show() }
        while (verification) {
            remaining = Duration.between(Instant.now(), state.retryAt).seconds.coerceAtLeast(0)
            delay(1000)
        }
    }
    BackHandler(verification) { if (!state.busy) state.resetChallenge() }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s(if (verification) "auth.codeTitle" else "auth.appBadge"), leading = {
            if (verification) ToolbarAction(Icons.AutoMirrored.Rounded.ArrowBack, s("auth.back"), !state.busy) { state.resetChallenge() }
        })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            if (!verification) {
                Title(s("auth.phoneTitle"))
                Hint(s(if (BuildConfig.DEBUG) "android.testAuthSubtitle" else "auth.phoneSubtitle"))
                OutlinedTextField(number, { number = nationalPhone(it) }, Modifier.fillMaxWidth().testTag("phone-input"),
                    label = { Text(s("addClient.phone")) }, prefix = { Text("+7 ") },
                    placeholder = { Text(s("auth.phonePlaceholder")) }, singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                    visualTransformation = remember { KazakhstanPhoneMask() })
                if (BuildConfig.DEBUG) Hint(s("backend.testCodeHint"))
                Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    listOf("auth.feature1Title" to "auth.feature1Subtitle", "auth.feature2Title" to "auth.feature2Subtitle", "android.clientMemoryTitle" to "android.clientMemoryBody").forEach { (title, subtitle) ->
                        Row(horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                            Icon(Icons.Rounded.Check, null, Modifier.size(22.dp).background(Mint, RoundedCornerShape(7.dp)).padding(4.dp), tint = Green)
                            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) { Text(s(title), fontSize = 14.sp, fontWeight = FontWeight.SemiBold); Hint(s(subtitle)) }
                        }
                    }
                }
            } else {
                Hint(s("auth.codeSubtitle", state.phone))
                OutlinedTextField(code, { code = it.filter { c -> c in '0'..'9' }.take(6) },
                    Modifier.fillMaxWidth().focusRequester(focus).testTag("sms-code"),
                    label = { Text(s("auth.codeTitle")) },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword), singleLine = true)
                TextButton({ state.requestCode(state.phone) }, enabled = remaining == 0L && !state.busy, contentPadding = PaddingValues(0.dp)) {
                    Text(if (remaining > 0) s("auth.resendIn", "${remaining / 60}:${(remaining % 60).toString().padStart(2, '0')}") else s("auth.resendNow"), fontSize = 13.sp)
                }
            }
        }
        Column(Modifier.fillMaxWidth().background(Color.White.copy(alpha = .8f)).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (!verification) Text(s("auth.termsNotice"), color = Muted, fontSize = 11.sp)
            Action(s(if (verification) "auth.confirm" else "auth.getCode"), !state.busy && (if (verification) code.length == 6 else number.length == 10)) {
                if (verification) state.verify(code) else state.requestCode("+7$number")
            }
        }
    }
}
