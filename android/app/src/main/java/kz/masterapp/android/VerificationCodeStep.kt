package kz.masterapp.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import java.time.Duration
import java.time.Instant

/** What the entered code confirms. The type picks the copy and the look of the confirm button. */
enum class CodeVerificationType(val titleKey: String, val subtitleKey: String, val confirmKey: String, val destructive: Boolean) {
    CreateAccount("auth.codeTitle", "auth.codeSubtitle", "auth.confirm", false),
    DeleteAccount("account.deleteCodeTitle", "account.deleteCodeSubtitle", "account.deleteConfirm", true),
}

/** Shared code entry screen. Data and actions come from the caller; errors are shown by the global dialog. */
@Composable fun VerificationCodeStep(
    type: CodeVerificationType, phone: String, challengeId: String?, retryAt: Instant, busy: Boolean,
    onConfirm: (String) -> Unit, onResend: () -> Unit, onBack: () -> Unit,
    trailing: @Composable () -> Unit = {},
) {
    var code by rememberSaveable(challengeId) { mutableStateOf("") }
    var remaining by remember { mutableLongStateOf(0) }
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(challengeId, retryAt) {
        focus.requestFocus(); keyboard?.show()
        while (true) {
            remaining = Duration.between(Instant.now(), retryAt).seconds.coerceAtLeast(0)
            delay(1000)
        }
    }
    BackHandler { if (!busy) onBack() }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s(type.titleKey), leading = { ToolbarAction(Icons.AutoMirrored.Rounded.ArrowBack, s("auth.back"), !busy) { onBack() } }, trailing = trailing)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Hint(s(type.subtitleKey, phone))
            VerificationCodeField(code, { code = it }, Modifier.focusRequester(focus).testTag("sms-code"))
            TextButton(onResend, enabled = remaining == 0L && !busy, contentPadding = PaddingValues(0.dp)) {
                Text(if (remaining > 0) s("auth.resendIn", "${remaining / 60}:${(remaining % 60).toString().padStart(2, '0')}") else s("auth.resendNow"), fontSize = 13.sp)
            }
        }
        Column(Modifier.fillMaxWidth().background(Color.White.copy(alpha = .8f)).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Action(s(type.confirmKey), !busy && code.length == 6, destructive = type.destructive) { onConfirm(code) }
        }
    }
}
