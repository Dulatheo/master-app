package kz.masterapp.android.features.bookingsettings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kz.masterapp.android.*

@Composable fun BookingSettingsScreen(state: AppState) {
    val vm = bookingSettingsViewModel(state.dependencies)
    var publish by remember { mutableStateOf(false) }
    val onlineHint = s("bookingPage.publicInfo")
    // TODO(arch): module 8b - leaving Booking settings is navigation.
    BackHandler { state.bookingSettingsScreen = false }
    Column(Modifier.fillMaxSize()) {
        PageTop(s("more.bookingSettings"), onBack = { state.bookingSettingsScreen = false })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp)) {
            CardBlock {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Toggle(s("bookingPage.enabled"), vm.enabled, !vm.busy) { enabled -> if (enabled) publish = true else vm.setEnabled(false) }
                    Text(onlineHint, color = Muted, style = MaterialTheme.typography.bodySmall)
                }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Toggle(s("bookingPage.autoConfirm"), vm.autoConfirm, !vm.busy) { enabled -> vm.setAutoConfirm(enabled) }
                    Text(s("bookingPage.approvalHint"), color = Muted, style = MaterialTheme.typography.bodySmall)
                }
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Toggle(s("bookingPage.clientsOnly"), vm.clientsOnly, !vm.busy) { enabled -> vm.setClientsOnly(enabled) }
                    Text(s("bookingPage.clientsOnlyHint"), color = Muted, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
    if (publish) Confirm(s("bookingPage.enabled"), s("bookingPage.publicInfo"), s("registration.done"), { publish = false }) { publish = false; vm.setEnabled(true) }
}
