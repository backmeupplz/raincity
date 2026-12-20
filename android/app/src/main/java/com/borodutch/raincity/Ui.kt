package com.borodutch.raincity

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

const val ATTRIBUTION = "Route and arrival data used in this product or service is provided by permission of TransLink."

/** TransLink's required line, then feedback, privacy and source code (MIT) links. */
@Composable
private fun Attribution(a: Actions, modifier: Modifier = Modifier) {
    val link = TextLinkStyles(SpanStyle(color = T.accent))
    Text(buildAnnotatedString {
        append(ATTRIBUTION)
        append("\n")
        withLink(LinkAnnotation.Clickable("feedback", link) { a.feedback() }) { append("Send feedback") }
        append(" · ")
        withLink(LinkAnnotation.Url("https://raincitytransit.com/privacy", link)) { append("Privacy") }
        append(" · ")
        withLink(LinkAnnotation.Url("https://git.borodutch.com/backmeupplz/raincity", link)) { append("Source code") }
        append(" (MIT)")
    }, modifier, color = T.muted, fontSize = 12.sp, lineHeight = 20.sp)
}
private val fade = fadeIn(tween(150)) togetherWith fadeOut(tween(150))

class Actions(val enableLocation: () -> Unit, val share: (String) -> Unit, val feedback: () -> Unit)

@Composable
fun App(vm: AppModel, actions: Actions) = RaincityTheme {
    // Window size class by the current window width (split screen included): compact < 600 dp is one pane.
    val width = LocalConfiguration.current.screenWidthDp
    // Side system bars and cutouts (phones in landscape) pad the whole app; bottom bars are handled per list.
    Box(Modifier.fillMaxSize().background(T.bg).windowInsetsPadding(WindowInsets.displayCutout.union(WindowInsets.navigationBars).only(WindowInsetsSides.Horizontal))) {
        if (width >= 600) Wide(vm, actions, (width * 0.4f).coerceIn(380f, 420f).dp) else Compact(vm, actions)
        vm.toast?.let { Toast(it, Modifier.align(Alignment.TopCenter)) { vm.toast = null } }
    }
}

private enum class Screen { STOP, SEARCH, ASK, NEARBY }

private fun AppModel.screen() = when {
    stopId != null -> Screen.STOP
    searchOpen || loc == Loc.DENIED || loc == Loc.OFF -> Screen.SEARCH
    loc == Loc.ASK -> Screen.ASK
    else -> Screen.NEARBY
}

@Composable
private fun Compact(vm: AppModel, a: Actions) {
    AnimatedContent(vm.screen(), transitionSpec = { fade }, label = "screen") { s ->
        when (s) {
            Screen.STOP -> StopPane(vm, a)
            Screen.SEARCH -> Box(Modifier.fillMaxSize()) {
                StopMap(vm, Modifier.fillMaxSize())
                SearchPane(vm, a, overMap = true)
            }
            Screen.ASK -> Ask(vm, a)
            Screen.NEARBY -> Nearby(vm, a)
        }
    }
}

@Composable
private fun Wide(vm: AppModel, a: Actions, listWidth: Dp) = Row(Modifier.fillMaxSize()) {
    Box(Modifier.width(listWidth).fillMaxHeight().background(T.bg)) {
        AnimatedContent(vm.screen(), transitionSpec = { fade }, label = "pane") { s ->
            when (s) {
                Screen.STOP -> StopPane(vm, a)
                Screen.SEARCH -> SearchPane(vm, a, overMap = false)
                Screen.ASK -> Ask(vm, a)
                Screen.NEARBY -> Nearby(vm, a)
            }
        }
    }
    Box(Modifier.width(hairline()).fillMaxHeight().background(T.line))
    StopMap(vm, Modifier.weight(1f).fillMaxHeight())
}

