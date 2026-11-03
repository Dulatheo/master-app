package kz.masterapp.android

import androidx.compose.foundation.layout.*
import kz.masterapp.android.features.clients.ClientDetail
import kz.masterapp.android.features.registration.profileViewModel
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.platform.LocalContext
import kz.masterapp.core.*
import java.time.LocalDate

@Composable fun WorkplacesEditor(profile: Profile, addRequest: Int = 0, enabled: Boolean = true, onChange: (Profile) -> Unit) {
    var editing by remember { mutableStateOf<Workplace?>(null) }
    var removing by remember { mutableStateOf<Workplace?>(null) }
    LaunchedEffect(addRequest) { if (addRequest > 0) editing = Workplace() }
    val places = profile.workplaces.orEmpty()
    if (places.isEmpty()) Hint(s("places.empty"))
    places.forEach { place ->
        CardBlock(Modifier.fillMaxWidth()) {
            Heading(place.label)
            if (place.id == profile.defaultWorkplaceId) Hint(s("places.default"))
            TextButton({ editing = place }, enabled = enabled) { Text(s("registration.editService")) }
            if (place.id != profile.defaultWorkplaceId) TextButton({ onChange(profile.copy(defaultWorkplaceId = place.id)) }) { Text(s("places.makeDefault")) }
            if (places.size > 1) TextButton({
                if (places.size == 2) {
                    val replacement = places.first { it.id != place.id }
                    onChange(replacePlace(profile, place.id, replacement.id))
                } else removing = place
            }) { Text(s("places.delete")) }
        }
    }
    editing?.let { place ->
        var fields by remember(place.id) { mutableStateOf(place.fields(Profile())) }
        var name by remember(place.id) { mutableStateOf(place.name) }
        Dialog({ editing = null }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Surface(Modifier.fillMaxSize(), color = Soft) {
                Column(Modifier.safeDrawingPadding().imePadding()) {
                    PageTop(s("places.add"), onBack = { editing = null })
                    Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        FormFieldRow(s("places.name"), name, "", { name = it }, maxLength = 100)
                        WorkplaceEditor(fields) { fields = it }
                    }
                    Box(Modifier.padding(20.dp)) { Action(s("more.saveChanges"), enabled && fields.city.isNotBlank() && fields.address.isNotBlank()) {
                        val updated = place.copy(name=name, city=fields.city, region=fields.region, address=fields.address,
                            apartment=fields.apartment, floor=fields.floor, entrance=fields.entrance, additionalInfo=fields.additionalInfo)
                        val next = if (places.any { it.id == place.id }) places.map { if (it.id == place.id) updated else it } else places + updated
                        val intervals = profile.workIntervals ?: profile.hours.weekdays.flatMap { day ->
                            val h = profile.hours
                            val spans = if (h.breakEnd > h.breakStart) listOf(h.startOn(day) to minOf(h.endOn(day), h.breakStart), maxOf(h.startOn(day), h.breakEnd) to h.endOn(day)) else listOf(h.startOn(day) to h.endOn(day))
                            spans.filter { it.second > it.first }.map { WorkInterval(weekday=day, start=it.first, end=it.second, workplaceId=updated.id) }
                        }
                        onChange(profile.copy(workplaces=next, defaultWorkplaceId=profile.defaultWorkplaceId ?: updated.id, workIntervals=intervals))
                        editing = null
                    } }
                }
            }
        }
    }
    removing?.let { place ->
        AlertDialog(onDismissRequest={ removing=null }, title={ Text(s("places.replacement")) },
            text={ Column { places.filter { it.id != place.id }.forEach { target ->
                TextButton({ onChange(replacePlace(profile, place.id, target.id)); removing=null }) { Text(target.label) }
            } } }, confirmButton={}, dismissButton={ TextButton({ removing=null }) { Text(s("registration.cancel")) } })
    }
}
private fun replacePlace(p: Profile, id: String, target: String) = p.copy(
    workplaces=p.workplaces?.filterNot { it.id == id },
    defaultWorkplaceId=if (p.defaultWorkplaceId == id) target else p.defaultWorkplaceId,
    workIntervals=p.workIntervals?.map { if (it.workplaceId == id) it.copy(workplaceId=target) else it })

