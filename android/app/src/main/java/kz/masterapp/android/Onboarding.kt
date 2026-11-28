@file:OptIn(ExperimentalLayoutApi::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import android.provider.Settings
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.automirrored.rounded.Reply
import androidx.compose.material.icons.rounded.IosShare
import androidx.compose.material.icons.rounded.Link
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
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.delay
import kz.masterapp.android.features.bookingsettings.bookingSettingsViewModel
import kz.masterapp.android.features.registration.profileViewModel
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

// Onboarding from `Onboarding Jazu.dc.html`: six intro slides before phone entry
// and the "all set" screen after the first profile save.

private val CanvasTint = Color(0xFFE7F5EF)
private val Lavender = Color(0xFFECE6FB)
private val Purple = Color(0xFF7B5BD6)
private val ApptBar = Color(0xFF9B7BE0)
private val LiveDot = Color(0xFF2FD29C)
private val InstaBlue = Color(0xFF0095F6)
private val InstaButton = Color(0xFFEFEFEF)
private val InstaSecondary = Color(0xFF737373)
private val InstaRing = listOf(Color(0xFFF5B14A), Color(0xFFE8465B), Color(0xFFC43FAE), Color(0xFFF5B14A))
private val InstaAvatar = listOf(Color(0xFFC9B8F2), Color(0xFF9B7BE0))
private val ChatWallpaper = Color(0xFFEFE7DD)
private val ChatTime = Color(0xFF667781)
private val ChatDivider = Color(0xFFE9EDEF)
private val ChatAction = Color(0xFF0B8A6B)
private val Blue = Color(0xFF4F8FE0)
private val Pink = Color(0xFFE58BB4)
private val BarIdle = Color(0xFFCFE9DE)
private val LossTint = Color(0xFFFBEAE3)
private val LossText = Color(0xFFB0532F)
private val LapsedTint = Color(0xFFFCEFE0)
private val LapsedText = Color(0xFFB86A1C)
private val LapsedDot = Color(0xFFE08A2E)
private val AvatarTint = Color(0xFFEFE9FB)
private val PromoTint = Color(0xFFFFF1E6)
private val PromoText = Color(0xFFB4531A)
private val MintText = Color(0xFF0B7A58)
private val DotIdle = Color(0xFFD6DEE2)
private val DotPassed = Color(0xFF9FD8C3)
private val Faint = Color(0xFF9AA2AA)
private val CanvasWidth = 358.dp
private val CanvasHeight = 400.dp
private const val SlideCount = 6
/** CSS `ease`. */
private val CssEase = CubicBezierEasing(.25f, .1f, .25f, 1f)

/** True when the system animator duration scale is 0 (Android's "remove animations"). */
@Composable private fun reduceMotion(): Boolean {
    val context = LocalContext.current
    return remember { Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
}

/**
 * Intro shown once per install. The illustration morphs between slides; the copy fades up.
 * More → "App tour" shows it again with [replay]: no "Sign in", "Skip" from the first slide, and "Done"
 * (or Back on the first slide) returns to More instead of touching the intro state.
 */
@Composable fun OnboardingScreen(dependencies: AppDependencies, replay: Boolean = false) {
    val registration = dependencies.registration
    var step by rememberSaveable { mutableIntStateOf(0) }
    val swipe = with(LocalDensity.current) { 50.dp.toPx() }
    val finish = { if (replay) dependencies.router.closeToMain() else registration.finishIntro() }
    BackHandler(step > 0 || replay) { if (step > 0) step-- else finish() }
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
                PillButton(s(if (step < SlideCount - 1) "onboarding.next" else if (replay) "registration.done" else "onboarding.start"), Modifier.testTag("onboarding-next")) {
                    if (step < SlideCount - 1) step++ else finish()
                }
                // "Sign in" on the first slide, "Skip" on slides 2-5, nothing on the last.
                // Kept in layout on every slide so the button never jumps.
                val showsSignIn = step == 0 && !replay
                val skippable = step in (if (showsSignIn) 1 else 0)..SlideCount - 2
                val linkAlpha by animateFloatAsState(if (showsSignIn) 1f else 0f, tween(400), label = "sign-in")
                val skipAlpha by animateFloatAsState(if (skippable) 1f else 0f, tween(400), label = "skip")
                Box(Modifier.fillMaxWidth().height(18.dp), contentAlignment = Alignment.Center) {
                    Row(Modifier.graphicsLayer { alpha = linkAlpha }, verticalAlignment = Alignment.CenterVertically) {
                        Text(s("onboarding.haveAccount") + " ", fontSize = 13.sp, color = Muted)
                        Text(s("onboarding.signIn"), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Green,
                            modifier = Modifier.testTag("onboarding-sign-in").then(if (showsSignIn) Modifier.clickable { registration.finishIntro() } else Modifier))
                    }
                    Text(s("onboarding.skip"), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Muted,
                        modifier = Modifier.graphicsLayer { alpha = skipAlpha }.testTag("onboarding-skip")
                            .then(if (skippable) Modifier.clickable { step = SlideCount - 1 } else Modifier))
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
    val name = vm.firstName
    BackHandler { vm.leave() }
    BoxWithConstraints(Modifier.fillMaxSize().testTag("registration-done")) {
        val scale = canvasScale(maxWidth - 32.dp, maxHeight - 360.dp)
        Column(Modifier.fillMaxSize()) {
            ScaledCanvas(scale, Modifier.padding(top = 8.dp).align(Alignment.CenterHorizontally)) {
                DoneIllustration()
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
            val color by animateColorAsState(if (index == current) Green else if (index < current) DotPassed else DotIdle, tween(400), label = "dot-color")
            Box(Modifier.size(width, 5.dp).background(color, CircleShape))
        }
    }
}

/** Plays the prototype's `obIn`: fade in while rising 10 dp, once per composition. */
@Composable private fun FadeUp(content: @Composable () -> Unit) {
    val progress = remember { Animatable(0f) }
    LaunchedEffect(Unit) { progress.animateTo(1f, tween(500, easing = CssEase)) }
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

private data class Pose(val x: Float, val y: Float, val r: Float = 0f, val s: Float = 1f, val o: Float = 1f) {
    /** Same spot, hidden. */
    val off get() = copy(o = 0f)
}

private fun hidden(pose: Pose, count: Int) = List(count) { pose.off }

/** Pose of each piece on slides 1-6: top-left corner in canvas dp, then rotation and scale around its center. */
private object Poses {
    val flower = listOf(Pose(228f, -40f, s = .62f), Pose(228f, -40f, s = .62f), Pose(-40f, 258f, s = .74f), Pose(226f, 252f, s = .74f), Pose(-34f, -38f, s = .66f), Pose(-16f, 222f))
    val appt = listOf(Pose(66f, 298f), Pose(66f, 302f, -2f, .92f), Pose(66f, 178f, s = .92f), Pose(18f, 34f, -3f, .9f), Pose(66f, 216f, s = .92f), Pose(24f, 152f, -2f))
    val toast = listOf(Pose(182f, 352f)) + hidden(Pose(230f, 40f, s = .7f), 5)
    val slots = listOf(Pose(40f, 240f)) + hidden(Pose(64f, 430f), 5)
    /** Instagram profile: shown on slide 1, leaves to the left. */
    val insta = listOf(Pose(14f, 16f), Pose(-300f, 16f, -4f).off) + hidden(Pose(-300f, 16f), 4)
    /** WhatsApp reminder: comes in from the right on slide 2, leaves to the left. */
    val wa = listOf(Pose(380f, 18f, 4f).off, Pose(34f, 16f), Pose(-320f, 16f, -4f).off) + hidden(Pose(-320f, 16f), 3)
    val auto = listOf(Pose(40f, 430f).off, Pose(84f, 356f)) + hidden(Pose(34f, 430f), 4)
    val day = hidden(Pose(61f, 430f), 2) + Pose(61f, 46f) + hidden(Pose(-260f, 46f), 3)
    val free = hidden(Pose(170f, 430f), 2) + Pose(166f, 326f) + hidden(Pose(166f, 430f), 3)
    val chart = hidden(Pose(51f, 430f), 3) + Pose(51f, 104f) + hidden(Pose(380f, 104f), 2)
    val plus = hidden(Pose(236f, 60f, s = .6f), 3) + Pose(232f, 44f) + hidden(Pose(236f, 60f, s = .6f), 2)
    val loss = hidden(Pose(22f, 430f), 3) + Pose(22f, 336f) + hidden(Pose(22f, 430f), 2)
    val client = hidden(Pose(61f, 430f), 4) + Pose(61f, 62f) + Pose(92f, -8f, 3f, .8f)
    val lost = hidden(Pose(150f, 430f), 4) + Pose(138f, 340f) + Pose(138f, 430f).off
    val promo = hidden(Pose(380f, 236f), 5) + Pose(112f, 240f, 3f)
    val disc = hidden(Pose(214f, 150f, s = .4f), 5) + Pose(196f, 136f, 6f)
}

/**
 * One canvas built from the same pieces on every slide; changing [step] moves each piece to its spot for that slide.
 * Two pieces tie the slides together: the app-icon flower (one petal per slide) and the 15:00 booking.
 * With animations turned off in the system, the pieces jump and the whole scene cross-fades instead.
 */
@Composable fun OnboardingIllustration(step: Int) {
    val reduce = reduceMotion()
    Box(Modifier.size(CanvasWidth, CanvasHeight).clip(RoundedCornerShape(32.dp)).background(CanvasTint)) {
        if (reduce) Crossfade(step, animationSpec = tween(300), label = "scene") { Scene(it, animated = false) }
        else Scene(step, animated = true)
    }
}

@Composable private fun Scene(step: Int, animated: Boolean) {
    Box(Modifier.size(CanvasWidth, CanvasHeight)) {
        Piece(step, Poses.flower, 0, animated) { Flower(step, animated) }
        Piece(step, Poses.day, 0, animated) { DayCard() }
        Piece(step, Poses.chart, 300, animated) { ChartCard(step, animated) }
        Piece(step, Poses.client, 600, animated) { ClientCard() }
        Piece(step, Poses.insta, 500, animated) { InstagramProfile(pulsing = animated && step == 0) }
        Piece(step, Poses.wa, 500, animated) { WhatsAppReminder() }
        Piece(step, Poses.promo, 1000, animated) { PromoCard() }
        Piece(step, Poses.slots, 2400, animated) { Slots() }
        Piece(step, Poses.auto, 2000, animated) { Pill(s("onboarding.illusAutoSend"), Lavender, Purple, Purple, Purple.copy(alpha = .15f)) }
        Piece(step, Poses.free, 2000, animated) { Pill(s("onboarding.illusFree"), Lavender, Purple, Purple, Purple.copy(alpha = .15f)) }
        Piece(step, Poses.loss, 1600, animated) { Pill(s("onboarding.illusNoShows"), LossTint, LossText, LossText) }
        Piece(step, Poses.lost, 1400, animated) { Pill(s("onboarding.illusLapsed"), LapsedTint, LapsedText, LapsedDot) }
        Piece(step, Poses.appt, 200, animated) { Appointment(step, animated) }
        Piece(step, Poses.toast, 800, animated) { BookingToast() }
        Piece(step, Poses.plus, 800, animated) { Pill("+ 12 000 ₸", Green, Color.White, shadow = Green.copy(alpha = .3f)) }
        Piece(step, Poses.disc, 800, animated) { Discount() }
    }
}

private val MoveEasing = CubicBezierEasing(.65f, 0f, .25f, 1f)
/** Bars grow with a slight overshoot. */
private val BarEasing = CubicBezierEasing(.3f, 1.3f, .5f, 1f)

@Composable private fun Piece(step: Int, poses: List<Pose>, floatDelayMs: Int, animated: Boolean, content: @Composable () -> Unit) {
    val pose = poses[step]
    val move: AnimationSpec<Float> = if (animated) tween(900, easing = MoveEasing) else snap()
    val x by animateFloatAsState(pose.x, move, label = "x")
    val y by animateFloatAsState(pose.y, move, label = "y")
    val r by animateFloatAsState(pose.r, move, label = "r")
    val s by animateFloatAsState(pose.s, move, label = "s")
    val o by animateFloatAsState(pose.o, if (animated) tween(550, easing = EaseInOut) else snap(), label = "o")
    val lift = floatLift(floatDelayMs, animated)
    Box(Modifier.wrapContentSize(Alignment.TopStart, unbounded = true).graphicsLayer {
        translationX = x.dp.toPx(); translationY = (y + lift.value).dp.toPx()
        rotationZ = r; scaleX = s; scaleY = s; alpha = o
    }) { content() }
}

/** The 6 px, 6 s bob every piece does, starting after [delayMs]. */
@Composable private fun floatLift(delayMs: Int, enabled: Boolean = true): State<Float> {
    if (!enabled) return remember { mutableFloatStateOf(0f) }
    return rememberInfiniteTransition(label = "float").animateFloat(0f, -6f,
        infiniteRepeatable(tween(3000, easing = EaseInOut), RepeatMode.Reverse, StartOffset(delayMs)), label = "lift")
}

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

@Composable private fun CanvasText(text: String, size: Float, weight: FontWeight, color: Color, modifier: Modifier = Modifier, letterSpacing: TextUnit = TextUnit.Unspecified) =
    Text(text, modifier, color = color, fontSize = size.sp, lineHeight = (size * 1.3f).sp, fontWeight = weight, letterSpacing = letterSpacing, maxLines = 1, softWrap = false)

@Composable private fun Caption(text: String, modifier: Modifier = Modifier) =
    Text(text.uppercase(), modifier, color = Faint, fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = .9.sp, maxLines = 1, softWrap = false)

@Composable private fun IllusCard(width: Dp, modifier: Modifier = Modifier, padding: Dp = 14.dp, content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(20.dp)
    Column(modifier.width(width).shadow(14.dp, shape, ambientColor = Ink.copy(alpha = .09f), spotColor = Ink.copy(alpha = .14f))
        .background(Color.White, shape).padding(padding), content = content)
}

@Composable private fun Pill(text: String, background: Color, foreground: Color, dot: Color? = null, shadow: Color? = null) {
    Row((if (shadow != null) Modifier.shadow(10.dp, CircleShape, ambientColor = shadow, spotColor = shadow) else Modifier)
        .background(background, CircleShape).padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
        if (dot != null) Box(Modifier.size(6.dp).background(dot, CircleShape))
        CanvasText(text, 11f, FontWeight.Bold, foreground)
    }
}

private val PetalAngles = listOf(0f, 52f, 128f, 180f, -128f, -52f)
private val FlowerTurns = listOf(0f, -52f, -128f, -180f, -232f, -308f)
/** `M0 -78 C62 -150 78 -262 0 -372 C-78 -262 -62 -150 0 -78Z` in the prototype's 800-unit viewBox centered on 0. */
private val PetalPath = Path().apply {
    moveTo(0f, -78f)
    cubicTo(62f, -150f, 78f, -262f, 0f, -372f)
    cubicTo(-78f, -262f, -62f, -150f, 0f, -78f)
    close()
}

/**
 * One petal of the app-icon flower in viewBox units, the flower's center at the origin: turned by [angle],
 * scaled from the center by [scale].
 */
private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawPetal(angle: Float, scale: Float = 1f, alpha: Float = 1f) {
    withTransform({ rotate(angle, Offset.Zero); scale(scale, scale, Offset.Zero) }) {
        drawPath(PetalPath, if (angle == 0f || angle == 180f) Ink else Green, alpha = alpha)
        // The slot cut into the petal shows the canvas through it (opaque, so it stays clean on a faint petal).
        drawLine(CanvasTint, Offset(0f, -150f), Offset(0f, -250f), strokeWidth = 9f, cap = StrokeCap.Round)
        drawCircle(CanvasTint, 13f, Offset(0f, -146f))
    }
}

/** The app-icon flower: six petals for six slides; solid up to the current slide, faint after it, current petal on top. */
@Composable private fun Flower(step: Int, animated: Boolean) {
    val turn by animateFloatAsState(FlowerTurns[step], if (animated) tween(1000, easing = MoveEasing) else snap(), label = "turn")
    val alphas = PetalAngles.indices.map { i ->
        animateFloatAsState(if (i <= step) 1f else .16f,
            if (animated) tween(700, delayMillis = if (i == step) 250 else 0, easing = EaseInOut) else snap(), label = "petal-$i")
    }
    Canvas(Modifier.size(170.dp).graphicsLayer { rotationZ = turn }) {
        val unit = size.width / 800f
        withTransform({ translate(center.x, center.y); scale(unit, unit, Offset.Zero) }) {
            PetalAngles.forEachIndexed { i, angle -> drawPetal(angle, alpha = alphas[i].value) }
            drawCircle(Green, 30f, Offset.Zero)
        }
    }
}

/** The 15:00 booking that travels through all six slides. Inside a card (slides 3 and 5) it turns flat and tinted. */
@Composable private fun Appointment(step: Int, animated: Boolean) {
    val inset = step == 2 || step == 4
    val background by animateColorAsState(if (inset) Mint else Color.White, if (animated) tween(600) else snap(), label = "appt-bg")
    val elevation by animateDpAsState(if (inset) 0.dp else 14.dp, if (animated) tween(600) else snap(), label = "appt-shadow")
    val shape = RoundedCornerShape(16.dp)
    Row(pulse(animated && (step == 0 || step == 2), 1800, 16.dp).width(226.dp)
        .shadow(elevation, shape, ambientColor = Ink.copy(alpha = .12f), spotColor = Ink.copy(alpha = .16f))
        .background(background, shape).padding(horizontal = 12.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.width(38.dp)) { CanvasText("15:00", 12.5f, FontWeight.Bold, Ink); CanvasText("17:00", 10f, FontWeight.Normal, Faint) }
        Box(Modifier.size(3.dp, 30.dp).background(ApptBar, RoundedCornerShape(2.dp)))
        Column { CanvasText(s("onboarding.illusColoring"), 12.5f, FontWeight.SemiBold, Ink); CanvasText("Алина Досова", 10.5f, FontWeight.Normal, Muted) }
    }
}

@Composable private fun BookingToast() {
    Row(Modifier.background(Ink, RoundedCornerShape(14.dp)).padding(horizontal = 11.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(7.dp).background(LiveDot, CircleShape))
        CanvasText(s("onboarding.illusBookingCreated"), 10.5f, FontWeight.SemiBold, Color.White)
    }
}

@Composable private fun Slots() {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        listOf("12:30" to false, "14:00" to false, "15:00" to true, "17:30" to false).forEach { (time, on) ->
            val shape = RoundedCornerShape(12.dp)
            CanvasText(time, 12f, FontWeight.Bold, if (on) Color.White else Ink,
                Modifier.shadow(if (on) 10.dp else 6.dp, shape, ambientColor = (if (on) Green else Ink).copy(alpha = .1f), spotColor = (if (on) Green else Ink).copy(alpha = if (on) .35f else .1f))
                    .background(if (on) Green else Color.White, shape).padding(horizontal = 13.dp, vertical = 9.dp))
        }
    }
}

/**
 * Top of the master's Instagram profile with the jazu.me booking link in the bio. Drawn to look like Instagram,
 * without its logo; the lower part fades out.
 */
@Composable private fun InstagramProfile(pulsing: Boolean) {
    val shape = RoundedCornerShape(20.dp)
    val name = s("onboarding.illusInstaName")
    Box(Modifier.size(252.dp, 208.dp).shadow(16.dp, shape, ambientColor = Ink.copy(alpha = .13f), spotColor = Ink.copy(alpha = .18f))
        .background(Color.White, shape)) {
        Column(Modifier.fillMaxSize().clip(shape).padding(start = 13.dp, end = 13.dp, top = 11.dp)) {
            Row(Modifier.fillMaxWidth().padding(bottom = 9.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                CanvasText("‹", 14f, FontWeight.Normal, Ink)
                CanvasText("aigerim.hair", 12.5f, FontWeight.Bold, Ink, Modifier.weight(1f))
                CanvasText("···", 12f, FontWeight.Bold, Ink)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(13.dp), verticalAlignment = Alignment.CenterVertically) {
                InstagramAvatar(name.take(1))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    InstagramStat("214", s("onboarding.illusInstaPosts"))
                    InstagramStat("3 120", s("onboarding.illusInstaFollowers"))
                    InstagramStat("287", s("onboarding.illusInstaFollowing"))
                }
            }
            Column(Modifier.padding(top = 8.dp)) {
                BioLine(name, FontWeight.Bold, Ink)
                BioLine(s("onboarding.illusInstaCategory"), FontWeight.Normal, InstaSecondary)
                BioLine(s("onboarding.illusInstaBio"), FontWeight.Normal, Ink)
                BioLine(s("onboarding.illusInstaBooking"), FontWeight.Normal, Ink)
            }
            BookingLink(pulsing, Modifier.padding(top = 6.dp))
            Row(Modifier.fillMaxWidth().padding(top = 9.dp), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                InstagramButton(s("onboarding.illusInstaFollow"), InstaBlue, Color.White, Modifier.weight(1f))
                InstagramButton(s("onboarding.illusInstaMessage"), InstaButton, Ink, Modifier.weight(1f))
            }
        }
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(26.dp)
            .clip(RoundedCornerShape(bottomStart = 20.dp, bottomEnd = 20.dp))
            .background(Brush.verticalGradient(listOf(Color.White.copy(alpha = 0f), Color.White))))
    }
}

/** Avatar with the story ring: a gradient ring, a white gap, then the initial on a purple gradient. */
@Composable private fun InstagramAvatar(initial: String) {
    // CSS `conic-gradient(from 200deg)`: CSS starts at 12 o'clock, Compose's sweep at 3 o'clock.
    Box(Modifier.size(50.dp).drawBehind {
        rotate(110f) { drawCircle(Brush.sweepGradient(InstaRing, center)) }
    }.padding(2.dp).background(Color.White, CircleShape).padding(2.dp)
        .background(Brush.linearGradient(InstaAvatar, start = Offset(0f, 0f), end = Offset.Infinite), CircleShape),
        contentAlignment = Alignment.Center) {
        CanvasText(initial, 15f, FontWeight.Bold, Color.White)
    }
}

@Composable private fun InstagramStat(value: String, title: String) {
    Column { CanvasText(value, 11.5f, FontWeight.Bold, Ink); CanvasText(title, 8.5f, FontWeight.Normal, Ink) }
}

@Composable private fun BioLine(text: String, weight: FontWeight, color: Color) =
    Text(text, Modifier.height(13.8.dp), color = color, fontSize = 10.sp, lineHeight = 13.8.sp, fontWeight = weight, maxLines = 1, softWrap = false)

/** The jazu.me link in the bio, pulsing on slide 1. */
@Composable private fun BookingLink(pulsing: Boolean, modifier: Modifier = Modifier) {
    Row(modifier.then(pulse(pulsing, 1800, 11.dp)).background(Mint, CircleShape).border(1.5.dp, Green, CircleShape)
        .padding(start = 7.dp, end = 10.dp, top = 4.dp, bottom = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.Link, null, Modifier.size(13.dp), tint = MintText)
        CanvasText("jazu.me/aigerim", 11f, FontWeight.Bold, MintText)
    }
}

@Composable private fun InstagramButton(title: String, background: Color, foreground: Color, modifier: Modifier) {
    Box(modifier.background(background, RoundedCornerShape(7.dp)).padding(vertical = 5.dp), contentAlignment = Alignment.Center) {
        CanvasText(title, 9.5f, FontWeight.SemiBold, foreground)
    }
}

/**
 * The WhatsApp reminder the client gets about the booking: the message with its three buttons on the chat
 * wallpaper. Drawn to look like WhatsApp, without its logo.
 */
@Composable private fun WhatsAppReminder() {
    val outer = RoundedCornerShape(22.dp)
    val bubble = RoundedCornerShape(topStart = 3.dp, topEnd = 12.dp, bottomEnd = 12.dp, bottomStart = 12.dp)
    val parts = s("onboarding.illusReminder").split("%@", limit = 2)
    Box(Modifier.width(290.dp).shadow(16.dp, outer, ambientColor = Ink.copy(alpha = .13f), spotColor = Ink.copy(alpha = .18f))
        .background(ChatWallpaper, outer).padding(11.dp)) {
        Column(Modifier.fillMaxWidth().shadow(1.dp, bubble, ambientColor = Color.Black.copy(alpha = .08f), spotColor = Color.Black.copy(alpha = .08f))
            .background(Color.White, bubble)) {
            Text(buildAnnotatedString {
                append(parts[0])
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("15:00") }
                if (parts.size > 1) append(parts[1])
            }, Modifier.padding(start = 10.dp, end = 10.dp, top = 8.dp, bottom = 2.dp), color = Ink, fontSize = 11.sp, lineHeight = 15.4.sp)
            Text("13:00", Modifier.fillMaxWidth().padding(start = 9.dp, end = 9.dp, bottom = 5.dp), color = ChatTime, fontSize = 9.sp, textAlign = TextAlign.End)
            ChatButton(s("onboarding.illusReminderConfirm"), Icons.AutoMirrored.Rounded.Reply)
            ChatButton(s("onboarding.illusReminderCancel"), Icons.AutoMirrored.Rounded.Reply)
            ChatButton(s("onboarding.illusReminderMessage"), Icons.AutoMirrored.Rounded.OpenInNew)
        }
    }
}

@Composable private fun ChatButton(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector) {
    Column {
        Box(Modifier.fillMaxWidth().height(1.dp).background(ChatDivider))
        Row(Modifier.fillMaxWidth().padding(vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(12.dp), tint = ChatAction)
            CanvasText(title, 11f, FontWeight.Medium, ChatAction)
        }
    }
}

@Composable private fun DayCard() {
    IllusCard(236.dp) {
        Row(Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, bottom = 6.dp), verticalAlignment = Alignment.Bottom) {
            CanvasText(s("onboarding.illusDayTitle"), 13f, FontWeight.Bold, Ink, Modifier.weight(1f))
            CanvasText(s("onboarding.illusDayCount"), 10.5f, FontWeight.SemiBold, Green)
        }
        DayRow("10:00", s("onboarding.illusHaircut"), "Дана Жумабаева", Blue)
        DayRow("11:30", s("onboarding.illusStyling"), "Мадина Сейткали", Pink)
        // The traveling booking lands in this gap on slide 3.
        Spacer(Modifier.height(50.dp))
        DayRow("17:30", s("onboarding.illusHaircutStyling"), "Жанна Ким", Blue)
    }
}

@Composable private fun DayRow(time: String, title: String, subtitle: String, bar: Color) {
    Row(Modifier.fillMaxWidth().requiredHeight(42.dp).padding(horizontal = 8.dp), horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        CanvasText(time, 11f, FontWeight.Bold, Ink, Modifier.width(34.dp))
        Box(Modifier.size(3.dp, 26.dp).background(bar, RoundedCornerShape(2.dp)))
        Column { CanvasText(title, 11.5f, FontWeight.SemiBold, Ink); CanvasText(subtitle, 10f, FontWeight.Normal, Muted) }
    }
}

private val BarHeights = listOf(38, 32, 44, 54, 62, 78)

@Composable private fun ChartCard(step: Int, animated: Boolean) {
    val months = s("onboarding.illusMonths").split(",")
    IllusCard(256.dp) {
        Caption(s("onboarding.illusProfit"))
        Row(Modifier.padding(top = 3.dp, bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            CanvasText("579 900 ₸", 24f, FontWeight.Bold, Ink, Modifier.alignByBaseline(), letterSpacing = (-0.48).sp)
            CanvasText("▲ 17%", 9.5f, FontWeight.Bold, MintText, Modifier.alignByBaseline().background(Mint, CircleShape).padding(horizontal = 7.dp, vertical = 2.dp))
        }
        Row(Modifier.fillMaxWidth().height(100.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
            BarHeights.forEachIndexed { i, target ->
                val last = i == BarHeights.lastIndex
                val height by animateDpAsState(if (step == 3) target.dp else 6.dp,
                    if (animated) tween(800, delayMillis = 250 + i * 70, easing = BarEasing) else snap(), label = "bar-$i")
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    // The overshoot can dip below zero on the way down.
                    Box(Modifier.fillMaxWidth().height(height.coerceAtLeast(0.dp)).background(if (last) Green else BarIdle, RoundedCornerShape(6.dp)))
                    CanvasText(months.getOrElse(i) { "" }, 9.5f, if (last) FontWeight.Bold else FontWeight.Medium, if (last) Ink else Faint)
                }
            }
        }
    }
}

@Composable private fun ClientCard() {
    IllusCard(236.dp) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(38.dp).background(AvatarTint, RoundedCornerShape(13.dp)), contentAlignment = Alignment.Center) { CanvasText("АД", 12f, FontWeight.Bold, Purple) }
            Column { CanvasText("Алина Досова", 13f, FontWeight.Bold, Ink); CanvasText(s("onboarding.illusClientStats"), 10.5f, FontWeight.Normal, Muted) }
        }
        Caption(s("onboarding.illusNotes"), Modifier.padding(top = 12.dp, bottom = 6.dp))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            listOf("onboarding.illusCoolShades", "onboarding.illusEvery5Weeks").forEach {
                CanvasText(s(it), 10f, FontWeight.SemiBold, Ink, Modifier.background(Soft, RoundedCornerShape(8.dp)).padding(horizontal = 8.dp, vertical = 4.dp))
            }
        }
        Caption(s("onboarding.illusVisitHistory"), Modifier.padding(top = 12.dp, bottom = 6.dp))
        // The traveling booking lands here on slide 5.
        Spacer(Modifier.height(46.dp))
    }
}

