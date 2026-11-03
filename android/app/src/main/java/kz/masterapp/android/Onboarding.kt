@file:OptIn(ExperimentalLayoutApi::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.isActive
import kz.masterapp.android.features.bookingsettings.bookingSettingsViewModel
import kz.masterapp.android.features.registration.profileViewModel
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

// Onboarding from `Onboarding.dc.html`: three intro slides before phone entry
// and the "all set" screen after the first profile save.

private val CanvasTint = Color(0xFFE7F5EF)
private val RingTint = Color(0xFFC9EBDC)
private val Lavender = Color(0xFFECE6FB)
private val Purple = Color(0xFF7B5BD6)
private val Amber = Color(0xFFF0B85A)
private val LiveDot = Color(0xFF2FD29C)
private val AvatarTint = Color(0xFFEEF6F3)
private val DotIdle = Color(0xFFD6DEE2)
private val Faint = Color(0xFF9AA2AA)
private val CanvasWidth = 358.dp
private val CanvasHeight = 400.dp
private const val SlideCount = 3

/** Intro shown once per install. The illustration morphs between slides; the copy fades up. */
@Composable fun OnboardingScreen(dependencies: AppDependencies) {
    val registration = dependencies.registration
    var step by rememberSaveable { mutableIntStateOf(0) }
    val swipe = with(LocalDensity.current) { 50.dp.toPx() }
    BackHandler(step > 0) { step-- }
    BoxWithConstraints(Modifier.fillMaxSize().testTag("onboarding").pointerInput(step) {
        var total = 0f
        detectHorizontalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
            if (total < -swipe && step < SlideCount - 1) step++ else if (total > swipe && step > 0) step--
        }) { _, delta -> total += delta }
    }) {
        val scale = canvasScale(maxWidth - 32.dp, maxHeight - 340.dp)
        Column(Modifier.fillMaxSize()) {
            ScaledCanvas(scale, Modifier.padding(top = 8.dp).align(Alignment.CenterHorizontally)) { OnboardingIllustration(step) }
            Column(Modifier.fillMaxWidth().padding(top = 26.dp, start = 24.dp, end = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                SlideDots(step)
                key(step) {
                    FadeUp {
                        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                            Text(s("onboarding.slide${step + 1}Title"), fontSize = 26.sp, lineHeight = 30.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.52).sp, color = Ink)
                            Text(s("onboarding.slide${step + 1}Body"), fontSize = 14.5.sp, lineHeight = 21.75.sp, color = Muted)
                        }
                    }
                }
            }
            Spacer(Modifier.weight(1f))
            Column(Modifier.fillMaxWidth().padding(start = 22.dp, end = 22.dp, bottom = 22.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                PillButton(s(if (step == SlideCount - 1) "onboarding.start" else "onboarding.next"), Modifier.testTag("onboarding-next")) {
                    if (step < SlideCount - 1) step++ else registration.finishIntro()
                }
                // Kept in layout on every slide so the button never jumps.
                val linkAlpha by animateFloatAsState(if (step == 0) 1f else 0f, tween(400), label = "sign-in")
                Row(Modifier.fillMaxWidth().height(18.dp).graphicsLayer { alpha = linkAlpha }, horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    Text(s("onboarding.haveAccount") + " ", fontSize = 13.sp, color = Muted)
                    Text(s("onboarding.signIn"), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Green,
                        modifier = Modifier.testTag("onboarding-sign-in").then(if (step == 0) Modifier.clickable { registration.finishIntro() } else Modifier))
                }
            }
        }
    }
}