@OptIn(ExperimentalLayoutApi::class)
@Composable fun WorkIntervalsEditor(p: Profile, onChange: (Profile) -> Unit) {
    var editing by remember { mutableStateOf<WorkInterval?>(null) }
    val places = p.workplaces.orEmpty()
    Heading(s("places.intervals"))
    Hint(s("places.weekly") + " / " + s("places.date"))
    p.workIntervals.orEmpty().sortedWith(compareBy({ it.date ?: "" }, { it.weekday }, { it.start })).forEach { i ->
        CardBlock(Modifier.fillMaxWidth()) {
            Text((i.date ?: java.time.DayOfWeek.of(i.weekday+1).getDisplayName(java.time.format.TextStyle.FULL, java.util.Locale(LocalLanguage.current))) + " · " + minuteLabel(i.start) + "–" + minuteLabel(i.end))
            Hint(places.firstOrNull { it.id == i.workplaceId }?.label.orEmpty())
            TextButton({ editing=i }) { Text(s("registration.editService")) }
            TextButton({ onChange(p.copy(workIntervals=p.workIntervals.orEmpty().filterNot { it.id == i.id })) }) { Text(s("places.removeInterval")) }
        }
    }
    Action(s("places.addInterval"), places.isNotEmpty()) { editing=WorkInterval(workplaceId=p.defaultWorkplaceId ?: places.first().id) }
    editing?.let { initial ->
        var i by remember(initial.id) { mutableStateOf(initial) }
        val context=LocalContext.current
        val overlapping=p.workIntervals.orEmpty().any { it.id != i.id && (if(i.date != null) it.date==i.date else it.date==null && it.weekday==i.weekday) && it.start<i.end && i.start<it.end }
        AlertDialog(onDismissRequest={ editing=null }, title={ Text(s("places.addInterval")) }, text={
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement=Arrangement.spacedBy(8.dp)) {
                TextButton({
                    val day=i.date?.let(LocalDate::parse) ?: today()
                    android.app.DatePickerDialog(context,{_,y,m,d->i=i.copy(date=LocalDate.of(y,m+1,d).toString())},day.year,day.monthValue-1,day.dayOfMonth).show()
                }) { Text(i.date ?: s("places.date")) }
                if(i.date!=null) TextButton({ i=i.copy(date=null) }) { Text(s("places.weekly")) }
                else FlowRow { (0..6).forEach { day -> FilterChip(i.weekday==day,{i=i.copy(weekday=day)},{Text(java.time.DayOfWeek.of(day+1).getDisplayName(java.time.format.TextStyle.SHORT,java.util.Locale(LocalLanguage.current)))}) } }
                TimeInput(s("places.start"),i.start) { i=i.copy(start=it) }
                TimeInput(s("places.end"),i.end,allowMidnight=true) { i=i.copy(end=it) }
                Text(s("registration.address"))
                places.forEach { place -> Row { RadioButton(i.workplaceId==place.id,{i=i.copy(workplaceId=place.id)}); Text(place.label) } }
                if(overlapping) Hint(s("places.validation"))
            }
        }, confirmButton={ TextButton({
            val all=p.workIntervals.orEmpty()
            val updated = if(all.any {it.id==i.id}) all.map {if(it.id==i.id)i else it} else all+i
            onChange(p.copy(workIntervals=updated.map { interval ->
                if (if (i.date != null) interval.date == i.date else interval.date == null && interval.weekday == i.weekday) interval.copy(workplaceId=i.workplaceId) else interval
            })); editing=null
        },enabled=i.end>i.start && !overlapping) {Text(s("more.saveChanges"))} },
        dismissButton={TextButton({editing=null}){Text(s("registration.cancel"))}})
    }
}

@Composable fun AddressChangeReview(dependencies: AppDependencies) {
    val vm = profileViewModel(dependencies)
    val pending=vm.pendingAddressChange ?: return
    var showList by remember(pending) { mutableStateOf(false) }
    var detail by remember(pending) { mutableStateOf(false) }
    fun cancel() = vm.cancelAddressChange()
    if (!showList) AlertDialog(onDismissRequest={cancel()}, title={Text(s("places.review"))},text={Text(s("places.reviewHint"))},
        confirmButton={TextButton({showList=true}){Text(s("places.showClients"))}},
        dismissButton={TextButton({cancel()}){Text(s("places.cancel"))}})
    else Dialog({cancel()},properties=DialogProperties(usePlatformDefaultWidth=false)) {
        Surface(Modifier.fillMaxSize(),color=Soft) {
            if(detail) ClientDetail(dependencies, allowBooking=false) { detail=false }
            else Column(Modifier.safeDrawingPadding()) {
                PageTop(s("places.showClients"), onBack = { cancel() })
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
                    Hint(s("places.reviewHint"))
                    pending.second.affected.forEach { item ->
                        CardBlock(Modifier.fillMaxWidth()) {
                            TextButton({dependencies.router.selectedClient=item.clientId;detail=true}) {Text(item.clientName)}
                            Text(dateLabel(dayOf(item.start).toString(),LocalLanguage.current)+" · "+timeOf(item.start))
                            Hint(s("places.old")+": "+item.oldWorkplace?.label.orEmpty())
                            Hint(s("places.new")+": "+item.newWorkplace?.label.orEmpty())
                        }
                    }
                }
                Column(Modifier.padding(20.dp)) {
                    Action(s("places.confirm"),!vm.busy) {vm.save(pending.second.token)}
                    TextButton({cancel()},enabled=!vm.busy){Text(s("places.cancel"))}
                }
            }
        }
    }
}