// ---------- Nearby ----------

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Nearby(vm: AppModel, a: Actions) {
    val b = vm.nearby
    val now = b?.serverNow(vm.tick) ?: 0
    val lines = b?.lines?.mapNotNull { l -> l.upcoming(now) }.orEmpty()
    Column(Modifier.fillMaxSize()) {
        Spacer(Modifier.statusBarsPadding())
        // Map button: compact windows only (wide ones show the map beside the list); opens the map without the keyboard.
        val conf = LocalConfiguration.current
        // Feedback (SPEC "Feedback") in every window size, left of the map button.
        val buttons: @Composable () -> Unit = {
            FeedbackBtn(a)
            if (conf.screenWidthDp < 600) IconBtn(R.drawable.ic_map, "Map") { vm.openMap() }
        }
        // Short windows (phones in landscape) skip the wordmark so more than two rows fit under the search field.
        val tall = conf.screenHeightDp >= 480
        if (tall) Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 6.dp).heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Image(painterResource(R.drawable.ic_mark), null, Modifier.padding(end = 10.dp).size(28.dp))
            Text("Raincity", Modifier.weight(1f), fontSize = 26.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp, maxLines = 1, softWrap = false,
                autoSize = TextAutoSize.StepBased(14.sp, 26.sp, 1.sp)) // shrinks beside the header buttons at large font scales
            buttons()
        }
        Row(Modifier.padding(start = 16.dp, end = if (tall) 16.dp else 4.dp, top = 4.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            // Looks like the search field, always on top; tapping it opens the real one (search pane, autofocused).
            Row(Modifier.weight(1f).height(48.dp).clip(RoundedCornerShape(12.dp))
                .background(T.surface).border(1.dp, T.line, RoundedCornerShape(12.dp))
                .clickable { vm.openSearch() }, verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_search), "Search stops", Modifier.padding(start = 14.dp, end = 10.dp).size(22.dp), tint = T.muted)
                Text("Stop name, number or route", color = T.muted, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (!tall) buttons()
        }
        // Place, then freshness; the freshness wraps under the place when the window or font is too tight for one line.
        @OptIn(ExperimentalLayoutApi::class)
        FlowRow(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 10.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            val place = b?.stops?.firstOrNull()?.name?.let { "Near ${Fmt.near(it)}" } ?: if (b == null) "Finding stops near you…" else ""
            Text(place, color = T.muted, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (b != null) Text(status(vm.nearbyFresh, vm.nearbyFailed, b, vm.tick), color = T.muted, fontSize = 14.sp, maxLines = 1, style = tabular())
        }
        Hairline(0.dp)
        PullToRefreshBox(vm.refreshing, { vm.refresh(user = true) }, Modifier.fillMaxSize()) {
            when {
                b == null && vm.nearbyFailed -> Empty("Can't reach Raincity", "Try again") { vm.refresh(user = true) }
                b == null -> { // waiting for the very first fix: no spinner; offer search if it takes long (tablets without GPS)
                    var slow by remember { mutableStateOf(false) }
                    LaunchedEffect(Unit) { kotlinx.coroutines.delay(8_000); slow = true }
                    if (slow) Empty("Still looking for your location", "Search stops") { vm.openSearch() }
                }
                lines.isEmpty() && vm.nearbyFresh -> Empty("No stops near you", "Open the map") { vm.openMap() }
                else -> LazyColumn(Modifier.fillMaxSize().alpha(if (vm.nearbyFresh) 1f else 0.5f), vm.nearbyList,
                    contentPadding = WindowInsets.navigationBars.only(WindowInsetsSides.Bottom).asPaddingValues()) {
                    items(lines) { l ->
                        LineRow(l, now, more = 2, showStop = true) { vm.openStop(l.stop!!.id, l.stop) }
                        Hairline(16.dp)
                    }
                    item { Footer(a) }
                }
            }
        }
    }
}

private fun status(fresh: Boolean, failed: Boolean, b: Board, tick: Long): String {
    if (!fresh && !failed) return "Updating…"
    val age = (tick - b.at).coerceAtLeast(0)
    val ago = when { age < 10 -> "just now"; age < 60 -> "$age s ago"; else -> "${age / 60} min ago" }
    return when {
        failed -> "Offline · $ago"
        b.live > 0 && b.lines.any { it.kind == "bus" } -> "Live · updated $ago" // realtime covers buses only
        else -> "Scheduled times"
    }
}