/** Shown once after the first profile save, before the tab shell. */
@Composable fun RegistrationDoneScreen(dependencies: AppDependencies) {
    val context = LocalContext.current
    val vm = profileViewModel(dependencies)
    val settings = bookingSettingsViewModel(dependencies)
    val router = dependencies.router
    val link = if (settings.enabled) settings.link else null
    val name = vm.firstName
    BackHandler { vm.leave() }
    BoxWithConstraints(Modifier.fillMaxSize().testTag("registration-done")) {
        val scale = canvasScale(maxWidth - 32.dp, maxHeight - 360.dp)
        Column(Modifier.fillMaxSize()) {
            ScaledCanvas(scale, Modifier.padding(top = 8.dp).align(Alignment.CenterHorizontally)) {
                DoneIllustration(link?.substringAfter("://"))
            }
            Column(Modifier.fillMaxWidth().padding(top = 26.dp, start = 24.dp, end = 24.dp), verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(if (name.isEmpty()) s("onboarding.doneTitle") else s("onboarding.doneTitleNamed", name), fontSize = 26.sp, lineHeight = 30.sp,
                    fontWeight = FontWeight.Bold, letterSpacing = (-0.52).sp, color = Ink, textAlign = TextAlign.Center)
                Text(s("onboarding.doneBody"), fontSize = 14.5.sp, lineHeight = 21.75.sp, color = Muted, textAlign = TextAlign.Center)
            }
            Spacer(Modifier.weight(1f))
            Column(Modifier.fillMaxWidth().padding(start = 22.dp, end = 22.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                PillButton(s("onboarding.doneInvite"), Modifier.testTag("done-invite"), icon = { Icon(Icons.Rounded.IosShare, null, Modifier.size(18.dp)) }) {
                    // Without a published page this opens More, where booking is switched on.
                    shareBookingLink(context, settings)
                }
                PillButton(s("onboarding.doneAddAppointment"), Modifier.testTag("done-add-booking"), container = Color.White, content = Green) { vm.startFirstBooking() }
                TextButton({ router.closeToMain(); router.tab = 1 },Modifier.padding(top = 4.dp).testTag("done-schedule")) {
                    Text(s("onboarding.doneSchedule"), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, color = Green)
                }
            }
        }
    }
}

@Composable private fun PillButton(label: String, modifier: Modifier = Modifier, container: Color = Green, content: Color = Color.White,
                                   icon: (@Composable () -> Unit)? = null, onClick: () -> Unit) {
    Button(onClick, modifier.fillMaxWidth(), shape = CircleShape, contentPadding = PaddingValues(vertical = 16.dp),
        colors = ButtonDefaults.buttonColors(containerColor = container, contentColor = content),
        elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp)) {
        if (icon != null) { icon(); Spacer(Modifier.width(9.dp)) }
        Text(label, fontSize = 14.5.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable private fun SlideDots(current: Int) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        repeat(SlideCount) { index ->
            val width by animateDpAsState(if (index == current) 22.dp else 5.dp, tween(400), label = "dot-width")
            val color by animateColorAsState(if (index == current) Green else DotIdle, tween(400), label = "dot-color")
            Box(Modifier.size(width, 5.dp).background(color, CircleShape))
        }
    }
}

/** Plays the prototype's `obIn`: fade in while rising 10 dp, once per composition. */
@Composable private fun FadeUp(content: @Composable () -> Unit) {
    val progress = remember { Animatable(0f) }
    LaunchedEffect(Unit) { progress.animateTo(1f, tween(550, easing = EaseInOut)) }
    Box(Modifier.graphicsLayer { alpha = progress.value; translationY = (1 - progress.value) * 10.dp.toPx() }) { content() }
}

private fun canvasScale(width: Dp, maxHeight: Dp) = max(0.5f, min(width / CanvasWidth, maxHeight / CanvasHeight))

/** Lays out the fixed 358x400 design canvas at [scale], occupying only its scaled size. */
@Composable private fun ScaledCanvas(scale: Float, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    // Illustration text keeps the design's size regardless of the system font scale.
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, 1f)) {
        Box(modifier.layout { measurable, _ ->
            val w = CanvasWidth.roundToPx(); val h = CanvasHeight.roundToPx()
            val placeable = measurable.measure(Constraints.fixed(w, h))
            layout((w * scale).toInt(), (h * scale).toInt()) {
                placeable.placeWithLayer(0, 0) { scaleX = scale; scaleY = scale; transformOrigin = TransformOrigin(0f, 0f) }
            }
        }.clearAndSetSemantics {}) { content() }
    }
}

// MARK: - Intro illustration

private data class Pose(val x: Float, val y: Float, val r: Float = 0f, val s: Float = 1f, val o: Float = 1f)

/** Pose of each piece on slides 1, 2 and 3. */
private object Poses {
    val ring = listOf(Pose(150f, -90f), Pose(-110f, 150f, s = 1.15f), Pose(170f, 170f, s = .9f))
    val day = listOf(Pose(61f, 64f, -3f), Pose(112f, 150f, 3f, .86f), Pose(4f, 18f, -3f, .8f))
    val free = listOf(Pose(168f, 300f), Pose(200f, 330f, o = 0f), Pose(200f, 330f, o = 0f))
    val link = listOf(Pose(20f, -40f, o = 0f), Pose(20f, 30f), Pose(20f, -60f, o = 0f))
    val qr = listOf(Pose(-120f, 120f, -10f, o = 0f), Pose(22f, 92f, -4f), Pose(-120f, 120f, o = 0f))
    val toast = listOf(Pose(240f, 70f, s = .7f, o = 0f), Pose(196f, 98f), Pose(240f, 40f, s = .7f, o = 0f))
    val client = listOf(Pose(110f, 420f, o = 0f), Pose(110f, 420f, o = 0f), Pose(96f, 112f, 2f))
    val slots = listOf(Pose(28f, 420f, o = 0f), Pose(28f, 420f, o = 0f), Pose(28f, 302f))
}

