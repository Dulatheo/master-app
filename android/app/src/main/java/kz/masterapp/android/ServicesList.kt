package kz.masterapp.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.shared.BookingSettingsStore
import kz.masterapp.core.*

@Composable fun ServicesEditor(services: List<Service>, onChange: (List<Service>) -> Unit, bookingSettings: BookingSettingsStore? = null, busy: Boolean = false,
    showAddButton: Boolean = true, addRequest: Int = 0, enabled: Boolean = true) {
    var editing by remember { mutableStateOf<Service?>(null) }
    var removing by remember { mutableStateOf<Service?>(null) }
    LaunchedEffect(addRequest) { if (addRequest > 0) editing = Service() }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (services.isEmpty()) EmptyServicesCard()
        else Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            services.forEach { service ->
                key(service.id) { ServiceListCard(service, { if (enabled) editing = service }, { if (enabled) removing = service }) }
            }
        }
        if (showAddButton) Button({ editing = Service() }, enabled = enabled && services.size < 100,
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), shape = RoundedCornerShape(50),
            colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.surface, contentColor = Muted)) {
            Text(s("registration.addService"), fontWeight = FontWeight.SemiBold)
        }
    }
    editing?.let { item -> ServiceDialog(item, { editing = null }, bookingSettings, busy) { updated ->
        onChange(if (services.any { it.id == updated.id }) services.map { if (it.id == updated.id) updated else it } else services + updated)
        editing = null
    } }
    removing?.let { item -> Confirm(s("registration.deleteServiceQuestion", item.name), s("registration.deleteServiceHint"), s("registration.deleteService"), { removing = null }) {
        onChange(services.filterNot { it.id == item.id }); removing = null
    } }
}

@Composable private fun ServiceListCard(service: Service, onEdit: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Surface(onClick = onEdit, modifier = Modifier.fillMaxWidth().testTag("service-${service.id}"),
        shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surface) {
        Row(Modifier.padding(start = 14.dp, end = 6.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(service.name, color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                Text("${service.minutes} ${s("home.minutes")}", color = Muted, fontSize = 11.5.sp, fontWeight = FontWeight.Medium)
            }
            val price = PriceGroupingTransformation().filter(AnnotatedString(priceInput(service.priceMinor))).text.text
            Text("$price ${s("registration.currency")}", color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
            Box {
                IconButton({ menu = true }, Modifier.testTag("service-menu-${service.id}")) {
                    Icon(Icons.Rounded.MoreHoriz, s("registration.editService"), tint = Muted, modifier = Modifier.size(20.dp))
                }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem(text = { Text(s("registration.editService")) }, onClick = { menu = false; onEdit() })
                    DropdownMenuItem(text = { Text(s("registration.deleteService"), color = MaterialTheme.colorScheme.error) }, onClick = { menu = false; onDelete() })
                }
            }
        }
    }
}

@Composable fun EmptyServicesCard() {
    val border = MaterialTheme.colorScheme.outlineVariant
    Column(Modifier.fillMaxWidth().testTag("services-empty").drawBehind {
        val stroke = 1.5.dp.toPx()
        drawRoundRect(border, topLeft = Offset(stroke / 2, stroke / 2), size = Size(size.width - stroke, size.height - stroke),
            cornerRadius = CornerRadius(20.dp.toPx()), style = Stroke(stroke, pathEffect = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 5.dp.toPx()))))
    }.padding(horizontal = 20.dp, vertical = 26.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Text(s("registration.noServicesTitle"), color = Muted, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        Text(s("registration.noServicesSubtitle"), color = Muted, fontSize = 12.5.sp, textAlign = TextAlign.Center)
    }
}
