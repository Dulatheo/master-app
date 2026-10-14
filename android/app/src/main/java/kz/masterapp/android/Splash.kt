package kz.masterapp.android

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.withInfiniteAnimationFrameNanos
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlin.math.ceil
import kotlin.math.max

// Launch animation from `Splash Loading.dc.html`: the 12 ring segments fill
// around the clock while the scissors snip, looping every SplashCycle seconds.

private const val SplashCycle = 2.4f
private val SplashTint = Color(0xFFE7F5EF)
private val SplashTrack = Color(0xFFC9EBDC)

/**
 * Stays up while [loading], always runs at least one full cycle, and when
 * loading ends finishes the current cycle before [onFinished], so it never
 * cuts off mid-loop.
 */
@Composable fun SplashScreen(loading: Boolean, onFinished: () -> Unit) {
    val start = remember { System.nanoTime() }
    val context = androidx.compose.ui.platform.LocalContext.current
    val finished by rememberUpdatedState(onFinished)
    LaunchedEffect(loading) {
        if (loading) return@LaunchedEffect
        val elapsed = (System.nanoTime() - start) / 1e9f
        val cycles = max(1f, ceil(elapsed / SplashCycle))
        delay(((cycles * SplashCycle - elapsed) * 1000).toLong())
        // One light tap as the app appears.
        singleHaptic(context)
        finished()
    }
    // `spWord`: hidden for the first 10% of 1.2 s, in by 30%.
    val word = remember { Animatable(0f) }
    LaunchedEffect(Unit) { delay(120); word.animateTo(1f, tween(240)) }
    val description = s("backend.loading")
    Column(Modifier.fillMaxSize().background(SplashTint).testTag("splash").semantics { contentDescription = description },
        verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally) {
        SplashMark(Modifier.size(220.dp))
        Text("Tolyq", Modifier.graphicsLayer { alpha = word.value; translationY = (1 - word.value) * 8.dp.toPx() },
            color = Ink, fontSize = 30.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.6).sp)
    }
}

/** The Tolyq mark (icon 2b), drawn in its 1024-unit design space. */
@Composable fun SplashMark(modifier: Modifier = Modifier) {
    val time = produceState(0f) {
        val first = withInfiniteAnimationFrameNanos { it }
        while (isActive) withInfiniteAnimationFrameNanos { value = (it - first) / 1e9f }
    }
    Canvas(modifier) {
        val t = time.value
        scale(size.width / 1024f, size.height / 1024f, pivot = Offset.Zero) {
            val arcBox = Size(452f, 452f)
            val arcOrigin = Offset(512f - 226f, 512f - 226f)
            for (i in 0 until 12) {
                val start = i * 30f - 90f + 3f
                drawArc(SplashTrack, start, 24f, false, arcOrigin, arcBox, style = Stroke(72f))
                val opacity = fillOpacity(t - i * SplashCycle / 12 * .75f)
                if (opacity > 0) drawArc(Green.copy(alpha = opacity), start, 24f, false, arcOrigin, arcBox, style = Stroke(72f))
            }
            // Scissors at half size around the center; blades pivot at (512, 510).
            translate(512f, 512f) { scale(.5f, .5f, pivot = Offset.Zero) { translate(-512f, -516f) {
                val snip = snipAngle(t)
                blade(Offset(420f, 700f), listOf(Offset(429f, 613f), Offset(471f, 637f), Offset(640f, 272f)), -snip)
                blade(Offset(604f, 700f), listOf(Offset(595f, 613f), Offset(553f, 637f), Offset(384f, 272f)), snip)
                drawCircle(SplashTint, 20f, Offset(512f, 514f))
            } } }
        }
    }
}

private fun DrawScope.blade(ring: Offset, points: List<Offset>, angle: Float) {
    rotate(angle, pivot = Offset(512f, 510f)) {
        drawCircle(Ink, 68f, ring, style = Stroke(44f))
        val polygon = Path().apply { moveTo(points[0].x, points[0].y); points.drop(1).forEach { lineTo(it.x, it.y) }; close() }
        drawPath(polygon, Ink, style = Fill)
        drawPath(polygon, Ink, style = Stroke(12f, join = StrokeJoin.Round))
    }
}

/** `spFill`, linear: in over the first 3%, held until 78%, out by 90%. */
private fun fillOpacity(time: Float): Float {
    if (time < 0) return 0f
    val p = (time % SplashCycle) / SplashCycle
    return when { p < .03f -> p / .03f; p < .78f -> 1f; p < .90f -> 1 - (p - .78f) / .12f; else -> 0f }
}

/** `spSnipA/B`: 0 → 11° → 0, ease-in-out, twice per cycle. */
private fun snipAngle(time: Float): Float {
    val half = SplashCycle / 2
    val p = (time % half) / half
    val k = (if (p < .5f) p * 2 else (1 - p) * 2).coerceIn(0f, 1f)
    return 11 * k * k * (3 - 2 * k)
}
