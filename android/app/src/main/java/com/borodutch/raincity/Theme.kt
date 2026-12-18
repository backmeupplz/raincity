package com.borodutch.raincity

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/** SPEC "Colours" tokens. */
class Tokens(val bg: Color, val surface: Color, val ink: Color, val muted: Color, val line: Color, val accent: Color, val dark: Boolean)

val LightTokens = Tokens(Color(0xFFF7F8FA), Color(0xFFFFFFFF), Color(0xFF0E1722), Color(0xFF5B6676), Color(0xFFE3E7ED), Color(0xFF0A7C86), false)
val DarkTokens = Tokens(Color(0xFF0C1016), Color(0xFF151B23), Color(0xFFE9EEF4), Color(0xFF98A3B3), Color(0xFF232B36), Color(0xFF3CC6CF), true)
val LocalTokens = staticCompositionLocalOf { LightTokens }
val T: Tokens @Composable get() = LocalTokens.current

// One variable font file, one entry per weight we use.
@OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)
val Atkinson = FontFamily(listOf(400, 500, 600, 700).map { w ->
    Font(R.font.atkinson_next, FontWeight(w), variationSettings = FontVariation.Settings(FontVariation.weight(w)))
})

/** Times: tabular figures so countdowns don't jiggle. */
val Tabular = TextStyle(fontFeatureSettings = "tnum")

@Composable
fun RaincityTheme(content: @Composable () -> Unit) {
    val t = if (isSystemInDarkTheme()) DarkTokens else LightTokens
    val scheme = (if (t.dark) darkColorScheme() else lightColorScheme()).copy(
        primary = t.ink, onPrimary = t.surface, background = t.bg, onBackground = t.ink, surface = t.surface, onSurface = t.ink,
        surfaceContainerHigh = t.surface, surfaceContainerHighest = t.surface, onSurfaceVariant = t.muted, outline = t.line,
    )
    val base = TextStyle(fontFamily = Atkinson, color = t.ink)
    val type = Typography().run {
        Typography(displayLarge.merge(base), displayMedium.merge(base), displaySmall.merge(base), headlineLarge.merge(base), headlineMedium.merge(base),
            headlineSmall.merge(base), titleLarge.merge(base), titleMedium.merge(base), titleSmall.merge(base), bodyLarge.merge(base).copy(fontSize = 17.sp),
            bodyMedium.merge(base), bodySmall.merge(base), labelLarge.merge(base), labelMedium.merge(base), labelSmall.merge(base))
    }
    CompositionLocalProvider(LocalTokens provides t) { MaterialTheme(scheme, typography = type, content = content) }
}