/** One canvas built from the same pieces on every slide; changing [step] moves them to new spots. */
@Composable fun OnboardingIllustration(step: Int) {
    Box(Modifier.size(CanvasWidth, CanvasHeight).clip(RoundedCornerShape(32.dp)).background(CanvasTint)) {
        Piece(step, Poses.ring, 0) { SpinningRing() }
        Piece(step, Poses.qr, 400) { QrCard() }
        Piece(step, Poses.day, 0) { DayCard(step) }
        Piece(step, Poses.link, 1200) { LinkPill("tolyq.app/aigerim") }
        Piece(step, Poses.free, 2000) { FreePill() }
        Piece(step, Poses.toast, 800) { NewBookingToast() }
        Piece(step, Poses.client, 1600) { ClientCard() }
        Piece(step, Poses.slots, 2400) { Slots() }
    }
}

private val MoveEasing = CubicBezierEasing(.65f, 0f, .25f, 1f)

@Composable private fun Piece(step: Int, poses: List<Pose>, floatDelayMs: Int, content: @Composable () -> Unit) {
    val pose = poses[step]
    val move = tween<Float>(900, easing = MoveEasing)
    val x by animateFloatAsState(pose.x, move, label = "x")
    val y by animateFloatAsState(pose.y, move, label = "y")
    val r by animateFloatAsState(pose.r, move, label = "r")
    val s by animateFloatAsState(pose.s, move, label = "s")
    val o by animateFloatAsState(pose.o, tween(550, easing = EaseInOut), label = "o")
    val lift = floatLift(floatDelayMs)
    Box(Modifier.wrapContentSize(Alignment.TopStart, unbounded = true).graphicsLayer {
        translationX = x.dp.toPx(); translationY = (y + lift.value).dp.toPx()
        rotationZ = r; scaleX = s; scaleY = s; alpha = o
    }) { content() }
}

/** The 6 px, 6 s bob every piece does, starting after [delayMs]. */
@Composable private fun floatLift(delayMs: Int): State<Float> =
    rememberInfiniteTransition(label = "float").animateFloat(0f, -6f,
        infiniteRepeatable(tween(3000, easing = EaseInOut), RepeatMode.Reverse, StartOffset(delayMs)), label = "lift")

/** Soft halo growing to 7 dp and fading, like the prototype's `obPulse`. */
@Composable private fun pulse(active: Boolean, periodMs: Int, corner: Dp): Modifier {
    if (!active) return Modifier
    val p = rememberInfiniteTransition(label = "pulse").animateFloat(0f, 1f,
        infiniteRepeatable(tween(periodMs / 2, easing = EaseInOut), RepeatMode.Reverse), label = "pulse")
    return Modifier.drawBehind {
        val spread = 7.dp.toPx() * p.value
        drawRoundRect(Green.copy(alpha = .35f * (1 - p.value)), Offset(-spread, -spread), Size(size.width + 2 * spread, size.height + 2 * spread),
            CornerRadius(corner.toPx() + spread))
    }
}

@Composable private fun CanvasText(text: String, size: Float, weight: FontWeight, color: Color, modifier: Modifier = Modifier) =
    Text(text, modifier, color = color, fontSize = size.sp, lineHeight = (size * 1.3f).sp, fontWeight = weight, maxLines = 1, softWrap = false)

@Composable private fun IllusCard(width: Dp, content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(20.dp)
    Column(Modifier.width(width).shadow(14.dp, shape, ambientColor = Ink.copy(alpha = .09f), spotColor = Ink.copy(alpha = .14f))
        .background(Color.White, shape).padding(14.dp), content = content)
}

@Composable private fun SpinningRing() {
    val turn = rememberInfiniteTransition(label = "ring").animateFloat(0f, 360f, infiniteRepeatable(tween(60_000, easing = LinearEasing)), label = "turn")
    Canvas(Modifier.size(260.dp).graphicsLayer { rotationZ = turn.value }) {
        drawCircle(RingTint, radius = 100.dp.toPx(), style = Stroke(30.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(45.6.dp.toPx(), 6.8.dp.toPx()))))
    }
}