/** The line with only departures that haven't left yet, or null when none are left. */
private fun Line.upcoming(now: Long) = deps.filter { Fmt.minutes(it.t, now) >= 0 }.takeIf { it.isNotEmpty() }?.let { copy(deps = it) }

@Composable
private fun LineRow(l: Line, now: Long, more: Int, showStop: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 72.dp).clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically) {
        // Fixed badge column so headsigns line up whether the badge says "9" or "Millennium".
        Box(Modifier.width(80.dp)) { RouteBadge(l) }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(l.headsign, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val s = l.stop
            if (showStop && s != null) Text(Fmt.place(s.name) + (s.dist?.let { " · ${Fmt.dist(it)}" } ?: ""), color = T.muted, fontSize = 13.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
            // Stop screen: no stop line, so the later times sit under the headsign and long headsigns keep their room.
            if (!showStop) Later(l.deps.drop(1).take(more), now, Modifier.padding(top = 2.dp))
        }
        Spacer(Modifier.width(12.dp))
        Times(l.deps.take(if (showStop) 1 + more else 1), now)
    }
}

@Composable
private fun Times(deps: List<Dep>, now: Long) = Column(horizontalAlignment = Alignment.End) {
    val first = deps.first()
    val m = Fmt.minutes(first.t, now)
    val c = if (first.live) T.accent else T.ink
    Row(Modifier.semantics(mergeDescendants = true) {
        contentDescription = (if (m < 1) "Now" else "$m minutes") + if (first.live) ", live" else ", scheduled"
    }) {
        if (first.live) LiveGlyph(c, Modifier.align(Alignment.Top).padding(top = 6.dp, end = 4.dp))
        Text(if (m < 1) "Now" else "$m", Modifier.alignByBaseline(), color = c, fontSize = 28.sp, fontWeight = FontWeight.SemiBold, style = tabular().copy(lineHeight = 30.sp))
        if (m >= 1) Text(" min", Modifier.alignByBaseline(), color = c, fontSize = 13.sp, fontWeight = FontWeight.Medium)
    }
    Later(deps.drop(1), now)
}

/** "8, 15 min": later departures, small and muted, live ones in the accent. */
@Composable
private fun Later(deps: List<Dep>, now: Long, modifier: Modifier = Modifier) {
    if (deps.isNotEmpty()) Text(buildAnnotatedString {
        deps.forEachIndexed { i, d ->
            if (i > 0) append(", ")
            withStyle(SpanStyle(color = if (d.live) T.accent else T.muted)) { append("${Fmt.minutes(d.t, now)}") }
        }
        append(" min")
    }, modifier, color = T.muted, fontSize = 13.sp, style = tabular()) // wraps at large font scales instead of losing times
}

/** Two short static arcs, like a signal: marks a realtime prediction. */
@Composable
fun LiveGlyph(color: Color, modifier: Modifier = Modifier, size: Dp = 9.dp) = Canvas(modifier.size(size)) {
    val w = this.size.width
    val stroke = Stroke(w * 0.17f, cap = StrokeCap.Round)
    for (r in listOf(w * 0.5f, w * 0.95f))
        drawArc(color, -90f, 90f, false, Offset(-r, w - r), Size(r * 2, r * 2), style = stroke)
}

