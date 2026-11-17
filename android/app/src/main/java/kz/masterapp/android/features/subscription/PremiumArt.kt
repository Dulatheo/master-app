package kz.masterapp.android.features.subscription

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.provider.Settings
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kz.masterapp.android.Green
import kz.masterapp.android.Ink
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/** The paywall's dark palette (design: Jazu Premium paywall). */
object PaywallColor {
    val Background = Color(0xFF0C1210)
    val Text = Color(0xFFEEF3F1)
    val Green = Color(0xFF19A678)
    val Mint = Color(0xFF5FE0B3)
    val CtaTop = Color(0xFF22C08C)
    val CtaBottom = kz.masterapp.android.Green
    fun text(alpha: Float) = Text.copy(alpha = alpha)
    fun white(alpha: Float) = Color.White.copy(alpha = alpha)
    val Cta: Brush get() = Brush.linearGradient(listOf(CtaTop, CtaBottom))
}

/** The system setting "Remove animations": the paywall then stands still. */
@Composable fun reduceMotion(): Boolean {
    val context = LocalContext.current
    return remember { Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
}

/**
 * Seconds since this first composed, advanced every frame while [running] and until [until]; read it in a draw
 * lambda so only drawing repeats.
 */
@Composable fun animationSeconds(running: Boolean, until: Float = Float.POSITIVE_INFINITY): State<Float> = produceState(0f, running) {
    if (!running) return@produceState
    val start = withFrameNanos { it }
    while (value < until) withFrameNanos { value = (it - start) / 1_000_000_000f }
}

private val EntranceEasing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)

/** The paywall's entrance: fades in while rising 14 dp. */
@Composable fun Modifier.entrance(appeared: Boolean, delayMs: Int, durationMs: Int = 600): Modifier {
    val progress by animateFloatAsState(if (appeared) 1f else 0f, tween(durationMs, delayMs, EntranceEasing), label = "entrance")
    return graphicsLayer { alpha = progress; translationY = (1 - progress) * 14.dp.toPx() }
}

/** The activity a purchase sheet opens over. */
fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

private val petalAngles = floatArrayOf(0f, 52f, 128f, 180f, -128f, -52f)

/** One petal in the design's 800×800 box centered on the flower. */
private fun petalPath() = Path().apply {
    moveTo(0f, -78f)
    cubicTo(62f, -150f, 78f, -262f, 0f, -372f)
    cubicTo(-78f, -262f, -62f, -150f, 0f, -78f)
    close()
}

/**
 * The Jazu flower: six petals around a green center. Animated, it turns slowly while each petal breathes in turn
 * (the paywall); still, it is the Premium mark on light cards.
 */
@Composable fun JazuFlower(size: Dp, modifier: Modifier = Modifier, dark: Boolean = true, animated: Boolean = false) {
    val moving = animated && !reduceMotion()
    val time = animationSeconds(moving)
    val petal = remember { petalPath() }
    val ink = if (dark) PaywallColor.Text else Ink
    val green = if (dark) PaywallColor.Green else Green
    Canvas(modifier.size(size)) {
        val t = if (moving) time.value else null
        val scale = this.size.width / 800f
        withTransform({
            translate(center.x, center.y)
            scale(scale, scale, Offset.Zero)
            // A turn every 48 s.
            if (t != null) rotate(t % 48f / 48f * 360f, Offset.Zero)
        }) {
            petalAngles.forEachIndexed { index, angle ->
                withTransform({
                    rotate(angle, Offset.Zero)
                    if (t != null) {
                        // Each petal swells to 109% and back every 3.6 s, 0.3 s after the one before.
                        val grow = 1 + 0.045f * (1 - cos((t - index * 0.3f) / 3.6f * 2 * PI.toFloat()))
                        scale(grow, grow, Offset.Zero)
                    }
                }) { drawPath(petal, if (angle == 0f || angle == 180f) ink else green) }
            }
            drawCircle(green, 30f, Offset.Zero)
        }
    }
}

/** A soft green light that drifts and swells over [period] seconds; [x] and [y] are its center in dp. */
class Glow(val size: Float, val color: Color, val opacity: Float, val period: Float, val shift: Float, val x: (Float) -> Float, val y: (Float) -> Float)

/** The paywall's three lights (7, 9 and 8 s loops); [pulse] also fades them a little as they swell. */
val PaywallGlows = listOf(
    Glow(460f, Color(0xFF19A678), 0.55f, 7f, 0f, { 110f }, { 90f }),
    Glow(420f, Color(0xFF22C08C), 0.22f, 9f, 3f, { width -> width - 30f }, { 470f }),
    Glow(440f, Green, 0.3f, 8f, 5f, { 60f }, { height -> height - 20f }),
)
/** The success screen's two lights. */
val SuccessGlows = listOf(
    Glow(460f, Color(0xFF19A678), 0.55f, 7f, 0f, { 195f }, { 270f }),
    Glow(440f, Green, 0.3f, 8f, 5f, { 60f }, { height -> height }),
)

@Composable fun PremiumGlows(glows: List<Glow>, pulse: Boolean, modifier: Modifier = Modifier) {
    val time = animationSeconds(!reduceMotion())
    Canvas(modifier.fillMaxSize()) {
        val t = time.value
        val widthDp = size.width / density
        val heightDp = size.height / density
        glows.forEach { glow ->
            val wave = (1 - cos((t + glow.shift) / glow.period * 2 * PI.toFloat())) / 2
            val radius = glow.size * 0.34f * (1 + 0.14f * wave) * density
            val center = Offset((glow.x(widthDp) + 26 * wave) * density, (glow.y(heightDp) + 18 * wave) * density)
            val alpha = glow.opacity * (if (pulse) 0.85f + 0.15f * wave else 1f)
            drawCircle(Brush.radialGradient(listOf(glow.color.copy(alpha = alpha), glow.color.copy(alpha = 0f)), center, radius), radius, center)
        }
    }
}

