package kz.masterapp.android

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** Shows the app icon until the initial session load completes. */
@Composable fun SplashScreen(loading: Boolean, onFinished: () -> Unit) {
    val finished by rememberUpdatedState(onFinished)
    LaunchedEffect(loading) {
        if (!loading) finished()
    }
    val description = s("backend.loading")
    Box(
        Modifier.fillMaxSize().background(Color(0xFFE7F5EF))
            .testTag("splash").semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) {
        Image(painterResource(R.drawable.launch_icon), contentDescription = null, modifier = Modifier.size(160.dp))
    }
}
