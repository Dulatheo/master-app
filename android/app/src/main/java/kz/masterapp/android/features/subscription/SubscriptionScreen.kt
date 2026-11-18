package kz.masterapp.android.features.subscription

import kz.masterapp.core.ReminderUsage
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.BuildConfig
import kz.masterapp.android.Green
import kz.masterapp.android.Ink
import kz.masterapp.android.LocalLanguage
import kz.masterapp.android.Mint
import kz.masterapp.android.Muted
import kz.masterapp.android.PageTop
import kz.masterapp.android.Refreshable
import kz.masterapp.android.Soft
import kz.masterapp.android.s
import kz.masterapp.core.SubscriptionPlan

private val HeroBackground = Color(0xFF101613)
private val RowDivider = Color(0xFFF1F5F3)
private val WarnFill = Color(0xFFFFF1E6)
private val WarnText = Color(0xFF7A4A2A)
private val CanceledPill = Color(0xFFF2A06A)
private val CanceledPillText = Color(0xFF3A2119)
private val BrandDark = Color(0xFF0B7A58)
private val Faint = Color(0xFF9AA2AA)
private val Skeleton = Color(0xFFE5EBE8)
private val Loss = Color(0xFFB0532F)
private val LossTint = Color(0xFFFBEAE3)
private val CardShape = RoundedCornerShape(22.dp)

/**
 * More → Subscription: the plan, its dates and where it was bought, managing it in the store, and what Premium
 * includes (the same rules as iOS `SubscriptionView`).
 */
@Composable fun SubscriptionScreen(dependencies: AppDependencies) {
    val router = dependencies.router
    val store = dependencies.subscription
    val session = dependencies.session
    val scope = rememberCoroutineScope()
    var offers by remember { mutableStateOf<PremiumOffers?>(null) }
    var restoring by remember { mutableStateOf(false) }
    var refreshing by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    BackHandler { router.subscriptionScreen = false }
    // Each return (from Google Play too) reads the plan again.
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_RESUME) store.load() }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(Unit) { offers = runCatching { store.catalog.offers() }.getOrNull() }
    val restore: () -> Unit = {
        scope.launch {
            restoring = true
            try {
                session.showBanner(if (store.restore()) "paywall.restored" else "paywall.nothingToRestore")
            } catch (e: CancellationException) { throw e } catch (e: Exception) { failed = true } finally { restoring = false }
        }
    }
    Column(Modifier.fillMaxSize().background(Soft).testTag("subscription")) {
        PageTop(s("subscription.title"), { router.subscriptionScreen = false })
        Refreshable(session, Modifier.weight(1f), refreshing = refreshing, onRefresh = {
            scope.launch { refreshing = true; try { store.loadNow() } finally { refreshing = false } }
        }) {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)) {
                val plan = store.plan
                when {
                    plan != null -> Content(dependencies, plan, offers, restoring, restore)
                    store.phase == "failed" -> FailureCard { store.load() }
                    else -> SkeletonBlocks()
                }
            }
        }
    }
    if (failed) AlertDialog(onDismissRequest = { failed = false }, text = { Text(s("paywall.failed")) },
        confirmButton = { TextButton({ failed = false }) { Text(s("common.ok")) } })
}

@Composable private fun SkeletonBlocks() {
    Box(Modifier.fillMaxWidth().height(150.dp).clip(CardShape).background(Skeleton))
    Box(Modifier.fillMaxWidth().height(230.dp).clip(CardShape).background(Skeleton))
    Box(Modifier.fillMaxWidth().height(52.dp).clip(CircleShape).background(Skeleton))
}

