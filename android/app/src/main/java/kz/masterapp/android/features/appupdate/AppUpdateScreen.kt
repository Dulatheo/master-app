package kz.masterapp.android.features.appupdate

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kz.masterapp.android.*
import kz.masterapp.core.AppUpdateOffer

@Composable fun AppUpdateScreen(model: AppUpdateViewModel, offer: AppUpdateOffer, language: String) {
    val context = LocalContext.current
    var failed by remember { mutableStateOf(false) }
    val copy = offer.texts[language] ?: offer.texts["en"]
    BackHandler { /* Only the explicit skip action dismisses an optional offer. */ }
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
        Spacer(Modifier.height(48.dp))
        val optional = offer.mode == "optional"
        Title(copy?.title ?: s(if (optional) "appUpdate.optionalTitle" else "appUpdate.requiredTitle"))
        Text(copy?.message ?: s(if (optional) "appUpdate.optionalMessage" else "appUpdate.requiredMessage"), color = Muted, textAlign = TextAlign.Start)
        Action(copy?.update ?: s("appUpdate.update")) {
            failed = runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(offer.storeUrl))) }.isFailure
        }
        if (optional) TextButton(onClick = model::skip, modifier = Modifier.fillMaxWidth()) { Text(copy?.skip ?: s("appUpdate.skip")) }
        if (failed) Text(s("appUpdate.storeOpenFailed"), color = Muted)
    }
}
