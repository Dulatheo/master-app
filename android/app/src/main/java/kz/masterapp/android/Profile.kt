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
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kz.masterapp.android.features.account.AccountDeletionCodeScreen
import kz.masterapp.android.features.account.DeleteAccountButton
import kz.masterapp.android.features.account.accountDeletionViewModel
import kz.masterapp.android.features.support.SupportHelpButton
import kz.masterapp.android.features.registration.profileViewModel
import kz.masterapp.core.*
import java.io.ByteArrayOutputStream
import java.time.LocalDate

@Composable fun ProfileScreen(dependencies: AppDependencies) {
    val vm = profileViewModel(dependencies)
    val session = dependencies.session
    val deletion = accountDeletionViewModel(dependencies)
    // The deletion's code step replaces the page; its own Back returns here.
    if (deletion.codeStep) { AccountDeletionCodeScreen(deletion); return }
    val p = vm.draft
    val scroll = rememberScrollState()
    LaunchedEffect(vm.step) { scroll.scrollTo(0) }
    val onboarding = vm.registering
    val servicesSettings = !onboarding && vm.step == 1
    val workplaceSettings = !onboarding && vm.step == 2
    var addServiceRequest by remember { mutableIntStateOf(0) }
    var addWorkplaceRequest by remember { mutableIntStateOf(0) }
    // Settings open one section as a single page; only registration pages through steps.
    val changed = !onboarding && p != vm.saved
    var discard by remember { mutableStateOf(false) }
    val back = { if (!vm.busy && !vm.photoProcessing) { if (onboarding) { if (vm.step > 0) vm.step-- } else if (changed && !servicesSettings && !workplaceSettings) discard = true else vm.leave() } }
    // Registration is a signed-in root flow. System Back on its first step exits the activity.
    BackHandler(enabled = !onboarding || vm.step > 0) { back() }
    val names = listOf("registration.aboutYouTitle", "registration.myServicesTitle", "places.title", "registration.workingHoursTitle")
    Column(Modifier.fillMaxSize()) {
        // Registration screens offer help; the settings pages opened from More do not need it.
        val help: @Composable () -> Unit = { if (onboarding) SupportHelpButton(dependencies) }
        if (onboarding && vm.step == 0) ScreenHeader(s(names[0]), trailing = help)
        else PageTop(s(if (!onboarding && vm.step == 0) "more.profile" else names[vm.step]), back, help)
        Column(Modifier.weight(1f).verticalScroll(scroll).padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            when (vm.step) {
                0 -> { RegistrationAbout(dependencies); if (!onboarding) DeleteAccountButton(deletion) }
                1 -> {
                    Hint(s("registration.myServicesSubtitle"))
                    ServicesEditor(p.services, { if (servicesSettings) vm.saveServices(it) else vm.set(p.copy(services = it)) }, bookingSettings = dependencies.bookingSettings, busy = vm.busy,
                        showAddButton = !servicesSettings, addRequest = addServiceRequest, enabled = !vm.busy)
                }
                2 -> WorkplacesEditor(p, addWorkplaceRequest, enabled = !vm.busy) { if (!vm.busy) { vm.set(it); if (workplaceSettings) vm.save(stayInEditor = true) } }
                3 -> WorkIntervalsEditor(p) { vm.set(it) }
            }
            Spacer(Modifier.height(12.dp))
        }
        Surface(color = MaterialTheme.colorScheme.surface) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (vm.step == 2) Action(s("places.add"), !vm.busy && p.workplaces.orEmpty().size < 30) {
                    // The server refuses more places than the master already has, beyond one, without Premium.
                    if (workplaceSettings && dependencies.subscription.isLocked && p.workplaces.orEmpty().isNotEmpty()) dependencies.router.openPaywall()
                    else addWorkplaceRequest++
                }
                if (workplaceSettings) { /* Address changes save as each edit is completed. */ }
                else if (servicesSettings) Action(s("registration.addService"), !vm.busy && p.services.size < 100) { addServiceRequest++ }
                else if (onboarding && vm.step < names.lastIndex) Action(s("registration.next"), !vm.busy && !vm.photoProcessing && ((vm.step != 0 || p.firstName.isNotBlank()) && (vm.step != 2 || !p.workplaces.isNullOrEmpty()))) { vm.step++ }
                else Action(s(if (onboarding) "registration.done" else "more.saveChanges"), !vm.busy && !vm.photoProcessing, dark = onboarding) {
                    val dobValid = p.dateOfBirth == null || runCatching { LocalDate.parse(p.dateOfBirth) <= today() }.getOrDefault(false)
                    if (p.workplaces.isNullOrEmpty() || p.workIntervals.isNullOrEmpty() || p.firstName.isBlank() || !dobValid || !validHours(p.hours) || p.services.any { it.name.isBlank() || it.minutes !in 5..720 || it.priceMinor !in 0..1_000_000_000L }) session.error = ApiFailure(key = "android.profileValidation") else vm.save()
                }
                if (onboarding) RegistrationProgress(vm.step, names.size)
            }
        }
    }
    if (discard) Confirm(s("android.discard"), s("android.discardBody"), s("newAppointment.discardChanges"), { discard = false }) {
        discard = false; vm.leave()
    }
}
@Composable fun TimeInput(label: String, minutes: Int, allowMidnight: Boolean = false, onChange: (Int) -> Unit) {
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(label)
        TextButton({ android.app.TimePickerDialog(context, { _, h, m -> onChange(if (allowMidnight && h == 0 && m == 0) 1440 else h * 60 + m) }, minutes / 60 % 24, minutes % 60, true).show() }) { Text(minuteLabel(minutes)) }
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
