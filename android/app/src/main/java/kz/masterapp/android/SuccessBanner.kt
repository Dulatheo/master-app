package kz.masterapp.android

import android.content.Context
import kz.masterapp.android.shared.AuthSession
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// Top banner confirming a successful change, from the prototype's `Toast` in
// `Beauty Master Prototype.dc.html`: it drops in with a slight overshoot, the
// check pops and draws, it leaves after ~2.5 s or when swiped up.

/** One shown banner; a new id replays the entrance even for the same text. */
/** [subtitle] is a ready string; [dark] is the #14181c toast used after creating from the timeline. */
data class Banner(val id: Long, val key: String, val subtitle: String? = null, val dark: Boolean = false, val action: (() -> Unit)? = null, val args: List<Any> = emptyList())

private val EnterEasing = CubicBezierEasing(.2f, 1.25f, .35f, 1f)
private val ExitEasing = CubicBezierEasing(.55f, 0f, .75f, -.25f)
private const val VisibleMs = 2450L

/**
 * Same feel as iOS `UINotificationFeedbackGenerator.success`: two short taps,
 * the second one stronger.
 */
fun successHaptic(context: Context) {
    val vibrator = if (Build.VERSION.SDK_INT >= 31) context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        else @Suppress("DEPRECATION") context.getSystemService(Vibrator::class.java)
    if (vibrator == null || !vibrator.hasVibrator()) return
    val effect = if (Build.VERSION.SDK_INT >= 30 && vibrator.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_CLICK))
        VibrationEffect.startComposition()
            .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, .6f)
            .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 1f, 90)
            .compose()
    else VibrationEffect.createWaveform(longArrayOf(0, 18, 90, 24),
        if (vibrator.hasAmplitudeControl()) intArrayOf(0, 140, 0, 255) else intArrayOf(0, 255, 0, 255), -1)
    vibrator.vibrate(effect)
}

/** Single light tap, like iOS `UIImpactFeedbackGenerator(style: .light)`. */
fun singleHaptic(context: Context) {
    val vibrator = if (Build.VERSION.SDK_INT >= 31) context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        else @Suppress("DEPRECATION") context.getSystemService(Vibrator::class.java)
    if (vibrator == null || !vibrator.hasVibrator()) return
    vibrator.vibrate(
        if (Build.VERSION.SDK_INT >= 30 && vibrator.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_CLICK))
            VibrationEffect.startComposition().addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, .6f).compose()
        else VibrationEffect.createOneShot(18, if (vibrator.hasAmplitudeControl()) 140 else VibrationEffect.DEFAULT_AMPLITUDE)
    )
}

/** Picks the added / deleted / updated key by comparing ids before and after a save. */
fun <T> listChangeKey(before: List<T>, after: List<T>, id: (T) -> String, prefix: String): String {
    val old = before.map(id).toSet(); val new = after.map(id).toSet()
    return "banner.$prefix" + when { (new - old).isNotEmpty() -> "Added"; (old - new).isNotEmpty() -> "Deleted"; else -> "Updated" }
}

/** Shown in its own popup window so it stays above dialogs and bottom sheets. */
@Composable fun SuccessBannerHost(session: AuthSession) {
    val banner = session.banner ?: return
    val top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    Popup(alignment = Alignment.TopCenter, properties = PopupProperties(focusable = false, dismissOnBackPress = false, dismissOnClickOutside = false)) {
        key(banner.id) {
            SuccessBanner(s(banner.key, *banner.args.toTypedArray()), top, banner.subtitle, banner.dark, banner.action) { if (session.banner?.id == banner.id) session.banner = null }
        }
    }
}

@Composable internal fun SuccessBanner(text: String, topInset: Dp, subtitle: String? = null, dark: Boolean = false, action: (() -> Unit)? = null, onDone: () -> Unit) {
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val shown = remember { Animatable(0f) }
    val drag = remember { Animatable(0f) }
    val icon = remember { Animatable(0f) }
    val check = remember { Animatable(0f) }
    var height by remember { mutableIntStateOf(0) }
    var leaving by remember { mutableStateOf(false) }
    var dragging by remember { mutableStateOf(false) }
    var stayUntil by remember { mutableLongStateOf(if (action != null) 7000L else if (dark) 2200L else VisibleMs) }
    var armed by remember { mutableIntStateOf(0) }
    val leave: () -> Unit = {
        if (!leaving) {
            leaving = true
            scope.launch { shown.animateTo(0f, tween(550, easing = ExitEasing)); onDone() }
        }
    }
    LaunchedEffect(Unit) {
        launch { shown.animateTo(1f, tween(550, easing = EnterEasing)) }
        launch { icon.animateTo(1f, tween(350, 220, CubicBezierEasing(.3f, 1.5f, .5f, 1f))) }
        launch { check.animateTo(1f, tween(420, 420, CubicBezierEasing(.6f, 0f, .3f, 1f))) }
    }
    LaunchedEffect(armed) { delay(stayUntil); if (!dragging) leave() }
    val hidden = with(density) { 64.dp.toPx() } + height
    val shape = RoundedCornerShape(18.dp)
    Row(
        Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = topInset + 4.dp, bottom = 24.dp)
            .onSizeChanged { height = it.height }
            .graphicsLayer { translationY = -(1 - shown.value) * hidden + drag.value }
            .draggable(rememberDraggableState { delta ->
                if (leaving) return@rememberDraggableState
                val next = drag.value + if (delta > 0) delta * .25f else delta
                scope.launch { drag.snapTo(next) }
            }, Orientation.Vertical, onDragStarted = { dragging = true }, onDragStopped = {
                dragging = false
                if (drag.value < with(density) { -20.dp.toPx() }) leave()
                else { scope.launch { drag.animateTo(0f, tween(550, easing = EnterEasing)) }; stayUntil = 1200; armed++ }
            })
            .shadow(18.dp, shape, ambientColor = Ink.copy(alpha = .16f), spotColor = Ink.copy(alpha = .22f))
            .background(if (dark) Ink else Color.White, shape)
            .border(1.dp, Ink.copy(alpha = if (dark) 0f else .04f), shape)
            .padding(start = if (dark) 14.dp else 12.dp, end = if (dark) 14.dp else 16.dp, top = 12.dp, bottom = 12.dp)
            .testTag("success-banner").semantics { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(if (dark) 26.dp else 30.dp).graphicsLayer { scaleX = icon.value; scaleY = icon.value }.background(Green, CircleShape), contentAlignment = Alignment.Center) {
            Canvas(Modifier.size(16.dp)) {
                val u = size.width / 16f
                val path = Path().apply { moveTo(3.5f * u, 8.4f * u); lineTo(6.5f * u, 11.4f * u); lineTo(12.5f * u, 4.8f * u) }
                val measure = PathMeasure().apply { setPath(path, false) }
                val drawn = Path()
                measure.getSegment(0f, measure.length * check.value, drawn, true)
                drawPath(drawn, Color.White, style = Stroke(2.4f * u, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(text, color = if (dark) Color.White else Ink, fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            subtitle?.let { Text(it, color = if (dark) Color(0xFFB9C2C9) else Muted, fontSize = 12.sp, lineHeight = 16.sp, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        }
        if (action != null) androidx.compose.material3.TextButton(onClick = { action(); onDone() }) {
            Text(s("banner.view"), color = if (dark) Color.White else Green)
        }
    }
}