/** A light band that sweeps across the button every 2.8 s. */
@Composable fun Modifier.shine(enabled: Boolean): Modifier {
    if (!enabled) return this
    val time = animationSeconds(true)
    return drawWithContent {
        drawContent()
        val phase = time.value % 2.8f / 2.8f
        val progress = min(phase / 0.55f, 1f)
        val eased = if (progress < 0.5f) 2 * progress * progress else 1 - (-2 * progress + 2).pow(2) / 2
        val band = 70.dp.toPx()
        val x = -80.dp.toPx() + (size.width * 1.1f + 80.dp.toPx()) * eased
        rotate(10f, Offset(x + band / 2, size.height / 2)) {
            drawRect(Brush.horizontalGradient(listOf(Color.White.copy(alpha = 0f), Color.White.copy(alpha = 0.35f), Color.White.copy(alpha = 0f)), x, x + band),
                Offset(x, -size.height), Size(band, size.height * 3))
        }
    }
}

private val PopEasing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)

/** The flower pops in (scale 0.2 → 1.12 → 1 with a small twist) while two rings spread out once. */
@Composable fun PoppingFlower(animated: Boolean, modifier: Modifier = Modifier) {
    val time = animationSeconds(animated, until = 2.5f)
    androidx.compose.foundation.layout.Box(modifier.size(150.dp), contentAlignment = androidx.compose.ui.Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val elapsed = if (animated) time.value else 10f
            ring(elapsed - 0.35f, 0.6f)
            ring(elapsed - 0.75f, 0.45f)
        }
        JazuFlower(104.dp, Modifier.graphicsLayer {
            val elapsed = if (animated) time.value else 10f
            val t = PopEasing.transform((elapsed / 0.8f).coerceIn(0f, 1f))
            val (scale, rotation, opacity) = if (t < 0.6f) {
                val k = t / 0.6f
                Triple(0.2f + (1.12f - 0.2f) * k, -40f + 46f * k, k)
            } else {
                val k = (t - 0.6f) / 0.4f
                Triple(1.12f - 0.12f * k, 6f - 6f * k, 1f)
            }
            scaleX = scale; scaleY = scale; rotationZ = rotation; alpha = opacity
        }, dark = true, animated = animated)
    }
}

private fun DrawScope.ring(time: Float, opacity: Float) {
    if (time < 0) return
    val progress = (time / 1.6f).coerceIn(0f, 1f)
    val eased = 1 - (1 - progress).pow(3)
    val radius = (size.minDimension / 2 - 14.dp.toPx()) * (0.6f + 1.3f * eased)
    drawCircle(PaywallColor.Mint.copy(alpha = opacity * 0.7f * (1 - eased)), radius, style = Stroke(2.dp.toPx()))
}

private class Piece(val x: Float, val width: Float, val height: Float, val round: Boolean, val color: Color,
                    val drift: Float, val spin: Float, val duration: Float, val delay: Float)

private val confettiColors = listOf(0xFF19A678, 0xFF5FE0B3, 0xFFEEF3F1, 0xFFF2C14E, 0xFF22C08C, 0xFFE58BB4).map { Color(it) }

/** The design's seeded layout: 70 pieces. */
private val confettiPieces: List<Piece> = run {
    var seed = 7.0
    fun random(): Double { seed = (seed * 16807) % 2_147_483_647; return seed / 2_147_483_647 }
    List(70) { index ->
        val width = 6 + (random() * 6).roundToInt().toFloat()
        val round = random() < 0.25
        val strip = !round && random() < 0.4
        val x = random().toFloat()
        val drift = ((random() - 0.5) * 160).roundToInt().toFloat()
        val spin = ((random() - 0.5) * 1400).roundToInt().toFloat()
        val duration = (2.3 + random() * 2).toFloat()
        val delay = (random() * 1.5).toFloat()
        Piece(x, if (strip) 4f else width, if (round) width else if (strip) 14f else (width * 0.6f).roundToInt().toFloat(), round,
            confettiColors[index % confettiColors.size], drift, spin, duration, delay)
    }
}
private val confettiTotal = confettiPieces.maxOf { it.delay + it.duration }
private val FallEasing = CubicBezierEasing(0.25f, 0.5f, 0.5f, 1f)

/** One burst of confetti falling from above the top edge. */
@Composable fun Confetti(modifier: Modifier = Modifier) {
    val time = animationSeconds(true, until = confettiTotal)
    Canvas(modifier.fillMaxSize()) {
        val elapsed = time.value
        if (elapsed >= confettiTotal) return@Canvas
        confettiPieces.forEach { piece ->
            val raw = (elapsed - piece.delay) / piece.duration
            if (raw < 0 || raw >= 1) return@forEach
            val t = FallEasing.transform(raw)
            // Fully visible until 85% of the fall, then fading out.
            val alpha = if (t < 0.85f) 1f else (1 - (t - 0.85f) / 0.15f).coerceAtLeast(0f)
            val origin = Offset(piece.x * size.width + piece.drift * t * density, (-40 + 940 * t) * density)
            withTransform({ translate(origin.x, origin.y); rotate(piece.spin * t, Offset.Zero) }) {
                val pieceSize = Size(piece.width * density, piece.height * density)
                if (piece.round) drawOval(piece.color.copy(alpha = alpha), size = pieceSize)
                else drawRoundRect(piece.color.copy(alpha = alpha), size = pieceSize, cornerRadius = CornerRadius(2 * density))
            }
        }
    }
}
