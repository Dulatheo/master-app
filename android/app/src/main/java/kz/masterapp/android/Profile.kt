package kz.masterapp.android

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.util.Base64
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kz.masterapp.core.*
import java.io.ByteArrayOutputStream
import java.time.LocalDate

@Composable fun ProfileScreen(state: AppState) {
    val p = state.editProfile
    val scroll = rememberScrollState()
    LaunchedEffect(state.profileStep) { scroll.scrollTo(0) }
    val onboarding = state.workspace?.master?.profileComplete != true
    var discard by remember { mutableStateOf(false) }
    val back = { if (!state.busy) { if (onboarding && state.profileStep > 0) state.profileStep-- else discard = true } }
    BackHandler { back() }
    val names = listOf("registration.aboutYouTitle", "registration.myWorkTitle", "registration.myServicesTitle", "registration.workplaceTitle", "registration.workingHoursTitle")
    Column(Modifier.fillMaxSize()) {
        PageTop(s(if (onboarding) names[state.profileStep] else "more.profile"), back)
        Column(Modifier.weight(1f).verticalScroll(scroll).padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Hint(s("android.step", state.profileStep + 1, 5))
            if (!onboarding) Heading(s(names[state.profileStep]))
            when (state.profileStep) {
                0 -> CardBlock {
                    Field(s("registration.firstName"), p.firstName, { state.editProfile = p.copy(firstName = it) }, maxLength = 100)
                    Field(s("registration.lastName"), p.lastName, { state.editProfile = p.copy(lastName = it) }, maxLength = 100)
                    Field(s("registration.email"), p.email, { state.editProfile = p.copy(email = it) }, KeyboardType.Email, maxLength = 254)
                    Field(s("registration.dateOfBirth") + " (YYYY-MM-DD)", p.dateOfBirth.orEmpty(), { state.editProfile = p.copy(dateOfBirth = it.ifBlank { null }) }, maxLength = 10)
                }
                1 -> {
                    CardBlock {
                        Field(s("registration.specialization"), p.specialization.orEmpty(), { state.editProfile = p.copy(specialization = it.ifBlank { null }) }, maxLength = 200)
                        Heading(s("registration.yearsOfExperience"))
                        listOf("registrationMocks.experienceUnder1", "registrationMocks.experience1to3", "registrationMocks.experience3to5", "registrationMocks.experience5plus").forEachIndexed { index, key ->
                            Row(Modifier.fillMaxWidth().clickable { state.editProfile = p.copy(experienceIndex = index) }, verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                                RadioButton(p.experienceIndex == index, { state.editProfile = p.copy(experienceIndex = index) }); Text(s(key))
                            }
                        }
                    }
                    ProfilePhotos(state)
                }
                2 -> {
                    Hint(s("registration.myServicesSubtitle"))
                    ServicesEditor(p.services, { state.editProfile = p.copy(services = it) })
                }
                3 -> CardBlock {
                    Field(s("registration.city"), p.city, { state.editProfile = p.copy(city = it) }, maxLength = 100)
                    Field(s("registration.region"), p.region, { state.editProfile = p.copy(region = it) }, maxLength = 100)
                    Field(s("registration.address"), p.address, { state.editProfile = p.copy(address = it) }, maxLength = 300)
                    Field(s("registration.apartment"), p.apartment, { state.editProfile = p.copy(apartment = it) }, maxLength = 50)
                    Field(s("registration.floor"), p.floor, { state.editProfile = p.copy(floor = it) }, maxLength = 50)
                    Field(s("registration.entrance"), p.entrance, { state.editProfile = p.copy(entrance = it) }, maxLength = 50)
                    Field(s("registration.additionalInfo"), p.additionalInfo, { state.editProfile = p.copy(additionalInfo = it) }, multiline = true, maxLength = 2000)
                }
                4 -> HoursEditor(p.hours, { state.editProfile = p.copy(hours = it) })
            }
            Spacer(Modifier.height(12.dp))
        }
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (onboarding && state.profileStep < 4) Action(s("registration.next"), !state.busy && (state.profileStep != 0 || p.firstName.isNotBlank())) { state.profileStep++ }
            else Action(s("more.saveChanges"), !state.busy) {
                val dobValid = p.dateOfBirth == null || runCatching { LocalDate.parse(p.dateOfBirth) <= today() }.getOrDefault(false)
                if (p.firstName.isBlank() || !dobValid || !validHours(p.hours) || p.services.any { it.name.isBlank() || it.minutes !in 5..720 || it.priceMinor !in 0..1_000_000_000L }) state.error = ApiFailure(key = "android.profileValidation") else state.saveProfile()
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                if (state.profileStep > 0) TextButton({ state.profileStep-- }, enabled = !state.busy) { Text(s("registration.back")) }
                if (!onboarding && state.profileStep < 4) TextButton({ state.profileStep++ }, enabled = !state.busy) { Text(s("registration.next")) }
            }
        }
    }
    if (discard) Confirm(s("android.discard"), s("android.discardBody"), s(if (onboarding) "more.logOut" else "newAppointment.discardChanges"), { discard = false }) {
        discard = false; if (onboarding) state.logout() else state.route = "main"
    }
}
@Composable fun ServicesEditor(services: List<Service>, onChange: (List<Service>) -> Unit) {
    var editing by remember { mutableStateOf<Service?>(null) }
    services.forEach { service ->
        CardBlock {
            Heading(service.name); Hint("${service.minutes} ${s("home.minutes")} · ${money(service.priceMinor)}")
            Row {
                TextButton({ editing = service }) { Text(s("android.edit")) }
                TextButton({ onChange(services.filterNot { it.id == service.id }) }) { Text(s("android.remove"), color = MaterialTheme.colorScheme.error) }
            }
        }
    }
    if (services.isEmpty()) Hint(s("registration.noServicesTitle"))
    OutlinedButton({ editing = Service() }, enabled = services.size < 100, modifier = Modifier.fillMaxWidth()) { Text(s("registration.addService")) }
    editing?.let { item -> ServiceDialog(item, { editing = null }) { updated ->
        onChange(if (services.any { it.id == updated.id }) services.map { if (it.id == updated.id) updated else it } else services + updated); editing = null
    } }
}
@Composable fun ServiceDialog(service: Service, onDismiss: () -> Unit, onSave: (Service) -> Unit) {
    var name by rememberSaveable(service.id) { mutableStateOf(service.name) }
    var price by rememberSaveable(service.id) { mutableStateOf(priceInput(service.priceMinor)) }
    var duration by rememberSaveable(service.id) { mutableStateOf(service.minutes.toString()) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(s("newAppointment.service")) }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Field(s("registration.service"), name, { name = it }, maxLength = 200)
            Field(s("newAppointment.priceFieldLabel"), price, { price = it }, KeyboardType.Decimal, maxLength = 12)
            Field(s("registration.duration") + " · " + s("registration.minutes"), duration, { duration = it }, KeyboardType.Number, maxLength = 3)
            Hint(s("backend.invalidService"))
        }
    }, confirmButton = { TextButton({ onSave(service.copy(name = name.trim(), priceMinor = parsePrice(price)!!, minutes = duration.toInt())) }, enabled = name.isNotBlank() && parsePrice(price) != null && duration.toIntOrNull() in 5..720) { Text(s("more.saveChanges")) } }, dismissButton = { TextButton(onDismiss) { Text(s("registration.cancel")) } })
}
@Composable fun HoursEditor(hours: Hours, onChange: (Hours) -> Unit) {
    CardBlock {
        Hint(s("android.timezone"))
        Heading(s("registration.workingHoursSubtitle"))
        listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun").forEachIndexed { i, day ->
            Toggle(s("weekday.$day"), i in hours.weekdays) { onChange(hours.copy(weekdays = if (it) (hours.weekdays + i).sorted() else hours.weekdays - i)) }
        }
        Heading(s("registration.workingHours"))
        TimeInput(s("registration.timeFrom"), hours.start) { onChange(hours.copy(start = it)) }
        TimeInput(s("registration.timeTo"), hours.end, true) { onChange(hours.copy(end = it)) }
        Heading(s("registration.breakTime"))
        TimeInput(s("registration.timeFrom"), hours.breakStart) { onChange(hours.copy(breakStart = it)) }
        TimeInput(s("registration.timeTo"), hours.breakEnd, true) { onChange(hours.copy(breakEnd = it)) }
        if (!validHours(hours)) Text(s("more.hoursValidationHint"), color = MaterialTheme.colorScheme.error)
    }
}
@Composable fun TimeInput(label: String, minutes: Int, allowMidnight: Boolean = false, onChange: (Int) -> Unit) {
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(label)
        TextButton({ android.app.TimePickerDialog(context, { _, h, m -> onChange(if (allowMidnight && h == 0 && m == 0) 1440 else h * 60 + m) }, minutes / 60 % 24, minutes % 60, true).show() }) { Text(minuteLabel(minutes)) }
    }
}
@Composable fun ProfilePhotos(state: AppState) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var target by rememberSaveable { mutableStateOf("avatar") }
    var processing by remember { mutableStateOf(false) }
    var category by rememberSaveable { mutableStateOf("work") }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            processing = true
            try {
                val data = preparePhoto(context, uri)
                val current = state.editProfile
                val photo = Photo(data = data, category = if (target == "avatar") null else category)
                state.editProfile = current.copy(photos = if (target == "avatar") current.photos.copy(avatar = photo) else current.photos.copy(portfolio = (current.photos.portfolio + photo).take(6)))
            } catch (e: Exception) { state.error = ApiFailure(key = "backend.photoInvalid") } finally { processing = false }
        }
    }
    val p = state.editProfile
    CardBlock {
        Heading(s("registration.photoTitle"))
        p.photos.avatar?.let { photo -> PhotoView(photo, state.api, Modifier.size(100.dp)); TextButton({ state.editProfile = p.copy(photos = p.photos.copy(avatar = null)) }) { Text(s("backend.removePhoto")) } }
        OutlinedButton({ target = "avatar"; picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, enabled = !processing && !state.busy) { Text(s("registration.photoUpload")) }
        Heading(s("registration.portfolioTitle")); Hint(s("bookingPage.photoHint"))
        p.photos.portfolio.forEach { photo ->
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                PhotoView(photo, state.api, Modifier.size(90.dp))
                Column { Text(s("bookingPage.photo.${photo.category ?: "work"}")); TextButton({ state.editProfile = p.copy(photos = p.photos.copy(portfolio = p.photos.portfolio.filterNot { it.id == photo.id })) }) { Text(s("backend.removePhoto")) } }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("work", "diploma", "workplace").forEach { id -> FilterChip(category == id, { category = id }, { Text(s("bookingPage.photo.$id")) }) } }
        OutlinedButton({ target = "portfolio"; picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, enabled = !processing && !state.busy && p.photos.portfolio.size < 6) { Text(s("registration.portfolioAdd")) }
        Hint(s(if (processing) "android.photoBusy" else "backend.photosSaveHint"))
    }
}
suspend fun preparePhoto(context: android.content.Context, uri: Uri): String = withContext(Dispatchers.IO) {
    val bitmap = if (Build.VERSION.SDK_INT >= 28) ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
        val ratio = minOf(1.0, 1600.0 / maxOf(info.size.width, info.size.height))
        decoder.setTargetSize((info.size.width * ratio).toInt().coerceAtLeast(1), (info.size.height * ratio).toInt().coerceAtLeast(1))
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
    } else {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, options) }
        options.inSampleSize = 1
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 1600) options.inSampleSize *= 2
        options.inJustDecodeBounds = false
        val raw = context.contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, options) } ?: error("Invalid image")
        val exif = context.contentResolver.openInputStream(uri)!!.use { ExifInterface(it) }
        val matrix = Matrix().apply {
            if (exif.isFlipped) postScale(-1f, 1f)
            postRotate(exif.rotationDegrees.toFloat())
        }
        if (matrix.isIdentity) raw else Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true).also { if (it !== raw) raw.recycle() }
    }
    try {
        var quality = 85
        var bytes: ByteArray
        do { bytes = ByteArrayOutputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it); it.toByteArray() }; quality -= 10 } while (bytes.size > 1_048_576 && quality >= 35)
        require(bytes.size <= 1_048_576)
        Base64.encodeToString(bytes, Base64.NO_WRAP)
    } finally { bitmap.recycle() }
}
@Composable fun PhotoView(photo: Photo?, api: Api?, modifier: Modifier = Modifier) {
    var bitmap by remember(photo?.id, api?.session?.masterId) { mutableStateOf<Bitmap?>(null) }
    var failed by remember(photo?.id) { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(photo?.id, api?.session?.masterId, retry) {
        if (photo == null) return@LaunchedEffect
        failed = false
        try { bitmap = withContext(Dispatchers.IO) { val bytes = photo.data?.let { Base64.decode(it, Base64.NO_WRAP) } ?: api?.photo(photo.id); bytes?.let { BitmapFactory.decodeByteArray(it, 0, it.size) } } }
        catch (e: Exception) { failed = true }
    }
    Surface(modifier.clip(MaterialTheme.shapes.medium).clickable(enabled = failed) { retry++ }, color = Mint) {
        if (bitmap != null) Image(bitmap!!.asImageBitmap(), s("registration.photoTitle"), contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        else Box(contentAlignment = androidx.compose.ui.Alignment.Center) { Text(if (failed) "↻" else "M", color = Green, modifier = Modifier.padding(12.dp)) }
    }
}
