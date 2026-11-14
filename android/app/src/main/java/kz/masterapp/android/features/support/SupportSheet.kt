package kz.masterapp.android.features.support

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.*

/**
 * "Help & support": WhatsApp and email with a prefilled text, the reply hours and the FAQ page. More opens it from
 * its "Help & support" row; the sign-in and registration screens from [SupportHelpButton].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable fun SupportSheet(dependencies: AppDependencies, onDismiss: () -> Unit) {
    val vm = supportViewModel(dependencies)
    val context = LocalContext.current
    val language = LocalLanguage.current
    var openFailed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { vm.load() }
    val whatsappMessage = s("support.whatsappMessage")
    val emailSubject = s("support.emailSubject")
    fun open(url: String?) {
        if (url == null) { openFailed = true; return }
        try { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } catch (e: ActivityNotFoundException) { openFailed = true }
    }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = Soft) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Heading(s("more.helpAndSupport"))
            Hint(s("support.intro"))
            when (val state = vm.state) {
                SupportViewModel.State.Loading -> Box(Modifier.fillMaxWidth().padding(vertical = 24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                SupportViewModel.State.Failed -> Column(Modifier.fillMaxWidth().padding(vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(s("support.loadFailed"), textAlign = TextAlign.Center, fontSize = 13.5.sp)
                    TextButton({ vm.load() }, Modifier.testTag("support-retry")) { Text(s("backend.retry")) }
                }
                is SupportViewModel.State.Loaded -> {
                    val contacts = state.contacts
                    Box(Modifier.testTag("support-whatsapp")) { Action(s("support.whatsapp")) { open(supportWhatsappUrl(contacts, supportMessage(whatsappMessage, AppInfo.supportLine))) } }
                    OutlinedButton({ open(supportEmailUrl(contacts, emailSubject, AppInfo.supportLine)) }, Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("support-email"),
                        colors = ButtonDefaults.outlinedButtonColors(containerColor = Color.White)) { Text(s("support.email"), fontWeight = FontWeight.SemiBold) }
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 18.dp)) {
                        Row(Modifier.fillMaxWidth().padding(vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(s("support.hoursLabel"), Modifier.weight(1f), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                            Text(contacts.hours, color = Muted, fontSize = 13.5.sp)
                        }
                        HorizontalDivider(color = Color(0xFFEEF6F3))
                        Row(Modifier.fillMaxWidth().clickable { open(supportPageUrl(contacts, language)) }.padding(vertical = 14.dp).testTag("support-faq"),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(s("support.faq"), Modifier.weight(1f), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Chevron)
                        }
                    }
                }
            }
        }
    }
    if (openFailed) AlertDialog(onDismissRequest = { openFailed = false }, text = { Text(s("support.openFailed")) },
        confirmButton = { TextButton({ openFailed = false }) { Text(s("registration.done")) } })
}

/** The "Help" action for the top bar of the sign-in and registration screens; it opens [SupportSheet]. */
@Composable fun SupportHelpButton(dependencies: AppDependencies) {
    var open by remember { mutableStateOf(false) }
    TextButton({ open = true }, Modifier.testTag("support-help")) { Text(s("support.helpButton")) }
    if (open) SupportSheet(dependencies) { open = false }
}