@Composable private fun PromoCard() {
    IllusCard(216.dp, padding = 11.dp) {
        Row(horizontalArrangement = Arrangement.spacedBy(11.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(56.dp, 48.dp).background(PromoTint, RoundedCornerShape(14.dp)), contentAlignment = Alignment.Center) { CanvasText("−15%", 15f, FontWeight.Bold, PromoText) }
            Column { CanvasText(s("onboarding.illusPromoTitle"), 12.5f, FontWeight.Bold, Ink); CanvasText(s("onboarding.illusPromoBody"), 10.5f, FontWeight.Normal, Muted) }
        }
    }
}

@Composable private fun Discount() {
    CanvasText(s("onboarding.illusLoyalDiscount"), 12f, FontWeight.Bold, PromoText,
        Modifier.shadow(10.dp, CircleShape, ambientColor = PromoText.copy(alpha = .2f), spotColor = PromoText.copy(alpha = .2f))
            .background(PromoTint, CircleShape).padding(horizontal = 11.dp, vertical = 6.dp))
}

// MARK: - "All set" illustration

/** The prototype's `cubic-bezier(.3, 1.4, .5, 1)`: a short overshoot. */
private fun <T> popSpring() = spring<T>(dampingRatio = .6f, stiffness = Spring.StiffnessMediumLow)

