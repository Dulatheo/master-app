package kz.masterapp.android

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlin.coroutines.coroutineContext

data class DevicePhone(val id: Long, val name: String, val phone: String)

/** One row per phone number, read from the local provider entirely off the UI thread. */
suspend fun readDevicePhones(context: Context): List<DevicePhone> = withContext(Dispatchers.IO) {
    val rows = mutableListOf<DevicePhone>()
    val cursor = context.contentResolver.query(Phone.CONTENT_URI,
        arrayOf(Phone._ID, Phone.DISPLAY_NAME, Phone.NUMBER), null, null, null)
        ?: error("Contacts provider unavailable")
    cursor.use {
        while (it.moveToNext()) {
            coroutineContext.ensureActive()
            val number = it.getString(2).orEmpty().trim()
            if (number.isNotBlank()) rows += DevicePhone(it.getLong(0), it.getString(1).orEmpty().trim(), number)
        }
    }
    rows.sortedWith(Comparator { a, b ->
        a.name.compareTo(b.name, ignoreCase = true).takeIf { it != 0 } ?: a.phone.compareTo(b.phone)
    })
}

fun filterDevicePhones(rows: List<DevicePhone>, query: String): List<DevicePhone> {
    val text = query.trim()
    val digits = text.filter(Char::isDigit)
    return if (text.isEmpty()) rows else rows.filter {
        it.name.contains(text, ignoreCase = true) || it.phone.contains(text) ||
            (digits.isNotEmpty() && text.none(Char::isLetter) && it.phone.filter(Char::isDigit).contains(digits))
    }
}

@Composable fun DeviceContactsDialog(onDismiss: () -> Unit, onSelect: (DevicePhone) -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var refresh by remember { mutableIntStateOf(0) }
    var requested by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var denied by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var rows by remember { mutableStateOf(emptyList<DevicePhone>()) }
    var query by remember { mutableStateOf("") }
    var visible by remember { mutableStateOf(emptyList<DevicePhone>()) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { refresh++ }
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_RESUME) refresh++ }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(refresh) {
        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED
        denied = !granted
        if (!granted) {
            rows = emptyList(); visible = emptyList(); loading = false
            if (!requested) { requested = true; permission.launch(Manifest.permission.READ_CONTACTS) }
        } else {
            loading = true; failed = false
            try { rows = readDevicePhones(context) }
            catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (_: SecurityException) { denied = true; rows = emptyList(); visible = emptyList() }
            catch (_: Exception) { failed = true; rows = emptyList(); visible = emptyList() }
            finally { loading = false }
        }
    }
    LaunchedEffect(rows, query) {
        val snapshot = rows
        val search = query
        visible = withContext(Dispatchers.Default) { filterDevicePhones(snapshot, search) }
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Soft) {
            Column(Modifier.safeDrawingPadding().imePadding()) {
                ScreenHeader(s("clients.fromContacts"), leading = {
                    ToolbarAction(Icons.AutoMirrored.Rounded.ArrowBack, s("registration.back"), action = onDismiss)
                })
                OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                    placeholder = { Text(s("contacts.search")) }, singleLine = true)
                when {
                    loading -> Box(Modifier.fillMaxWidth().padding(32.dp)) { CircularProgressIndicator() }
                    denied -> Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(s("contacts.permission"))
                        Button({ context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))) }) { Text(s("contacts.settings")) }
                    }
                    failed -> Column(Modifier.padding(20.dp)) {
                        Text(s("clients.contactImportError"))
                        TextButton({ refresh++ }) { Text(s("contacts.retry")) }
                    }
                    visible.isEmpty() -> Text(s(if (rows.isEmpty()) "contacts.empty" else "clients.noResults"), Modifier.padding(20.dp))
                    else -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(visible, key = { it.id }) { row ->
                            CardBlock(Modifier.fillMaxWidth().clickable { onSelect(row) }) {
                                Heading(row.name.ifBlank { s("contacts.noName") })
                                Hint(contactPhoneFormat(row.phone))
                            }
                        }
                    }
                }
            }
        }
    }
}
