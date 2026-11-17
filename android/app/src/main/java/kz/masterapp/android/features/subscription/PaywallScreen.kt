package kz.masterapp.android.features.subscription

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import kotlinx.coroutines.launch
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.LocalLanguage
import kz.masterapp.android.LocalStrings
import kz.masterapp.android.features.support.legalNoticeParts
import kz.masterapp.android.features.support.openInAppBrowser
import kz.masterapp.android.features.support.siteUrl
import kz.masterapp.android.s
import kz.masterapp.android.shared.PaywallRoute

/**
 * Jazu Premium paywall over the whole app: the features, both plans with store prices, purchase and restore. After a
 * purchase it turns into the success screen. Closing returns wherever it was opened from.
 */
@Composable fun PaywallScreen(dependencies: AppDependencies, route: PaywallRoute) {
    val router = dependencies.router
    val session = dependencies.session
    val viewModel = remember(route) { PaywallViewModel(dependencies.subscription, route.period) }
    var success by remember(route) { mutableStateOf<PremiumSuccess?>(null) }
    val close = { router.paywall = null }
    BackHandler { if (viewModel.busy == null) close() }
    LightStatusBarIcons()
    val finish: (PaywallViewModel.Outcome?) -> Unit = { outcome ->
        when (outcome) {
            is PaywallViewModel.Outcome.Purchased -> success = outcome.success
            is PaywallViewModel.Outcome.Done -> { close(); session.showBanner(outcome.key) }
            is PaywallViewModel.Outcome.Notice -> session.showBanner(outcome.key, null, true, null)
            null -> {}
        }
    }
    // Swallows touches so nothing under the paywall reacts.
    Box(Modifier.fillMaxSize().background(PaywallColor.Background)
        .clickable(remember { MutableInteractionSource() }, indication = null) {}.testTag("paywall")) {
        Crossfade(success, label = "paywall") { shown ->
            if (shown != null) SubscriptionSuccessScreen(shown, route.opensReport, onDone = close,
                onShowSubscription = { if (route.showsSubscription) router.showSubscription() else close() })
            else Paywall(viewModel, close, finish)
        }
    }
}

/** Light status bar icons over the dark paywall; the app's dark icons come back when it closes. */
@Composable private fun LightStatusBarIcons() {
    val view = LocalView.current
    if (view.isInEditMode) return
    DisposableEffect(view) {
        val window = view.context.findActivity()?.window ?: return@DisposableEffect onDispose {}
        val controller = WindowCompat.getInsetsController(window, view)
        val before = controller.isAppearanceLightStatusBars
        controller.isAppearanceLightStatusBars = false
        onDispose { controller.isAppearanceLightStatusBars = before }
    }
}

@Composable internal fun Paywall(viewModel: PaywallViewModel, close: () -> Unit, finish: (PaywallViewModel.Outcome?) -> Unit) {
    val scope = rememberCoroutineScope()
    val activity = LocalContext.current.findActivity()
    var appeared by remember { mutableStateOf(false) }
    LaunchedEffect(viewModel) { appeared = true; viewModel.load() }
    Box(Modifier.fillMaxSize().background(PaywallColor.Background)) {
        PremiumGlows(PaywallGlows, pulse = true)
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, top = 2.dp, bottom = 10.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                Header(viewModel, appeared)
            }
            BottomPanel(viewModel,
                buy = { scope.launch { finish(viewModel.purchase(activity)) } },
                restore = { scope.launch { finish(viewModel.restore()) } },
                retry = { scope.launch { viewModel.load() } })
        }
        Box(Modifier.align(Alignment.TopEnd).windowInsetsPadding(WindowInsets.safeDrawing).padding(end = 16.dp, top = 6.dp)
            .size(34.dp).clip(CircleShape).background(PaywallColor.white(0.1f))
            .clickable(enabled = viewModel.busy == null, onClick = close).testTag("paywall-close"), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Close, s("paywall.close"), Modifier.size(18.dp), tint = PaywallColor.text(0.8f))
        }
    }
    viewModel.errorKey?.let { key ->
        AlertDialog(onDismissRequest = { viewModel.errorKey = null }, text = { Text(s(key)) },
            confirmButton = { TextButton({ viewModel.errorKey = null }) { Text(s("common.ok")) } })
    }
}

