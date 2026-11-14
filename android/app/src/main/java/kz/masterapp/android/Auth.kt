package kz.masterapp.android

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
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withLink
import kz.masterapp.android.features.support.SupportHelpButton
import kz.masterapp.android.features.support.legalNoticeParts
import kz.masterapp.android.features.support.openInAppBrowser
import kz.masterapp.android.features.support.siteUrl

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
@Composable fun AuthScreen(dependencies: AppDependencies) {
    val session = dependencies.session
    var number by rememberSaveable { mutableStateOf(nationalPhone(session.phone)) }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("auth.appBadge"), trailing = { SupportHelpButton(dependencies) })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Title(s("auth.phoneTitle"))
            Hint(s(if (BuildConfig.DEBUG) "android.testAuthSubtitle" else "auth.phoneSubtitle"))
            AuthPhoneField(number, { number = nationalPhone(it) })
            if (BuildConfig.DEBUG) Hint(s("backend.testCodeHint"))
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                listOf("auth.feature1Title" to "auth.feature1Subtitle", "auth.feature2Title" to "auth.feature2Subtitle", "android.clientMemoryTitle" to "android.clientMemoryBody").forEach { (title, subtitle) ->
                    Row(horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                        Icon(Icons.Rounded.Check, null, Modifier.size(22.dp).background(Mint, RoundedCornerShape(7.dp)).padding(4.dp), tint = Green)
                        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) { Text(s(title), fontSize = 14.sp, fontWeight = FontWeight.SemiBold); Hint(s(subtitle)) }
                    }
                }
            }
        }
        Column(Modifier.fillMaxWidth().background(Color.White.copy(alpha = .8f)).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            LegalNotice(s("auth.termsNotice"))
            Action(s("auth.getCode"), !session.busy && number.length == 10) { session.requestCode("+7$number") }
        }
    }
}
/** The agreement above Get code; its Terms of Use and Privacy Policy parts open those pages in an in-app browser tab. */
@Composable private fun LegalNotice(text: String) {
    val context = LocalContext.current
    val language = LocalLanguage.current
    val notice = buildAnnotatedString {
        legalNoticeParts(text).forEach { part ->
            val page = part.page
            if (page == null) append(part.text)
            else withLink(LinkAnnotation.Clickable(page, TextLinkStyles(SpanStyle(color = Green))) { openInAppBrowser(context, siteUrl(language) + page + "/") }) { append(part.text) }
        }
    }
    Text(notice, Modifier.testTag("auth-terms-notice"), color = Muted, fontSize = 11.sp)
}
/** Sign-in adapter: feeds the session into the shared code screen. */
@Composable fun SignInCodeScreen(dependencies: AppDependencies) {
    val session = dependencies.session
    VerificationCodeStep(CodeVerificationType.CreateAccount, session.phone, session.challenge?.challengeId, session.retryAt, session.busy,
        onConfirm = { session.verify(it) }, onResend = { session.requestCode(session.phone) }, onBack = { session.resetChallenge() },
        trailing = { SupportHelpButton(dependencies) })
}