@Composable
private fun RouteBadge(l: Line) {
    val bg = Color(l.color)
    val border = if (T.dark && bg.luminance() < 0.05f) Modifier.border(1.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(8.dp)) else Modifier
    val bus = l.kind == "bus"
    Box(Modifier.widthIn(min = 44.dp).heightIn(min = 34.dp).clip(RoundedCornerShape(8.dp)).background(bg).then(border)
        .padding(horizontal = if (bus) 8.dp else 6.dp), contentAlignment = Alignment.Center) {
        // Rail names ("Millennium") shrink to fit the 80 dp badge column instead of being cut off, at any font scale:
        // the floor is 8 dp, not 8 sp, which at 200 % font would still be too wide.
        val min = with(LocalDensity.current) { 8.dp.toSp() }
        Text(Fmt.badge(l.route), color = Color(l.text), fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false,
            fontSize = if (bus) 16.sp else 12.sp, autoSize = if (bus) null else TextAutoSize.StepBased(min, 12.sp, 0.5.sp))
    }
}

@Composable
private fun Footer(a: Actions) = Column(Modifier.fillMaxWidth().padding(16.dp, 16.dp, 16.dp, 24.dp)) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        LiveGlyph(T.accent, Modifier.padding(end = 6.dp))
        Text("Live times. Trains, SeaBus and others run to schedule.", color = T.muted, fontSize = 12.sp)
    }
    Attribution(a, Modifier.padding(top = 8.dp))
}

@Composable
private fun Empty(title: String, action: String, onAction: () -> Unit) =
    Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(title, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(16.dp))
        Button(action, onClick = onAction)
    }

// ---------- Stop ----------

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun StopPane(vm: AppModel, a: Actions) {
    BackHandler { vm.closeStop() }
    val b = vm.stop
    val s = b?.stop ?: vm.stopHint
    val now = (b ?: vm.nearby)?.serverNow(vm.tick) ?: nowS()
    val lines = vm.stopLines.mapNotNull { it.upcoming(now) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            IconBtn(R.drawable.ic_back, "Back") { vm.closeStop() }
            Spacer(Modifier.weight(1f))
            IconBtn(R.drawable.ic_share, "Share") { a.share("https://raincitytransit.com/s/${s?.id ?: vm.stopId}") }
        }
        Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp)) {
            Text(s?.name ?: "", fontSize = 24.sp, fontWeight = FontWeight.Bold, lineHeight = 29.sp)
            val sub = when {
                s == null -> ""
                s.kind == "bus" -> "Stop ${s.code}"
                else -> s.routes.joinToString(" · ") { Fmt.badge(it) }
            }
            val st = if (b != null) "  ·  " + status(true, vm.stopFailed != null, b, vm.tick) else ""
            Text(sub + st, Modifier.padding(top = 4.dp), color = T.muted, fontSize = 14.sp, style = tabular(), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Hairline(0.dp)
        PullToRefreshBox(vm.refreshing, { vm.refresh(user = true) }, Modifier.fillMaxSize()) {
            when {
                vm.stopFailed == "unknown" -> Empty("This stop doesn't exist", "Back") { vm.closeStop() }
                b != null && lines.isEmpty() -> Empty("No departures in the next 3 hours", "Back") { vm.closeStop() }
                else -> LazyColumn(Modifier.fillMaxSize().alpha(if (b != null) 1f else 0.5f), vm.stopList,
                    contentPadding = WindowInsets.navigationBars.only(WindowInsetsSides.Bottom).asPaddingValues()) {
                    items(lines) { l ->
                        LineRow(l, now, more = 4, showStop = false) {}
                        Hairline(16.dp)
                    }
                    if (b != null) item { Footer(a) }
                }
            }
        }
    }
}

// ---------- Search + map ----------