@Composable private fun DayCard(step: Int) {
    val isNew = step == 1
    val rowHeight by animateDpAsState(if (step == 0) 0.dp else 42.dp, tween(700, easing = EaseInOut), label = "new-row")
    val rowTint by animateColorAsState(if (isNew) Mint else Mint.copy(alpha = 0f), tween(700), label = "new-tint")
    IllusCard(236.dp) {
        Row(Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, bottom = 6.dp), verticalAlignment = Alignment.Bottom) {
            CanvasText(s("onboarding.illusToday"), 13f, FontWeight.Bold, Ink, Modifier.weight(1f))
            CanvasText(s(if (step == 0) "onboarding.illusCount3" else "onboarding.illusCount4"), 10.5f, FontWeight.SemiBold, Green)
        }
        DayRow("10:00", "Дана С.", s("onboarding.illusHaircut"), Green)
        DayRow("12:30", "Мария К.", s("onboarding.illusColoring"), Purple)
        Box(pulse(isNew, 1800, 12.dp).height(rowHeight).clipToBounds().background(rowTint, RoundedCornerShape(12.dp))) {
            DayRow("15:00", "Алия Н.", s("onboarding.illusStylingNew"), Green)
        }
        DayRow("17:00", "Асель Т.", s("onboarding.illusHairCare"), Amber)
    }
}

@Composable private fun DayRow(time: String, name: String, service: String, bar: Color) {
    Row(Modifier.fillMaxWidth().requiredHeight(42.dp).padding(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        CanvasText(time, 11f, FontWeight.Bold, Ink, Modifier.width(34.dp))
        Box(Modifier.size(3.dp, 26.dp).background(bar, RoundedCornerShape(2.dp)))
        Column { CanvasText(name, 11.5f, FontWeight.SemiBold, Ink); CanvasText(service, 10f, FontWeight.Normal, Muted) }
    }
}

@Composable private fun FreePill() {
    Row(Modifier.shadow(10.dp, CircleShape, ambientColor = Purple.copy(alpha = .15f), spotColor = Purple.copy(alpha = .2f))
        .background(Lavender, CircleShape).padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(6.dp).background(Purple, CircleShape))
        CanvasText(s("onboarding.illusFree"), 11f, FontWeight.Bold, Purple)
    }
}

@Composable private fun LinkPill(text: String, modifier: Modifier = Modifier) {
    Row(modifier.shadow(12.dp, CircleShape, ambientColor = Ink.copy(alpha = .08f), spotColor = Ink.copy(alpha = .12f))
        .background(Color.White, CircleShape).padding(start = 10.dp, end = 14.dp, top = 9.dp, bottom = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(22.dp).background(Mint, CircleShape), contentAlignment = Alignment.Center) { CanvasText("↗", 12f, FontWeight.Bold, Green) }
        Text(text, color = Ink, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

private val qrCells: List<Boolean> = run {
    var seed = 7
    List(49) { i ->
        seed = (seed * 37 + 11) % 101
        val r = i / 7; val c = i % 7
        (r < 2 && c < 2) || (r < 2 && c > 4) || (r > 4 && c < 2) || seed % 3 == 0
    }
}

@Composable private fun QrCard() {
    val cell = ((76f - 12f) / 7f).dp
    IllusCard(104.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            repeat(7) { r ->
                Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    repeat(7) { c -> Box(Modifier.size(cell).background(if (qrCells[r * 7 + c]) Ink else Color.Transparent, RoundedCornerShape(2.dp))) }
                }
            }
        }
    }
}

@Composable private fun NewBookingToast() {
    Row(Modifier.background(Ink, RoundedCornerShape(14.dp)).padding(horizontal = 11.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(7.dp).background(LiveDot, CircleShape))
        CanvasText(s("onboarding.illusNewBooking"), 10.5f, FontWeight.SemiBold, Color.White)
    }
}

@Composable private fun ClientCard() {
    IllusCard(236.dp) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(38.dp).background(AvatarTint, RoundedCornerShape(13.dp)), contentAlignment = Alignment.Center) { CanvasText("ДС", 12f, FontWeight.Bold, Green) }
            Column { CanvasText("Дана Сейткали", 13f, FontWeight.Bold, Ink); CanvasText("+7 701 234 56 78", 10.5f, FontWeight.Normal, Muted) }
        }
        Text(s("onboarding.illusWishes").uppercase(), Modifier.padding(top = 12.dp, bottom = 6.dp), color = Faint, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = .9.sp)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            listOf("onboarding.illusNoAmmonia", "onboarding.illusCoffee", "onboarding.illusEvery5Weeks").forEach {
                CanvasText(s(it), 10f, FontWeight.SemiBold, Ink, Modifier.background(Soft, RoundedCornerShape(8.dp)).padding(horizontal = 8.dp, vertical = 4.dp))
            }
        }
    }
}

