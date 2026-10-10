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
import androidx.compose.ui.platform.testTag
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
    val back = { if (!state.busy && !state.photoProcessing) { if (onboarding) { if (state.profileStep > 0) state.profileStep-- } else discard = true } }
    // Registration is a signed-in root flow. System Back on its first step exits the activity.
    BackHandler(enabled = !onboarding || state.profileStep > 0) { back() }
    val names = listOf("registration.aboutYouTitle", "registration.myServicesTitle", "registration.workplaceTitle", "registration.workingHoursTitle")
    Column(Modifier.fillMaxSize()) {
        if (onboarding && state.profileStep == 0) ScreenHeader(s(names[0]))
        else PageTop(s(if (onboarding) names[state.profileStep] else "more.profile"), back)
        Column(Modifier.weight(1f).verticalScroll(scroll).padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            if (!onboarding) Heading(s(names[state.profileStep]))
            when (state.profileStep) {
                0 -> RegistrationAbout(state)
                1 -> {
                    Hint(s("registration.myServicesSubtitle"))
                    ServicesEditor(p.services, { state.editProfile = p.copy(services = it) })
                }
                2 -> {
                    WorkplaceEditor(p) { state.editProfile = it }
                    ProfilePhotos(state)
                }
                3 -> HoursEditor(p.hours, { state.editProfile = p.copy(hours = it) })
            }
            Spacer(Modifier.height(12.dp))
        }
        Surface(color = MaterialTheme.colorScheme.surface) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (onboarding && state.profileStep < names.lastIndex) Action(s("registration.next"), !state.busy && !state.photoProcessing && (state.profileStep != 0 || p.firstName.isNotBlank())) { state.profileStep++ }
                else Action(s(if (onboarding) "registration.done" else "more.saveChanges"), !state.busy && !state.photoProcessing, dark = onboarding) {
                    val dobValid = p.dateOfBirth == null || runCatching { LocalDate.parse(p.dateOfBirth) <= today() }.getOrDefault(false)
                    if (p.firstName.isBlank() || !dobValid || !validHours(p.hours) || p.services.any { it.name.isBlank() || it.minutes !in 5..720 || it.priceMinor !in 0..1_000_000_000L }) state.error = ApiFailure(key = "android.profileValidation") else state.saveProfile()
                }
                RegistrationProgress(state.profileStep, names.size)
                if (!onboarding) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    if (state.profileStep > 0) TextButton({ state.profileStep-- }, enabled = !state.busy) { Text(s("registration.back")) }
                    if (!onboarding && state.profileStep < names.lastIndex) TextButton({ state.profileStep++ }, enabled = !state.busy) { Text(s("registration.next")) }
                }
            }
        }
    }
    if (discard) Confirm(s("android.discard"), s("android.discardBody"), s("newAppointment.discardChanges"), { discard = false }) {
        discard = false; state.route = "main"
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
    var processing by remember { mutableStateOf(false) }
    var category by rememberSaveable { mutableStateOf("work") }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            processing = true
            try {
                val data = preparePhoto(context, uri)
                val current = state.editProfile
                val photo = Photo(data = data, category = category)
                state.editProfile = current.copy(photos = current.photos.copy(portfolio = (current.photos.portfolio + photo).take(6)))
            } catch (e: Exception) { state.error = ApiFailure(key = "backend.photoInvalid") } finally { processing = false }
        }
    }
    val p = state.editProfile
    CardBlock {
        Heading(s("registration.portfolioTitle")); Hint(s("bookingPage.photoHint"))
        p.photos.portfolio.forEach { photo ->
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                PhotoView(photo, state.api, Modifier.size(90.dp))
                Column { Text(s("bookingPage.photo.${photo.category ?: "work"}")); TextButton({ state.editProfile = p.copy(photos = p.photos.copy(portfolio = p.photos.portfolio.filterNot { it.id == photo.id })) }) { Text(s("backend.removePhoto")) } }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("work", "diploma", "workplace").forEach { id -> FilterChip(category == id, { category = id }, { Text(s("bookingPage.photo.$id")) }) } }
        OutlinedButton({ picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, enabled = !processing && !state.busy && p.photos.portfolio.size < 6) { Text(s("registration.portfolioAdd")) }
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