@Composable private fun FailureCard(retry: () -> Unit) {
    Column(Modifier.fillMaxWidth().clip(CardShape).background(Color.White).padding(horizontal = 22.dp, vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(48.dp).clip(CircleShape).background(LossTint), contentAlignment = Alignment.Center) {
            Text("!", color = Loss, fontSize = 22.sp, fontWeight = FontWeight.Bold)
        }
        Text(s("subscription.loadFailed"), Modifier.padding(top = 12.dp), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(s("subscription.loadFailedHint"), Modifier.padding(top = 6.dp), color = Muted, fontSize = 13.5.sp, textAlign = TextAlign.Center)
        Text(s("paywall.retry"), Modifier.padding(top = 16.dp).clip(CircleShape).background(Green).clickable(onClick = retry)
            .padding(horizontal = 26.dp, vertical = 12.dp), color = Color.White, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable private fun Content(dependencies: AppDependencies, plan: SubscriptionPlan, offers: PremiumOffers?, restoring: Boolean, restore: () -> Unit) {
    val router = dependencies.router
    val store = dependencies.subscription
    val context = LocalContext.current
    val language = LocalLanguage.current
    val status = plan.status
    val until = SubscriptionFormat.parse(plan.expiresAt)?.let { SubscriptionFormat.date(it, language) }.orEmpty()
    // Prices come from this phone's store: only a Google Play plan has one here.
    val price = plan.period?.takeIf { plan.store == "google" }?.let { offers?.offer(it)?.displayPrice }
    Hero(plan, status, until)
    if (status != SubscriptionStatus.Free) Details(plan, status, until, price)
    if (status.isRunning) plan.reminders?.let { RemindersCard(it) }
    val note = when (status) {
        SubscriptionStatus.Trial -> if (plan.store == "apple") s("subscription.noteOtherStore") else s("subscription.noteTrial", until)
        SubscriptionStatus.Canceled -> s("subscription.noteCanceled", until)
        SubscriptionStatus.Expired -> s("subscription.noteExpired")
        SubscriptionStatus.Active -> when (plan.store) {
            "apple" -> s("subscription.noteOtherStore")
            "google" -> s("subscription.noteGoogle")
            else -> null
        }
        SubscriptionStatus.Free -> null
    }
    if (note != null) {
        val warn = status == SubscriptionStatus.Canceled || status == SubscriptionStatus.Expired
        Text(note, Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(if (warn) WarnFill else Mint).padding(horizontal = 14.dp, vertical = 12.dp),
            color = if (warn) WarnText else BrandDark, fontSize = 13.sp, lineHeight = 18.sp)
    }
    val ctaKey = when (status) {
        SubscriptionStatus.Free -> if (store.offersTrial) "paywall.ctaTrial" else "paywall.ctaBuy"
        SubscriptionStatus.Expired -> "paywall.ctaBuy"
        SubscriptionStatus.Canceled -> "subscription.resume"
        else -> null
    }
    if (ctaKey != null) {
        Text(s(ctaKey), Modifier.fillMaxWidth().clip(CircleShape).background(Green)
            .clickable { router.openPaywall(plan.period ?: PremiumPeriod.Year, showsSubscription = false) }.padding(vertical = 16.dp).testTag("subscription-cta"),
            color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
    // A subscription from another store is managed only there: the note says so, and no button leads out (as on iOS).
    if (status.isRunning && plan.store != "apple") {
        Text(s("subscription.manage"), Modifier.fillMaxWidth().clip(CircleShape).background(Color.White)
            .clickable { manage(context) }.padding(vertical = 15.dp).testTag("subscription-manage"),
            color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
    // Only a plan bought in Google Play can change period here; one from the App Store changes there.
    val period = plan.period
    if ((status == SubscriptionStatus.Trial || status == SubscriptionStatus.Active) && plan.store == "google" && period != null) {
        val title = if (period == PremiumPeriod.Month) s("subscription.toYear", offers?.yearSavingPercent ?: 33) else s("subscription.toMonth")
        Text(title, Modifier.fillMaxWidth().clickable { router.openPaywall(period.other, showsSubscription = false) }.padding(vertical = 6.dp),
            color = BrandDark, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
    Features(locked = status.isLocked)
    Row(Modifier.fillMaxWidth().clickable(enabled = !restoring, onClick = restore).padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        if (restoring) CircularProgressIndicator(Modifier.padding(end = 7.dp).size(13.dp), strokeWidth = 1.5.dp)
        Text(s(if (restoring) "paywall.restoring" else "paywall.restore"), color = Color(0xFF5B646D), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable private fun Hero(plan: SubscriptionPlan, status: SubscriptionStatus, until: String) {
    val (pillKey, pillFill, pillText) = when (status) {
        SubscriptionStatus.Free -> Triple("subscription.pillFree", Color.White.copy(alpha = 0.12f), PaywallColor.Text)
        SubscriptionStatus.Trial -> Triple("subscription.pillTrial", PaywallColor.Green, Color.White)
        SubscriptionStatus.Active -> Triple("subscription.pillActive", PaywallColor.Green, Color.White)
        SubscriptionStatus.Canceled -> Triple("subscription.pillCanceled", CanceledPill, CanceledPillText)
        SubscriptionStatus.Expired -> Triple("subscription.pillExpired", CanceledPill, CanceledPillText)
    }
    val line = when (status) {
        SubscriptionStatus.Free -> s("subscription.heroFree")
        SubscriptionStatus.Trial -> s("subscription.heroTrial", until)
        SubscriptionStatus.Active -> s("subscription.heroActive", until)
        SubscriptionStatus.Canceled -> s("subscription.heroCanceled", until)
        SubscriptionStatus.Expired -> s("subscription.heroExpired", until)
    }
    Row(Modifier.fillMaxWidth().clip(CardShape).background(HeroBackground)
        .drawBehind {
            // A green light behind the flower, off the top right corner.
            val center = Offset(size.width - 55.dp.toPx(), 45.dp.toPx())
            val radius = 66.dp.toPx()
            drawCircle(Brush.radialGradient(listOf(PaywallColor.Green.copy(alpha = 0.45f), PaywallColor.Green.copy(alpha = 0f)), center, radius), radius, center)
        }
        .padding(start = 20.dp, end = 18.dp, top = 18.dp, bottom = 18.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(Modifier.weight(1f)) {
            Text(s(pillKey), Modifier.clip(CircleShape).background(pillFill).padding(horizontal = 10.dp, vertical = 4.dp),
                color = pillText, fontSize = 11.5.sp, fontWeight = FontWeight.Bold)
            Text("Jazu Premium", Modifier.padding(top = 10.dp), color = PaywallColor.Text, fontSize = 23.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.4).sp)
            Text(line, Modifier.padding(top = 4.dp), color = PaywallColor.text(0.7f), fontSize = 13.5.sp)
        }
        JazuFlower(74.dp, dark = true)
    }
}

@Composable private fun Details(plan: SubscriptionPlan, status: SubscriptionStatus, until: String, price: String?) {
    val language = LocalLanguage.current
    val period = plan.period
    var planName = period?.let { s(if (it == PremiumPeriod.Year) "subscription.planYear" else "subscription.planMonth") } ?: "Premium"
    if (price != null && period != null) planName += " · " + s(if (period == PremiumPeriod.Year) "paywall.perYear" else "paywall.perMonth", price)
    val rows = mutableListOf(s("subscription.rowPlan") to planName)
    rows += s("subscription.rowStatus") to s(when (status) {
        SubscriptionStatus.Trial -> "subscription.statusTrial"
        SubscriptionStatus.Canceled -> "subscription.statusCanceled"
        SubscriptionStatus.Expired -> "subscription.statusExpired"
        else -> "subscription.statusActive"
    })
    SubscriptionFormat.parse(plan.startedAt)?.let { rows += s("subscription.rowStarted") to SubscriptionFormat.date(it, language) }
    plan.store?.let { rows += s("subscription.rowStore") to s(if (it == "apple") "subscription.storeApple" else "subscription.storeGoogle") }
    val charge = listOfNotNull(until, price).joinToString(" · ")
    rows += when (status) {
        SubscriptionStatus.Trial -> s("subscription.rowFirstCharge") to charge
        SubscriptionStatus.Active -> s("subscription.rowNextCharge") to charge
        SubscriptionStatus.Canceled -> s("subscription.rowAccessUntil") to until
        else -> s("subscription.rowEnded") to until
    }
    rows += s("subscription.rowAutoRenew") to s(if (plan.autoRenew) "subscription.autoRenewOn" else "subscription.autoRenewOff")
    Column(Modifier.fillMaxWidth().clip(CardShape).background(Color.White).padding(horizontal = 18.dp, vertical = 4.dp)) {
        rows.forEachIndexed { index, (label, value) ->
            Row(Modifier.padding(vertical = 13.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(label, color = Muted, fontSize = 13.5.sp)
                Text(value, Modifier.weight(1f), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
            }
            if (index < rows.lastIndex) HorizontalDivider(color = RowDivider)
        }
    }
}

/** "Напоминания в WhatsApp · 12 из 150 в этом месяце" with a bar; a note once the month's limit is reached (iOS `remindersCard`). */
@Composable private fun RemindersCard(reminders: ReminderUsage) {
    Column(Modifier.fillMaxWidth().clip(CardShape).background(Color.White).padding(horizontal = 18.dp, vertical = 14.dp).testTag("subscription-reminders"),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(s("subscription.remindersTitle"), color = Muted, fontSize = 13.5.sp)
            Text(s("subscription.remindersUsed", reminders.used, reminders.limit), Modifier.weight(1f), color = if (reminders.isFull) WarnText else Ink,
                fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
        }
        Box(Modifier.fillMaxWidth().height(6.dp).clip(CircleShape).background(Soft)) {
            if (reminders.used > 0) Box(Modifier.fillMaxWidth(reminders.fraction).widthIn(min = 6.dp).fillMaxHeight().clip(CircleShape)
                .background(if (reminders.isFull) CanceledPill else Green))
        }
        if (reminders.isFull) Text(s("subscription.remindersFull"), color = WarnText, fontSize = 12.5.sp, lineHeight = 18.sp)
    }
}

@Composable private fun Features(locked: Boolean) {
    val locale = java.util.Locale.forLanguageTag(LocalLanguage.current)
    Column(Modifier.fillMaxWidth().clip(CardShape).background(Color.White).padding(start = 18.dp, end = 18.dp, top = 14.dp, bottom = 4.dp)) {
        Text(s(if (locked) "subscription.featuresLocked" else "subscription.featuresIncluded").uppercase(locale), Modifier.padding(bottom = 4.dp),
            color = Faint, fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.5.sp)
        PremiumFeature.entries.forEachIndexed { index, feature ->
            Row(Modifier.padding(vertical = 11.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(24.dp).clip(CircleShape).background(if (locked) Soft else Mint), contentAlignment = Alignment.Center) {
                    Icon(if (locked) Icons.Rounded.Lock else Icons.Rounded.Check, null, Modifier.size(13.dp), tint = if (locked) Faint else Green)
                }
                Text(s(feature.titleKey), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
            }
            if (index < PremiumFeature.entries.lastIndex) HorizontalDivider(color = RowDivider)
        }
    }
}

/** Google Play's subscription page for this app. */
private fun manage(context: android.content.Context) {
    val url = "https://play.google.com/store/account/subscriptions?sku=${PlayPremiumCatalog.PRODUCT_ID}&package=${BuildConfig.APPLICATION_ID}"
    try { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } catch (_: ActivityNotFoundException) {}
}