@Composable private fun Header(viewModel: PaywallViewModel, appeared: Boolean) {
    JazuFlower(112.dp, Modifier.entrance(appeared, 0), dark = true, animated = true)
    Text("Jazu Premium", Modifier.padding(top = 2.dp).entrance(appeared, 80).semantics { heading() }, color = PaywallColor.Text,
        fontSize = 29.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.7).sp)
    Text(s(viewModel.leadKey), Modifier.padding(top = 4.dp).entrance(appeared, 140), color = PaywallColor.text(0.68f), fontSize = 14.5.sp, textAlign = TextAlign.Center)
    if (viewModel.offersTrial) Pill(s("paywall.trialBadge"), Modifier.padding(top = 10.dp).entrance(appeared, 200))
    Column(Modifier.padding(top = 12.dp).fillMaxWidth()) {
        PremiumFeature.entries.forEachIndexed { index, feature ->
            FeatureRow(feature, viewModel.openFeature == feature, Modifier.entrance(appeared, 250 + index * 70, 500)) { viewModel.toggle(feature) }
        }
    }
}

/** The mint pill: "First month free", "Premium is active". */
@Composable fun Pill(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.clip(CircleShape).background(PaywallColor.Green.copy(alpha = 0.2f)).border(1.dp, PaywallColor.Mint.copy(alpha = 0.35f), CircleShape)
        .padding(horizontal = 13.dp, vertical = 6.dp), color = PaywallColor.Mint, fontSize = 12.5.sp, fontWeight = FontWeight.Bold)
}

@Composable private fun FeatureRow(feature: PremiumFeature, open: Boolean, modifier: Modifier, toggle: () -> Unit) {
    val turn by animateFloatAsState(if (open) 90f else 0f, tween(200), label = "chevron")
    Column(modifier.fillMaxWidth().clickable(remember { MutableInteractionSource() }, indication = null, onClick = toggle).padding(vertical = 7.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
            Box(Modifier.size(22.dp).clip(CircleShape).background(PaywallColor.Green), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Check, null, Modifier.size(14.dp), tint = Color.White)
            }
            Text(s(feature.titleKey), Modifier.weight(1f), color = PaywallColor.Text, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp).rotate(turn), tint = PaywallColor.text(0.35f))
        }
        AnimatedVisibility(open, enter = fadeIn(tween(200)), exit = fadeOut(tween(150))) {
            Text(s(feature.detailKey), Modifier.padding(start = 33.dp, top = 5.dp, bottom = 2.dp), color = PaywallColor.text(0.62f), fontSize = 13.sp, lineHeight = 18.sp)
        }
    }
}

@Composable private fun BottomPanel(viewModel: PaywallViewModel, buy: () -> Unit, restore: () -> Unit, retry: () -> Unit) {
    val text = LocalStrings.current
    val language = LocalLanguage.current
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth()
        .background(Brush.verticalGradient(0f to PaywallColor.Background.copy(alpha = 0f), 0.12f to PaywallColor.Background))
        .padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Plans(viewModel, retry)
        Text(viewModel.terms(text, language), Modifier.padding(top = 10.dp, bottom = 9.dp).heightIn(min = 16.dp), color = PaywallColor.text(0.65f),
            fontSize = 12.5.sp, textAlign = TextAlign.Center)
        CtaButton(viewModel, buy)
        Text(s("paywall.cancelAnytime"), Modifier.padding(top = 8.dp), color = PaywallColor.text(0.5f), fontSize = 12.sp)
        Row(Modifier.padding(top = 4.dp).heightIn(min = 30.dp).clickable(enabled = viewModel.busy == null, onClick = restore).testTag("paywall-restore"),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            if (viewModel.busy == PaywallViewModel.Busy.Restoring) CircularProgressIndicator(Modifier.size(13.dp), color = Color.White, strokeWidth = 1.5.dp)
            Text(s(if (viewModel.busy == PaywallViewModel.Busy.Restoring) "paywall.restoring" else "paywall.restore"),
                color = PaywallColor.Text, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
        }
        val notice = buildAnnotatedString {
            legalNoticeParts(s("paywall.legal")).forEach { part ->
                val page = part.page
                if (page == null) append(part.text)
                else withLink(LinkAnnotation.Clickable(page, TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline))) {
                    openInAppBrowser(context, siteUrl(language) + page + "/")
                }) { append(part.text) }
            }
        }
        Text(notice, Modifier.padding(top = 3.dp), color = PaywallColor.text(0.5f), fontSize = 12.sp, textAlign = TextAlign.Center)
    }
}