@Composable private fun Slots() {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        CanvasText(s("onboarding.illusPickTime"), 11f, FontWeight.SemiBold, Muted, Modifier.padding(end = 2.dp))
        listOf("11:00" to false, "14:30" to true, "16:00" to false).forEach { (time, on) ->
            val shape = RoundedCornerShape(12.dp)
            CanvasText(time, 12f, FontWeight.Bold, if (on) Color.White else Ink,
                pulse(on, 2200, 12.dp).shadow(if (on) 10.dp else 6.dp, shape, ambientColor = (if (on) Green else Ink).copy(alpha = .1f), spotColor = (if (on) Green else Ink).copy(alpha = if (on) .35f else .1f))
                    .background(if (on) Green else Color.White, shape).padding(horizontal = 13.dp, vertical = 9.dp))
        }
    }
}

// MARK: - "All set" illustration

/** Seconds since first composition, advanced every frame. Read it only inside draw/layer lambdas. */
@Composable private fun elapsedSeconds(): State<Float> = produceState(0f) {
    val start = withFrameNanos { it }
    // Infinite-animation frames, so UI tests treat this loop like any other infinite animation.
    while (isActive) withInfiniteAnimationFrameNanos { value = (it - start) / 1e9f }
}

private fun smooth(t: Float): Float { val x = t.coerceIn(0f, 1f); return x * x * (3 - 2 * x) }
/** Position in the looping 6 s cycle, or null before the first run starts. */
private fun phase(time: Float): Float? = if (time < 0) null else (time % 6f) / 6f

private fun segment(time: Float): Pair<Float, Float> {
    val p = phase(time) ?: return 0f to 1f
    return when {
        p < .08f -> smooth(p / .08f).let { it to .6f + .4f * it }
        p < .88f -> 1f to 1f
        else -> (1 - smooth((p - .88f) / .12f)) to 1f
    }
}

private fun popScale(time: Float): Float {
    val p = phase(time) ?: return 0f
    return when {
        p < .14f -> 1.08f * (1 - (1 - p / .14f).pow(3))
        p < .20f -> 1.08f - .08f * smooth((p - .14f) / .06f)
        p < .88f -> 1f
        else -> 1 - smooth((p - .88f) / .12f)
    }
}

/** The prototype animates a 120-unit dash offset over a ~34-unit path, so the stroke shows late in each ramp. */
private fun checkProgress(time: Float): Float {
    val p = phase(time) ?: return 0f
    val offset = when { p < .22f -> 120 * (1 - smooth(p / .22f)); p < .88f -> 0f; else -> 120 * smooth((p - .88f) / .12f) }
    return ((120 - offset) / 34).coerceIn(0f, 1f)
}

@Composable private fun DoneIllustration(link: String?) {
    val time = elapsedSeconds()
    Column(Modifier.size(CanvasWidth, CanvasHeight).clip(RoundedCornerShape(32.dp)).background(CanvasTint),
        verticalArrangement = Arrangement.spacedBy(22.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally) {
        Canvas(Modifier.size(260.dp)) {
            val t = time.value
            val unit = size.width / 260f
            val radius = 104 * unit
            for (i in 0 until 12) {
                val (alpha, scale) = segment(t - i * .07f)
                withTransform({ scale(scale, scale, center) }) {
                    drawArc(Green.copy(alpha = alpha), startAngle = i * 30f - 90f + 2.4f, sweepAngle = 30f - 4.8f, useCenter = false,
                        topLeft = Offset(center.x - radius, center.y - radius), size = Size(radius * 2, radius * 2), style = Stroke(30 * unit))
                }
            }
            val pop = popScale(t - .9f)
            withTransform({ scale(pop, pop, center) }) {
                drawCircle(Ink, 48 * unit, center)
                val check = Path().apply {
                    val o = Offset(center.x - 22 * unit, center.y - 22 * unit)
                    moveTo(o.x + 11 * unit, o.y + 23 * unit); lineTo(o.x + 19 * unit, o.y + 31 * unit); lineTo(o.x + 34 * unit, o.y + 14 * unit)
                }
                val measure = PathMeasure().apply { setPath(check, false) }
                val drawn = Path()
                measure.getSegment(0f, measure.length * checkProgress(t - 1.1f), drawn, true)
                drawPath(drawn, Color.White, style = Stroke(5 * unit, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
        }
        if (link != null) {
            val lift = floatLift(0)
            LinkPill(link, Modifier.widthIn(max = 320.dp).graphicsLayer { translationY = lift.value.dp.toPx() })
        }
    }
}