@Composable
private fun SearchPane(vm: AppModel, a: Actions, overMap: Boolean) {
    val canClose = vm.loc == Loc.ON || vm.loc == Loc.ASK
    BackHandler(vm.searchOpen && canClose) { vm.closeSearch() }
    val typing = vm.query.isNotBlank()
    Column(Modifier.fillMaxSize().then(if (typing || !overMap) Modifier.background(T.bg) else Modifier)) {
        Column(Modifier.statusBarsPadding().padding(12.dp)) {
            SearchField(vm, a, if (canClose && vm.searchOpen) ({ vm.closeSearch() }) else null, autoFocus = vm.searchOpen && vm.focusSearch && !typing)
            if (vm.loc == Loc.DENIED || vm.loc == Loc.OFF) Banner(a)
        }
        if (typing) {
            Hairline(0.dp)
            val r = vm.results
            if (r != null && r.isEmpty()) Text("No stops match “${vm.query.trim()}”", Modifier.padding(16.dp), color = T.muted, fontSize = 15.sp)
            LazyColumn(Modifier.fillMaxSize().imePadding(), vm.searchList, contentPadding = WindowInsets.navigationBars.only(WindowInsetsSides.Bottom).asPaddingValues()) {
                items(r.orEmpty()) { s ->
                    ResultRow(s) { vm.openStop(s.id, s) }
                    Hairline(16.dp)
                }
                if (!r.isNullOrEmpty()) item { Attribution(a, Modifier.padding(16.dp)) }
            }
        } else if (!overMap) {
            Text("Search by stop name, 5-digit stop number or route, or pick a stop on the map.", Modifier.padding(16.dp), color = T.muted, fontSize = 15.sp, lineHeight = 21.sp)
            Spacer(Modifier.weight(1f))
            Attribution(a, Modifier.windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom)).padding(16.dp))
        }
    }
}

@Composable
private fun SearchField(vm: AppModel, a: Actions, onBack: (() -> Unit)?, autoFocus: Boolean) {
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current // the Search key hides it so the results show (phones in landscape)
    if (autoFocus) LaunchedEffect(Unit) { focus.requestFocus() }
    Row(Modifier.fillMaxWidth().height(52.dp).clip(RoundedCornerShape(14.dp)).background(T.surface).border(1.dp, T.line, RoundedCornerShape(14.dp)),
        verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) IconBtn(R.drawable.ic_back, "Close search", onClick = onBack)
        else Icon(painterResource(R.drawable.ic_search), null, Modifier.padding(start = 14.dp, end = 10.dp).size(22.dp), tint = T.muted)
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (vm.query.isEmpty()) Text("Stop name, number or route", color = T.muted, fontSize = 17.sp, maxLines = 1)
            BasicTextField(vm.query, vm::search, Modifier.fillMaxWidth().focusRequester(focus), singleLine = true,
                textStyle = TextStyle(fontFamily = Atkinson, fontSize = 17.sp, color = T.ink), cursorBrush = SolidColor(T.accent),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { keyboard?.hide() }))
        }
        // As the home screen (location off) the field is the only header, so it carries Feedback (SPEC "Feedback").
        if (vm.query.isNotEmpty()) IconBtn(R.drawable.ic_close, "Clear") { vm.search("") }
        else if (onBack == null) FeedbackBtn(a)
        else Spacer(Modifier.width(12.dp))
    }
}

