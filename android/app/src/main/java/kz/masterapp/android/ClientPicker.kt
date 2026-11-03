package kz.masterapp.android

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kz.masterapp.core.*

@Composable fun ClientFields(client: Client, onChange: (Client) -> Unit) {
    var showingContacts by remember { mutableStateOf(false) }
    val fromContacts = s("clients.fromContacts")
    ContactPhoneField(client.phone, trailingIcon = {
        Box(Modifier.size(42.dp).clip(RoundedCornerShape(14.dp)).background(Mint)
            .clickable { showingContacts = true }
            .semantics { contentDescription = fromContacts }, Alignment.Center) {
            Icon(painterResource(R.drawable.ic_contact_import), null, Modifier.size(22.dp), tint = Color.Unspecified)
        }
    }) { onChange(client.copy(phone = it)) }
    Field(s("addClient.name"), client.name, { onChange(client.copy(name = it)) }, maxLength = 200)
    if (showingContacts) DeviceContactsDialog(onDismiss = { showingContacts = false }) { contact ->
        onChange(client.copy(name = contact.name, phone = contactPhoneFormat(contact.phone)))
        showingContacts = false
    }
    Field(s("addClient.note"), client.note, { onChange(client.copy(note = it)) }, multiline = true)
}

/**
 * "Choose a client": search over existing [clients] or a new client (name + phone).
 * Shared by New Appointment and the timeline's quick-create sheet; [onAppear] reads the roster
 * when the picker opens, and [onPick] gets the client and whether it is new (not saved yet).
 */
@Composable fun ClientPickerContent(clients: List<Client>, onAppear: () -> Unit, onPick: (Client, Boolean) -> Unit) {
    LaunchedEffect(Unit) { onAppear() }
    var isNew by remember { mutableStateOf(false) }
    var newClient by remember { mutableStateOf(Client()) }
    var search by remember { mutableStateOf("") }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Toggle(s("newAppointment.newClientDisclosure"), isNew) { isNew = it }
        if (isNew) {
            ClientFields(newClient) { newClient = it }
            val duplicate = clients.find { it.phone == normalizePhone(newClient.phone) }
            if (duplicate != null) TextButton({ onPick(duplicate, false) }) { Text(s("newAppointment.useDuplicateClient", duplicate.name)) }
            else Action(s("newAppointment.chooseNewClientButton"), newClient.name.isNotBlank() && normalizePhone(newClient.phone) != null) {
                onPick(newClient.copy(phone = normalizePhone(newClient.phone).orEmpty(), name = newClient.name.trim()), true)
            }
        } else {
            Field(s("newAppointment.searchPrompt"), search, { search = it })
            val found = clients.filter { it.name.contains(search, true) || it.phone.contains(search.filterNot(Char::isWhitespace)) }
            if (found.isEmpty()) Hint(s("newAppointment.noClientsFoundHint"))
            found.forEach { client -> CardBlock(Modifier.fillMaxWidth().clickable { onPick(client, false) }) { Heading(client.name); Hint(client.phone) } }
        }
    }
}
