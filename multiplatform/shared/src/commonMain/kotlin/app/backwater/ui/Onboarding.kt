package app.backwater.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.backwater.core.SubsonicError
import app.backwater.design.CapsuleButton
import app.backwater.design.Eyebrow
import app.backwater.design.Hairline
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.Space
import app.backwater.design.TextButton
import app.backwater.design.Theme
import app.backwater.design.pressable
import app.backwater.resources.*
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.launch
import org.jetbrains.compose.resources.stringResource

/** Four waves, as on the icon of the app. */
@Composable
fun BrandMark(width: Dp = 56.dp, color: Color = Theme.colors.ink) = Canvas(Modifier.size(width, width * 0.62f)) {
    val path = Path()
    for (line in 0 until 4) {
        val middle = size.height * line / 3
        path.moveTo(0f, middle)
        for (step in 1..40) {
            val part = step / 40f
            path.lineTo(size.width * part, middle + (sin(part * PI * 3 + line * 0.9) * sin(part * PI)).toFloat() * size.height * 0.16f)
        }
    }
    drawPath(path, color, style = Stroke(maxOf(1.5.dp.toPx(), size.width / 28), cap = StrokeCap.Round))
}

@Composable
private fun LineField(title: String, value: String, prompt: String = "", isSecret: Boolean = false, keyboard: KeyboardType = KeyboardType.Text, isLast: Boolean = false, onDone: () -> Unit = {}, onChange: (String) -> Unit) {
    val focus = LocalFocusManager.current
    Column(verticalArrangement = Arrangement.spacedBy(Space.small)) {
        Eyebrow(title)
        Box(Modifier.heightIn(min = 36.dp), Alignment.CenterStart) {
            TextBox(
                value, onChange, Modifier.fillMaxWidth(), prompt, title, Theme.letters.body.copy(fontSize = Theme.letters.subheading.fontSize, lineHeight = Theme.letters.subheading.lineHeight), isSecret, keyboard,
                if (isLast) ImeAction.Go else ImeAction.Next, promptColor = Theme.colors.inkFaint, onAction = { if (isLast) onDone() else focus.moveFocus(FocusDirection.Down) },
            )
        }
        Hairline()
    }
}

@Composable
fun Onboarding() {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    var server by remember { mutableStateOf("") }
    var home by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var showsHome by remember { mutableStateOf(false) }
    var isConnecting by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    val canConnect = (server.isNotBlank() || home.isNotBlank()) && username.isNotBlank() && password.isNotEmpty() && !isConnecting
    fun connect() {
        if (isConnecting) return
        focus.clearFocus()
        isConnecting = true
        failure = null
        scope.launch {
            try {
                model.signIn(server, home, username, password)
            } catch (error: SubsonicError) {
                failure = error.text()
            }
            isConnecting = false
        }
    }
    Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).windowInsetsPadding(WindowInsets.safeDrawing), Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth().padding(horizontal = 28.dp).padding(top = 48.dp, bottom = Space.section), Arrangement.spacedBy(Space.section)) {
            Column(verticalArrangement = Arrangement.spacedBy(Space.standard)) {
                BrandMark()
                Line("Backwater", Theme.letters.display, Theme.colors.ink, Modifier.semantics { heading() })
                Text(stringResource(Res.string.tagline), color = Theme.colors.inkSoft, style = Theme.letters.body)
            }
            Column(verticalArrangement = Arrangement.spacedBy(Space.large)) {
                LineField(stringResource(Res.string.server_address), server, "https://music.example.org", keyboard = KeyboardType.Uri) { server = it }
                if (!showsHome) {
                    Row(Modifier.heightIn(min = 44.dp).pressable { showsHome = true }, Arrangement.spacedBy(Space.small), Alignment.CenterVertically) {
                        Icon(Icons.Plus, null, Modifier.size(16.dp), Theme.colors.accent)
                        Line(stringResource(Res.string.add_home_address), Theme.letters.detail, Theme.colors.accent)
                    }
                }
                AnimatedVisibility(showsHome) {
                    LineField(stringResource(Res.string.home_network_address), home, "192.168.1.20:4533", keyboard = KeyboardType.Uri) { home = it }
                }
                LineField(stringResource(Res.string.username), username) { username = it }
                LineField(stringResource(Res.string.password), password, isSecret = true, isLast = true, onDone = { if (canConnect) connect() }) { password = it }
            }
            Column(verticalArrangement = Arrangement.spacedBy(Space.standard), horizontalAlignment = Alignment.CenterHorizontally) {
                failure?.let {
                    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(Space.small)) {
                        Icon(Icons.Warning, null, Modifier.size(18.dp), Theme.colors.warning)
                        Text(it, color = Theme.colors.warning, style = Theme.letters.detail)
                    }
                }
                CapsuleButton(stringResource(Res.string.connect), Modifier.fillMaxWidth(), isFilled = true, isEnabled = canConnect || isConnecting, isBusy = isConnecting, onClick = ::connect)
                TextButton(stringResource(Res.string.try_demo), color = Theme.colors.inkSoft, style = Theme.letters.detail, isEnabled = !isConnecting) {
                    server = "https://demo.navidrome.org"
                    username = "demo"
                    password = "demo"
                    connect()
                }
            }
            Text(stringResource(Res.string.sign_in_text), color = Theme.colors.inkSoft, style = Theme.letters.footnote, textAlign = TextAlign.Start)
        }
    }
}