@Composable
private fun Banner(a: Actions) = Row(Modifier.padding(top = 8.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(T.surface)
    .border(1.dp, T.line, RoundedCornerShape(14.dp)).padding(start = 14.dp, end = 4.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
    Text("Turn on location to see what's near you", Modifier.weight(1f), fontSize = 14.sp, lineHeight = 18.sp)
    Box(Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(10.dp)).clickable(onClick = a.enableLocation).padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
        Text("Turn on", color = T.accent, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun ResultRow(s: Stop, onClick: () -> Unit) = Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).clickable(onClick = onClick)
    .padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
    Column(Modifier.weight(1f)) {
        Text(s.name, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
        val what = if (s.kind == "bus") "Stop ${s.code}" else "Station"
        val routes = s.routes.joinToString(", ") { Fmt.badge(it) }
        Text(listOf(what, routes).filter { it.isNotEmpty() }.joinToString(" · "), Modifier.padding(top = 2.dp), color = T.muted, fontSize = 13.sp,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
    s.dist?.let { Text(Fmt.dist(it), Modifier.padding(start = 12.dp), color = T.muted, fontSize = 13.sp, style = tabular()) }
}

// ---------- First launch ----------

@Composable
private fun Ask(vm: AppModel, a: Actions) = Column(Modifier.fillMaxSize().statusBarsPadding().windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom)).padding(horizontal = 24.dp)) {
    Row(Modifier.padding(top = 6.dp, bottom = 6.dp).fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text("Raincity", Modifier.weight(1f), fontSize = 26.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp, maxLines = 1, softWrap = false,
                autoSize = TextAutoSize.StepBased(14.sp, 26.sp, 1.sp)) // shrinks beside the header buttons at large font scales
        Box(Modifier.offset(x = 12.dp)) { FeedbackBtn(a) } // icon lines up with the 24 dp margin, like the text
    }
    Spacer(Modifier.weight(1f))
    LiveGlyph(T.accent, size = 28.dp)
    Spacer(Modifier.height(20.dp))
    Text("Next departures from the stops around you", fontSize = 28.sp, fontWeight = FontWeight.Bold, lineHeight = 34.sp)
    Spacer(Modifier.height(12.dp))
    Text("Raincity uses your location only to find the stops nearest to you.", color = T.muted, fontSize = 17.sp, lineHeight = 24.sp)
    Spacer(Modifier.weight(1.4f))
    Button("Use my location", Modifier.fillMaxWidth(), onClick = a.enableLocation)
    Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(top = 4.dp).clip(RoundedCornerShape(12.dp)).clickable { vm.dismissLocation() },
        contentAlignment = Alignment.Center) { Text("Not now", color = T.ink, fontSize = 17.sp, fontWeight = FontWeight.Medium) }
    Spacer(Modifier.height(16.dp))
}

// ---------- Small pieces ----------

@Composable
private fun Button(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) =
    Box(modifier.heightIn(min = 52.dp).clip(RoundedCornerShape(12.dp)).background(T.ink).clickable(onClick = onClick).padding(horizontal = 24.dp),
        contentAlignment = Alignment.Center) { Text(text, color = T.bg, fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }

@Composable
private fun IconBtn(icon: Int, desc: String, onClick: () -> Unit) =
    Box(Modifier.size(48.dp).clip(CircleShape).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(painterResource(icon), desc, Modifier.size(24.dp), tint = T.ink)
    }

/** A message at the top for 6 s (Android 13+ puts its clipboard preview at the bottom); a tap dismisses it early. */
@Composable
private fun Toast(t: ToastMessage, modifier: Modifier, dismiss: () -> Unit) {
    // The text arrives after the node, so TalkBack hears a live-region change (a node that appears with its text already
    // in is often skipped). 150 ms: Compose sends accessibility changes about every 100 ms.
    var shown by remember(t.id) { mutableStateOf("") }
    LaunchedEffect(t.id) { kotlinx.coroutines.delay(150); shown = t.text; kotlinx.coroutines.delay(6_000); dismiss() }
    Text(shown, modifier.alpha(if (shown.isEmpty()) 0f else 1f).statusBarsPadding().padding(16.dp).widthIn(max = 560.dp)
        .clip(RoundedCornerShape(12.dp)).background(T.ink) // No click node while invisible (a disabled one still takes the tap from the header under it)
        .then(if (shown.isEmpty()) Modifier else Modifier.clickable(onClickLabel = "Dismiss", role = Role.Button, onClick = dismiss)).padding(horizontal = 16.dp, vertical = 12.dp)
        .semantics { liveRegion = LiveRegionMode.Polite }, color = T.bg, fontSize = 15.sp, lineHeight = 20.sp)
}

@Composable
private fun FeedbackBtn(a: Actions) = IconBtn(R.drawable.ic_feedback, "Send feedback", onClick = a.feedback)

/** Current text style with tabular figures, for times. */
@Composable
private fun tabular() = androidx.compose.material3.LocalTextStyle.current.merge(Tabular)

@Composable
fun hairline(): Dp = with(LocalDensity.current) { 1f.toDp() }

@Composable
private fun Hairline(start: Dp) = Box(Modifier.padding(start = start).fillMaxWidth().height(hairline()).background(T.line))