@Composable private fun Plans(viewModel: PaywallViewModel, retry: () -> Unit) {
    val offers = viewModel.offers
    when {
        viewModel.phase == PaywallViewModel.Phase.Loading -> Row(Modifier.fillMaxWidth().height(112.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Shimmer(Modifier.weight(1f)); Shimmer(Modifier.weight(1f))
        }
        viewModel.phase == PaywallViewModel.Phase.Failed -> Column(Modifier.fillMaxWidth().height(112.dp).planBackground(false).padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Text(s("paywall.loadFailed"), color = PaywallColor.Text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            Text(s("paywall.loadFailedHint"), Modifier.padding(top = 3.dp), color = PaywallColor.text(0.6f), fontSize = 12.5.sp, textAlign = TextAlign.Center)
            Text(s("paywall.retry"), Modifier.padding(top = 6.dp).clip(CircleShape).background(PaywallColor.white(0.14f)).clickable(onClick = retry)
                .padding(horizontal = 18.dp, vertical = 7.dp), color = PaywallColor.Text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
        // At least the design's 112 dp; larger text grows both cards alike.
        offers != null -> Row(Modifier.fillMaxWidth().heightIn(min = 112.dp).height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PlanCard(viewModel, PremiumPeriod.Year, Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(s("paywall.year"), Modifier.weight(1f), color = PaywallColor.text(0.8f), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                    offers.yearSavingPercent?.let { percent ->
                        Text(s("paywall.save", percent), Modifier.clip(CircleShape).background(PaywallColor.Green).padding(horizontal = 8.dp, vertical = 3.dp),
                            color = Color.White, fontSize = 11.5.sp, fontWeight = FontWeight.Bold)
                    }
                }
                Price(offers.year.displayPrice)
                Text(struck(s("paywall.instead", offers.twelveMonths)), Modifier.padding(top = 2.dp), color = PaywallColor.text(0.55f), fontSize = 12.sp, maxLines = 1)
                Text(s("paywall.perMonth", offers.yearPerMonth), Modifier.padding(top = 2.dp), color = PaywallColor.Mint, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
            PlanCard(viewModel, PremiumPeriod.Month, Modifier.weight(1f)) {
                Text(s("paywall.month"), Modifier.padding(vertical = 2.dp), color = PaywallColor.text(0.8f), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                Price(offers.month.displayPrice)
                Text(s("paywall.monthly"), Modifier.padding(top = 2.dp), color = PaywallColor.text(0.55f), fontSize = 12.sp)
            }
        }
    }
}

/** "вместо ~~286 800 ₸~~": the copy marks the struck-through price with `~~`. */
fun struck(text: String): AnnotatedString = buildAnnotatedString {
    text.split("~~").forEachIndexed { index, part ->
        if (index % 2 == 1) withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { append(part) } else append(part)
    }
}

@Composable private fun Price(text: String) {
    Text(text, Modifier.padding(top = 7.dp), color = PaywallColor.Text, fontSize = 21.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.4).sp, maxLines = 1)
}

private val PlanShape = RoundedCornerShape(20.dp)

private fun Modifier.planBackground(selected: Boolean) = clip(PlanShape)
    .background(if (selected) PaywallColor.Green.copy(alpha = 0.16f) else PaywallColor.white(0.06f))
    .border(if (selected) 2.dp else 1.dp, if (selected) PaywallColor.Green else PaywallColor.white(0.12f), PlanShape)

@Composable private fun PlanCard(viewModel: PaywallViewModel, period: PremiumPeriod, modifier: Modifier, content: @Composable ColumnScope.() -> Unit) {
    val selected = viewModel.selected == period
    Column(modifier.fillMaxHeight().planBackground(selected).clickable { viewModel.select(period) }
        .semantics { this.selected = selected }.padding(horizontal = 14.dp, vertical = 13.dp).testTag("paywall-plan-${period.basePlanId}"), content = content)
}

/** A placeholder that pulses while the prices load. */
@Composable private fun Shimmer(modifier: Modifier) {
    val alpha by rememberInfiniteTransition(label = "shimmer").animateFloat(0.05f, 0.11f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "alpha")
    Box(modifier.fillMaxHeight().clip(PlanShape).background(Color.White.copy(alpha = alpha)))
}

@Composable private fun CtaButton(viewModel: PaywallViewModel, buy: () -> Unit) {
    val buying = viewModel.busy == PaywallViewModel.Busy.Buying
    val active = viewModel.canBuy || buying
    Row(Modifier.fillMaxWidth().clip(CircleShape)
        .background(if (active) PaywallColor.Cta else Brush.linearGradient(listOf(PaywallColor.white(0.1f), PaywallColor.white(0.1f))))
        .shine(viewModel.canBuy && !reduceMotion())
        .clickable(enabled = viewModel.canBuy, onClick = buy).padding(vertical = 17.dp).testTag("paywall-buy"),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        if (buying) CircularProgressIndicator(Modifier.padding(end = 8.dp).size(17.dp), color = Color.White, strokeWidth = 2.dp)
        Text(s(viewModel.ctaKey), color = if (active) Color.White else PaywallColor.white(0.4f), fontSize = 16.5.sp, fontWeight = FontWeight.Bold)
    }
}

/**
 * "Subscription started": shown in place of the paywall right after a purchase, with one burst of confetti, the
 * flower popping in inside two rings, and the dates of the free month or the paid period.
 */
@Composable fun SubscriptionSuccessScreen(success: PremiumSuccess, opensReport: Boolean, onDone: () -> Unit, onShowSubscription: () -> Unit) {
    val language = LocalLanguage.current
    val reduce = reduceMotion()
    val haptics = LocalHapticFeedback.current
    var appeared by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { appeared = true; haptics.performHapticFeedback(HapticFeedbackType.LongPress) }
    val until = SubscriptionFormat.date(success.until, language)
    val price = s(if (success.period == PremiumPeriod.Year) "paywall.perYear" else "paywall.perMonth", success.price)
    val rows = if (success.trial) listOf(
        s("paywall.successToday") to s("paywall.successFree"), s("subscription.rowFirstCharge") to until, s("paywall.successThen") to price)
    else listOf(
        s("subscription.rowPlan") to s(if (success.period == PremiumPeriod.Year) "subscription.planYear" else "subscription.planMonth"),
        s("paywall.successPaid") to price, s("subscription.rowNextCharge") to until)
    val title = s(if (success.trial) "paywall.successTitleTrial" else "paywall.successTitlePaid")
    Box(Modifier.fillMaxSize().background(PaywallColor.Background).testTag("subscription-success")) {
        PremiumGlows(SuccessGlows, pulse = false)
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                PoppingFlower(!reduce)
                Pill(s(if (success.trial) "subscription.pillTrial" else "paywall.successPillPaid"), Modifier.padding(top = 6.dp).entrance(appeared, 350))
                Text(title, Modifier.padding(top = 14.dp).entrance(appeared, 450).semantics { heading(); contentDescription = title },
                    color = PaywallColor.Text, fontSize = 28.sp, lineHeight = 33.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.7).sp, textAlign = TextAlign.Center)
                Text(if (success.trial) s("paywall.successTextTrial", until) else s("paywall.successTextPaid"), Modifier.padding(top = 8.dp).entrance(appeared, 550),
                    color = PaywallColor.text(0.7f), fontSize = 15.sp, lineHeight = 21.sp, textAlign = TextAlign.Center)
                Column(Modifier.padding(top = 22.dp).entrance(appeared, 700).fillMaxWidth().clip(PlanShape).background(PaywallColor.white(0.06f))
                    .border(1.dp, PaywallColor.white(0.12f), PlanShape).padding(horizontal = 16.dp, vertical = 4.dp)) {
                    rows.forEach { (label, value) ->
                        Row(Modifier.padding(vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(label, Modifier.weight(1f), color = PaywallColor.text(0.6f), fontSize = 14.sp)
                            Text(value, color = PaywallColor.Text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
                        }
                    }
                }
                Text(if (success.trial) s("subscription.noteTrial", until) else s("paywall.successNotePaid"), Modifier.padding(top = 12.dp).entrance(appeared, 800),
                    color = PaywallColor.text(0.55f), fontSize = 12.5.sp, lineHeight = 17.sp, textAlign = TextAlign.Center)
            }
            Column(Modifier.entrance(appeared, 900).padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(s(if (opensReport) "paywall.successOpenReport" else "paywall.successDone"), Modifier.fillMaxWidth().clip(CircleShape).background(PaywallColor.Cta)
                    .clickable(onClick = onDone).padding(vertical = 17.dp).testTag("success-done"),
                    color = Color.White, fontSize = 16.5.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                Text(s("paywall.successShowSubscription"), Modifier.padding(top = 7.dp).heightIn(min = 30.dp).clickable(onClick = onShowSubscription)
                    .padding(horizontal = 12.dp, vertical = 6.dp).testTag("success-subscription"), color = PaywallColor.Text, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        if (!reduce) Confetti()
    }
}