/**
 * The app-icon flower blooming one petal at a time, clockwise from the top, then a green check that pops into
 * its center and draws itself. Plays once and holds the end state; afterwards the flower sways. With animations
 * off it shows the end state.
 */
@Composable private fun DoneIllustration() {
    val reduce = reduceMotion()
    val view = LocalView.current
    val petals = remember { List(PetalAngles.size) { Animatable(if (reduce) 1f else 0f) } }
    val pop = remember { Animatable(if (reduce) 1f else 0f) }
    val check = remember { Animatable(if (reduce) 1f else 0f) }
    if (!reduce) {
        petals.forEachIndexed { i, petal -> LaunchedEffect(petal) { delay(150L + i * 120L); petal.animateTo(1f, popSpring()) } }
        LaunchedEffect(pop) { delay(1000); pop.animateTo(1f, popSpring()) }
        LaunchedEffect(check) {
            delay(1200)
            view.performHapticFeedback(if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY)
            check.animateTo(1f, tween(450, easing = CssEase))
        }
    }
    val sway = if (reduce) remember { mutableFloatStateOf(0f) } else rememberInfiniteTransition(label = "sway")
        .animateFloat(-3f, 3f, infiniteRepeatable(tween(3000, easing = EaseInOut), RepeatMode.Reverse), label = "sway")
    Box(Modifier.size(CanvasWidth, CanvasHeight).clip(RoundedCornerShape(32.dp)).background(CanvasTint), contentAlignment = Alignment.Center) {
        Box(Modifier.size(270.dp).graphicsLayer { rotationZ = sway.value }, contentAlignment = Alignment.Center) {
            Canvas(Modifier.fillMaxSize()) {
                val unit = size.width / 800f
                withTransform({ translate(center.x, center.y); scale(unit, unit, Offset.Zero) }) {
                    PetalAngles.forEachIndexed { i, angle ->
                        val p = petals[i].value
                        if (p > 0f) drawPetal(angle, scale = p, alpha = p.coerceIn(0f, 1f))
                    }
                }
            }
            Canvas(Modifier.size(68.dp).graphicsLayer { scaleX = pop.value; scaleY = pop.value }
                .shadow(12.dp, CircleShape, ambientColor = Green.copy(alpha = .35f), spotColor = Green.copy(alpha = .35f))
                .background(Green, CircleShape)) {
                // `M11 23l8 8 15-17` in a 44-unit box, drawn 34 dp wide in the circle's center.
                val u = 34.dp.toPx() / 44f
                val o = Offset(center.x - 17.dp.toPx(), center.y - 17.dp.toPx())
                val path = Path().apply { moveTo(o.x + 11 * u, o.y + 23 * u); lineTo(o.x + 19 * u, o.y + 31 * u); lineTo(o.x + 34 * u, o.y + 14 * u) }
                val measure = PathMeasure().apply { setPath(path, false) }
                val drawn = Path()
                measure.getSegment(0f, measure.length * check.value, drawn, true)
                drawPath(drawn, Color.White, style = Stroke(5.5f * u, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
        }
    }
}
