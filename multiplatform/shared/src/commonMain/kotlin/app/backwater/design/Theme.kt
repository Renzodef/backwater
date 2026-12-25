package app.backwater.design

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.backwater.app.ThemeChoice
import app.backwater.resources.Res
import app.backwater.resources.source_serif_400
import app.backwater.resources.source_serif_600
import org.jetbrains.compose.resources.Font

/** The colors of the app. There is one accent and no other. */
@Immutable
class Colors(
    val background: Color, val surface: Color, val raised: Color,
    val ink: Color, val inkSoft: Color, val inkFaint: Color,
    val hairline: Color, val accent: Color, val warning: Color, val isDark: Boolean,
) {
    companion object {
        val light = Colors(
            background = Color(0.968f, 0.956f, 0.933f), surface = Color(1f, 0.992f, 0.976f), raised = Color(0.930f, 0.915f, 0.885f),
            ink = Color(0.090f, 0.086f, 0.078f), inkSoft = Color(0.400f, 0.384f, 0.350f), inkFaint = Color(0.610f, 0.590f, 0.550f),
            hairline = Color.Black.copy(alpha = 0.10f), accent = Color(0.063f, 0.431f, 0.384f), warning = Color(0.72f, 0.16f, 0.13f), isDark = false,
        )
        val dark = Colors(
            background = Color(0.055f, 0.053f, 0.050f), surface = Color(0.102f, 0.098f, 0.092f), raised = Color(0.150f, 0.144f, 0.134f),
            ink = Color(0.957f, 0.941f, 0.910f), inkSoft = Color(0.670f, 0.645f, 0.600f), inkFaint = Color(0.440f, 0.420f, 0.385f),
            hairline = Color.White.copy(alpha = 0.10f), accent = Color(0.498f, 0.839f, 0.769f), warning = Color(0.95f, 0.50f, 0.45f), isDark = true,
        )
        /** On the player, which is always dark and has the colors of the cover behind it. */
        val onArtwork = Colors(
            background = Color(0.055f, 0.053f, 0.050f), surface = Color.White.copy(alpha = 0.16f), raised = Color.White.copy(alpha = 0.12f),
            ink = Color.White, inkSoft = Color.White.copy(alpha = 0.7f), inkFaint = Color.White.copy(alpha = 0.55f),
            hairline = Color.White.copy(alpha = 0.12f), accent = dark.accent, warning = dark.warning, isDark = true,
        )
    }
}

object Space {
    val hair = 2.dp
    val tight = 4.dp
    val small = 8.dp
    val medium = 12.dp
    val standard = 16.dp
    val large = 24.dp
    val section = 36.dp
    /** From the edge of the screen. */
    val screen = 20.dp
}

object Radius {
    val artwork = 6.dp
    val hero = 10.dp
    val card = 16.dp
    val dock = 28.dp
}

/** The serif is for what carries the music: titles, names of playlists, lyrics. Everything else uses the letters of the system. */
@Immutable
class Letters(val serif: FontFamily, isPhone: Boolean) {
    private val scale = if (isPhone) 1f else 0.9f

    private fun style(size: Int, line: Int, weight: FontWeight = FontWeight.Normal, family: FontFamily = FontFamily.Default) = TextStyle(
        fontSize = (size * scale).sp, lineHeight = (line * scale).sp, fontWeight = weight, fontFamily = family,
        lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
    )

    val display = style(33, 40, family = serif)
    val title = style(27, 33, family = serif)
    val heading = style(22, 28, family = serif)
    val subheading = style(19, 25, family = serif)
    val body = style(16, 22)
    val detail = style(14, 19)
    val footnote = style(13, 18)
    val caption = style(12, 16)
    val strong = detail.copy(fontWeight = FontWeight.SemiBold)
    val name = detail.copy(fontWeight = FontWeight.Medium)
    val eyebrow = style(12, 16, FontWeight.SemiBold).copy(letterSpacing = 1.4.sp)
    val number = detail.copy(fontFeatureSettings = "tnum")

    fun lyrics(size: Int) = style(size, size * 13 / 10, FontWeight.SemiBold, serif)
}

private val LocalColors = staticCompositionLocalOf { Colors.light }
private val LocalLetters = staticCompositionLocalOf<Letters> { error("No theme") }

object Theme {
    val colors: Colors @Composable get() = LocalColors.current
    val letters: Letters @Composable get() = LocalLetters.current
}

/** Another set of colors for a part of the screen. */
@Composable
fun WithColors(colors: Colors, content: @Composable () -> Unit) = CompositionLocalProvider(LocalColors provides colors, LocalContentColor provides colors.ink) {
    MaterialTheme(colorScheme = remember(colors) { colors.material() }, content = content)
}

@Composable
fun BackwaterTheme(choice: ThemeChoice, isPhone: Boolean, content: @Composable () -> Unit) {
    val isDark = when (choice) {
        ThemeChoice.System -> isSystemInDarkTheme()
        ThemeChoice.Light -> false
        ThemeChoice.Dark -> true
    }
    val serif = FontFamily(Font(Res.font.source_serif_400, FontWeight.Normal), Font(Res.font.source_serif_600, FontWeight.SemiBold))
    val letters = remember(serif, isPhone) { Letters(serif, isPhone) }
    CompositionLocalProvider(LocalLetters provides letters, LocalTextStyle provides letters.body) {
        WithColors(if (isDark) Colors.dark else Colors.light) {
            CompositionLocalProvider(LocalTextStyle provides letters.body, content = content)
        }
    }
}

private fun Colors.material(): ColorScheme {
    val base = if (isDark) darkColorScheme() else lightColorScheme()
    return base.copy(
        primary = accent, onPrimary = background, background = background, onBackground = ink, surface = surface, onSurface = ink,
        onSurfaceVariant = inkSoft, surfaceContainer = surface, surfaceContainerHigh = surface, outline = hairline, outlineVariant = hairline, error = warning,
    )
}
