package app.backwater.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.drawText
import androidx.compose.ui.unit.dp
import app.backwater.app.AppModel
import app.backwater.app.CoverLimit
import app.backwater.app.LyricsSize
import app.backwater.app.ThemeChoice
import app.backwater.audio.Equalizer
import app.backwater.core.StreamQuality
import app.backwater.core.SubsonicError
import app.backwater.design.Eyebrow
import app.backwater.design.Hairline
import app.backwater.design.IconButton
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.Motion
import app.backwater.design.Radius
import app.backwater.design.Space
import app.backwater.design.Spinner
import app.backwater.design.TextButton
import app.backwater.design.Theme
import app.backwater.design.pressable
import app.backwater.design.softShadow
import app.backwater.resources.*
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.jetbrains.compose.resources.StringResource
import org.jetbrains.compose.resources.stringResource

/** The whole screen on a phone, a card in the middle of a larger window. */
@Composable
fun Settings() {
    val router = LocalRouter.current
    val isCompact = LocalCompact.current
    val colors = Theme.colors
    // While it closes there is still something to show.
    var last by remember { mutableStateOf(router.settings.toList()) }
    if (router.settings.isNotEmpty()) last = router.settings.toList()
    val silent = remember { MutableInteractionSource() }
    Box(Modifier.fillMaxSize().background(if (isCompact) colors.background else androidx.compose.ui.graphics.Color.Black.copy(alpha = 0.32f)).clickable(silent, null) { if (!isCompact) router.settings.clear() }, Alignment.Center) {
        val shape = RoundedCornerShape(if (isCompact) 0.dp else Radius.dock)
        Box(
            (if (isCompact) Modifier.fillMaxSize() else Modifier.padding(Space.large).widthIn(max = 560.dp).heightIn(max = 760.dp).fillMaxSize().softShadow(shape).border(1.dp, colors.hairline, shape))
                .clip(shape).background(colors.background).clickable(silent, null) {},
        ) {
            AnimatedContent(last, transitionSpec = {
                val isDeeper = targetState.size > initialState.size
                val side = if (isDeeper) 1 else -1
                (fadeIn(tween(220)) + slideInHorizontally(tween(260)) { it / 6 * side }) togetherWith (fadeOut(tween(160)) + slideOutHorizontally(tween(260)) { -it / 6 * side }) using SizeTransform(false)
            }) { pages -> pages.lastOrNull()?.let { PageOfSettings(it, pages.size > 1) } }
        }
    }
}

@Composable
private fun PageOfSettings(page: SettingsPage, hasBack: Boolean) {
    val router = LocalRouter.current
    val title = when (page) {
        SettingsPage.Main -> Res.string.settings
        SettingsPage.Server -> Res.string.server
        SettingsPage.Account -> Res.string.address_and_password
        SettingsPage.Quality -> Res.string.audio_quality
        SettingsPage.Equalizer -> Res.string.equalizer
        SettingsPage.Downloads -> Res.string.downloads
        SettingsPage.Storage -> Res.string.covers_and_data
        SettingsPage.Licenses -> Res.string.licenses
    }
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(Modifier.fillMaxWidth().padding(start = Space.small, end = Space.screen, top = Space.small).height(48.dp), verticalAlignment = Alignment.CenterVertically) {
            if (hasBack) IconButton(Icons.ChevronLeft, stringResource(Res.string.back), color = Theme.colors.ink) { router.back() } else Spacer(Modifier.size(Space.medium))
            Line(stringResource(title), Theme.letters.heading, Theme.colors.ink, Modifier.weight(1f).semantics { heading() })
            TextButton(stringResource(Res.string.done)) { router.settings.clear() }
        }
        val content = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = Space.screen, vertical = Space.standard)
        Column(content, Arrangement.spacedBy(Space.large)) {
            when (page) {
                SettingsPage.Main -> MainSettings()
                SettingsPage.Server -> ServerSettings()
                SettingsPage.Account -> AccountSettings()
                SettingsPage.Quality -> QualitySettings()
                SettingsPage.Equalizer -> EqualizerSettings()
                SettingsPage.Downloads -> DownloadSettings()
                SettingsPage.Storage -> StorageSettings()
                SettingsPage.Licenses -> LicenseText()
            }
        }
    }
}

// Building blocks

/** Rows that belong together, in one card. */
@Composable
private fun Group(title: String? = null, note: String? = null, warning: String? = null, rows: List<@Composable () -> Unit>) = Column {
    if (title != null) Eyebrow(title, Modifier.padding(start = Space.standard, bottom = Space.small).semantics { heading() })
    Column(Modifier.fillMaxWidth().background(Theme.colors.raised.copy(alpha = if (Theme.colors.isDark) 1f else 0.6f), RoundedCornerShape(Radius.card)).padding(horizontal = Space.standard)) {
        rows.forEachIndexed { index, row ->
            if (index > 0) Hairline()
            row()
        }
    }
    if (warning != null) Text(warning, Modifier.padding(start = Space.standard, end = Space.standard, top = Space.small), Theme.colors.warning, style = Theme.letters.footnote)
    if (note != null) Text(note, Modifier.padding(start = Space.standard, end = Space.standard, top = Space.small), Theme.colors.inkSoft, style = Theme.letters.footnote)
}

@Composable
private fun Setting(title: String, detail: String? = null, modifier: Modifier = Modifier, color: androidx.compose.ui.graphics.Color = Theme.colors.ink, end: @Composable () -> Unit = {}) =
    Row(modifier.fillMaxWidth().heightIn(min = 52.dp).padding(vertical = Space.small), Arrangement.spacedBy(Space.medium), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Line(title, Theme.letters.body, color, maxLines = 2)
            if (detail != null) Line(detail, Theme.letters.detail, Theme.colors.inkSoft, maxLines = 2)
        }
        end()
    }

@Composable
private fun Value(text: String) = Line(text, Theme.letters.body, Theme.colors.inkSoft, Modifier.widthIn(max = 200.dp))

@Composable
private fun LinkSetting(title: String, value: String? = null, detail: String? = null, onClick: () -> Unit) = Setting(title, detail, Modifier.pressable(0.99f, onClick = onClick)) {
    if (value != null) Value(value)
    Icon(Icons.ChevronRight, null, Modifier.size(16.dp), Theme.colors.inkFaint)
}

@Composable
private fun SwitchSetting(title: String, isOn: Boolean, detail: String? = null, onChange: (Boolean) -> Unit) = Setting(title, detail, Modifier.toggleable(isOn, remember { MutableInteractionSource() }, null, role = Role.Switch, onValueChange = onChange)) {
    val colors = Theme.colors
    val place by animateFloatAsState(if (isOn) 1f else 0f, Motion.quick())
    Box(Modifier.size(46.dp, 28.dp).background(androidx.compose.ui.graphics.lerp(colors.inkFaint.copy(alpha = 0.45f), colors.accent, place), CircleShape), Alignment.CenterStart) {
        Box(Modifier.offset(x = (3 + 18 * place).dp).size(22.dp).background(if (colors.isDark && isOn) colors.background else androidx.compose.ui.graphics.Color.White, CircleShape))
    }
}

@Composable
private fun <Choice> ChoiceSetting(title: String, choices: List<Choice>, chosen: Choice, name: @Composable (Choice) -> String, onChange: (Choice) -> Unit) {
    val menu = rememberMenu()
    Setting(title, modifier = Modifier.pressable(0.99f) { menu.open() }) {
        WithMenu(menu, { for (choice in choices) MenuItem(name(choice), isOn = choice == chosen) { onChange(choice) } }) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Value(name(chosen))
                Icon(Icons.ChevronDown, null, Modifier.size(14.dp), Theme.colors.inkFaint)
            }
        }
    }
}

@Composable
private fun ActionSetting(title: String, isBusy: Boolean = false, isEnabled: Boolean = true, isDangerous: Boolean = false, end: @Composable () -> Unit = {}, onClick: () -> Unit) =
    Setting(title, modifier = Modifier.alpha(if (isEnabled) 1f else 0.4f).pressable(0.99f, isEnabled && !isBusy, onClick = onClick), color = if (isDangerous) Theme.colors.warning else Theme.colors.accent) {
        if (isBusy) Spinner() else end()
    }

// Pages

private val AppModel.host: String get() = (activeUrl ?: profile?.remoteUrl ?: profile?.localUrl).orEmpty().substringAfter("://").substringBefore('/')

private val AppModel.connection: StringResource
    get() = when {
        preferences.isOffline -> Res.string.offline_mode
        isSignInRefused -> Res.string.sign_in_refused
        !isReachable -> Res.string.unreachable
        isUsingHomeAddress -> Res.string.home_network
        else -> Res.string.remote
    }

@Composable
private fun MainSettings() {
    val model = LocalModel.current
    val router = LocalRouter.current
    val preferences = model.preferences
    Group(
        stringResource(Res.string.server),
        warning = when {
            model.isSignInRefused -> stringResource(Res.string.password_not_accepted)
            model.hasSyncFailed && !preferences.isOffline -> stringResource(Res.string.sync_failed)
            else -> null
        },
        rows = listOf(
            { LinkSetting(model.host, detail = "${model.profile?.username.orEmpty()}, ${stringResource(model.connection)}") { router.settings += SettingsPage.Server } },
            {
                ActionSetting(stringResource(Res.string.sync_now), model.isSyncing, !preferences.isOffline, end = {
                    val now by produceState(0) { while (true) { delay(20_000); value++ } }
                    preferences.lastSync?.let { androidx.compose.runtime.key(now) { Value(ago(it)) } }
                }) { model.with { model.syncNow() } }
            },
            { SwitchSetting(stringResource(Res.string.offline_mode), preferences.isOffline) { value -> model.change { it.copy(isOffline = value) } } },
        ),
    )
    Group(
        stringResource(Res.string.listening), stringResource(Res.string.even_volume_text),
        rows = listOf(
            {
                val original = stringResource(Res.string.original)
                if (preferences.serverConverts) LinkSetting(stringResource(Res.string.audio_quality), stringResource(preferences.wifiQuality.title)) { router.settings += SettingsPage.Quality }
                else Setting(stringResource(Res.string.audio_quality), stringResource(Res.string.server_does_not_convert)) { Value(original) }
            },
            { LinkSetting(stringResource(Res.string.equalizer), stringResource(preferences.equalizer.preset.title)) { router.settings += SettingsPage.Equalizer } },
            { SwitchSetting(stringResource(Res.string.even_volume), preferences.hasEvenVolume) { value -> model.change { it.copy(hasEvenVolume = value) } } },
        ),
    )
    Group(
        stringResource(Res.string.appearance), stringResource(Res.string.popular_songs_text),
        rows = listOf(
            { ChoiceSetting(stringResource(Res.string.theme), ThemeChoice.entries, preferences.theme, { stringResource(it.title) }) { value -> model.change { it.copy(theme = value) } } },
            { ChoiceSetting(stringResource(Res.string.size_of_the_lyrics), LyricsSize.entries, preferences.lyricsSize, { stringResource(it.title) }) { value -> model.change { it.copy(lyricsSize = value) } } },
            { SwitchSetting(stringResource(Res.string.popular_songs), preferences.showsPopularSongs) { value -> model.change { it.copy(showsPopularSongs = value) } } },
        ),
    )
    Group(
        stringResource(Res.string.on_this_device),
        rows = listOf(
            { LinkSetting(stringResource(Res.string.downloads), bytes(model.downloads.index.totalBytes)) { router.settings += SettingsPage.Downloads } },
            {
                val size by produceState<Long?>(null) { value = model.covers.size() + model.library.size() }
                LinkSetting(stringResource(Res.string.covers_and_data), size?.let { bytes(it) }) { router.settings += SettingsPage.Storage }
            },
        ),
    )
    Column(Modifier.fillMaxWidth().padding(bottom = Space.large), horizontalAlignment = Alignment.CenterHorizontally) {
        val style = Theme.letters.footnote
        Line("Backwater ${model.platform.version}", style, Theme.colors.inkSoft)
        TextButton(stringResource(Res.string.open_source), style = style) { model.platform.openLink(AppModel.HOME_PAGE) }
        TextButton(stringResource(Res.string.licenses), style = style) { router.settings += SettingsPage.Licenses }
        Line(stringResource(Res.string.not_affiliated), style, Theme.colors.inkSoft)
    }
}

@Composable
private fun ServerSettings() {
    val model = LocalModel.current
    val router = LocalRouter.current
    val info = model.serverInfo
    Group(rows = listOfNotNull(
        { Setting(stringResource(Res.string.address)) { Value(model.host) } },
        { Setting(stringResource(Res.string.user)) { Value(model.profile?.username.orEmpty()) } },
        { Setting(stringResource(Res.string.connection)) { Value(stringResource(model.connection)) } },
        if (info == null) null else ({ Setting(stringResource(Res.string.server_version)) { Value(listOfNotNull(info.type?.replaceFirstChar { it.uppercase() }, info.serverVersion).joinToString(" ")) } }),
        { LinkSetting(stringResource(Res.string.address_and_password)) { router.settings += SettingsPage.Account } },
    ))
    val hasHistory = model.library.hasPlayHistory
    Group(note = stringResource(if (hasHistory) Res.string.play_history_text else Res.string.play_history_missing), rows = listOf {
        if (hasHistory) SwitchSetting(stringResource(Res.string.play_history), model.preferences.reportsPlays) { value -> model.change { it.copy(reportsPlays = value) } }
        else Setting(stringResource(Res.string.play_history)) { Value(stringResource(Res.string.not_available)) }
    })
    Group(rows = listOf { ActionSetting(stringResource(Res.string.sign_out), isDangerous = true) { router.question = Question.SignOut } })
}

@Composable
private fun FieldSetting(title: String, value: String, prompt: String = "", isSecret: Boolean = false, keyboard: KeyboardType = KeyboardType.Text, onChange: (String) -> Unit) = Column(Modifier.padding(vertical = Space.small)) {
    Line(title, Theme.letters.footnote, Theme.colors.inkSoft)
    TextBox(value, onChange, Modifier.fillMaxWidth().padding(vertical = Space.tight), prompt, title, isSecret = isSecret, keyboard = keyboard, promptColor = Theme.colors.inkFaint)
}

@Composable
private fun AccountSettings() {
    val model = LocalModel.current
    val router = LocalRouter.current
    val scope = rememberCoroutineScope()
    val profile = model.profile
    var remote by remember { mutableStateOf(profile?.remoteUrl.orEmpty()) }
    var home by remember { mutableStateOf(profile?.localUrl.orEmpty()) }
    var password by remember { mutableStateOf("") }
    var isSaving by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    val hasChanges = remote != profile?.remoteUrl.orEmpty() || home != profile?.localUrl.orEmpty() || password.isNotEmpty()
    Group(stringResource(Res.string.address), rows = listOf(
        { FieldSetting(stringResource(Res.string.server_address), remote, "https://music.example.org", keyboard = KeyboardType.Uri) { remote = it } },
        { FieldSetting(stringResource(Res.string.home_network_address), home, "192.168.1.20:4533", keyboard = KeyboardType.Uri) { home = it } },
    ))
    Group(stringResource(Res.string.sign_in), stringResource(Res.string.account_text), failure, listOf(
        { Setting(stringResource(Res.string.user)) { Value(profile?.username.orEmpty()) } },
        { FieldSetting(stringResource(Res.string.new_password), password, isSecret = true) { password = it } },
    ))
    Group(rows = listOf {
        ActionSetting(stringResource(Res.string.save), isSaving, hasChanges && (remote.isNotBlank() || home.isNotBlank())) {
            isSaving = true
            failure = null
            scope.launch {
                try {
                    model.updateAccount(remote, home, password)
                    router.back()
                } catch (error: SubsonicError) {
                    failure = error.text()
                }
                isSaving = false
            }
        }
    })
}

@Composable
private fun QualitySettings() {
    val model = LocalModel.current
    val preferences = model.preferences
    val name = @Composable { quality: StreamQuality -> stringResource(quality.title) }
    Group(note = stringResource(Res.string.quality_text), rows = listOfNotNull(
        { ChoiceSetting(stringResource(if (model.platform.isPhone) Res.string.on_wifi else Res.string.audio_quality), StreamQuality.entries, preferences.wifiQuality, name) { value -> model.change { it.copy(wifiQuality = value) } } },
        if (!model.platform.isPhone) null else ({ ChoiceSetting(stringResource(Res.string.on_mobile_data), StreamQuality.entries, preferences.mobileQuality, name) { value -> model.change { it.copy(mobileQuality = value) } } }),
    ))
}

@Composable
private fun DownloadSettings() {
    val model = LocalModel.current
    val router = LocalRouter.current
    val preferences = model.preferences
    val downloads = model.downloads
    if (preferences.serverConverts) Group(rows = listOf {
        ChoiceSetting(stringResource(Res.string.audio_quality), StreamQuality.entries, preferences.downloadQuality, { stringResource(it.title) }) { value -> model.change { it.copy(downloadQuality = value) } }
    })
    Group(note = stringResource(Res.string.download_favorites_note), rows = listOfNotNull(
        { SwitchSetting(stringResource(Res.string.download_favorites), preferences.downloadsFavorites) { if (it) router.question = Question.DownloadFavorites else model.setDownloadsFavorites(false) } },
        if (!model.platform.isPhone) null else ({ SwitchSetting(stringResource(Res.string.download_on_mobile_data), preferences.downloadsOnMobile) { value -> model.change { it.copy(downloadsOnMobile = value) } } }),
    ))
    Group(rows = listOf(
        { Setting(stringResource(Res.string.on_this_device)) { Value(bytes(downloads.index.totalBytes)) } },
        {
            val hasAny = downloads.lists.songs.isNotEmpty() || downloads.progress.isNotEmpty() || downloads.failed.isNotEmpty()
            ActionSetting(stringResource(Res.string.remove_all_downloads), isEnabled = hasAny, isDangerous = true) { router.question = Question.RemoveDownloads }
        },
    ))
}

/** What is kept from the server to be quick. All of it comes back by itself. */
@Composable
private fun StorageSettings() {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    var covers by remember { mutableStateOf<Long?>(null) }
    var library by remember { mutableStateOf<Long?>(null) }
    var isBusy by remember { mutableStateOf(false) }
    suspend fun measure() {
        covers = model.covers.size()
        library = model.library.size()
    }
    LaunchedEffect(Unit) { measure() }
    fun run(action: suspend () -> Unit) {
        isBusy = true
        scope.launch {
            action()
            measure()
            isBusy = false
        }
    }
    Group(note = stringResource(Res.string.cover_limit_text), rows = listOf(
        { Setting(stringResource(Res.string.covers)) { Value(covers?.let { bytes(it) }.orEmpty()) } },
        {
            val none = stringResource(Res.string.no_limit)
            ChoiceSetting(stringResource(Res.string.limit), CoverLimit.entries, model.preferences.coverLimit, { limit -> limit.bytes?.let { bytes(it) } ?: none }) { value -> model.change { it.copy(coverLimit = value) } }
        },
        { ActionSetting(stringResource(Res.string.refresh_covers), isEnabled = !isBusy && !model.isOffline) { run { model.covers.clear() } } },
    ))
    Group(note = stringResource(Res.string.sync_text), rows = listOf(
        { Setting(stringResource(Res.string.saved_library_data)) { Value(library?.let { bytes(it) }.orEmpty()) } },
        { ActionSetting(stringResource(Res.string.clear_library_data), isEnabled = !isBusy) { run { model.clearLibraryData() } } },
    ))
}

@Composable
private fun LicenseText() {
    val text by produceState("") { value = listOf("files/notices.txt", "files/OFL.txt").map { Res.readBytes(it).decodeToString().trim() }.joinToString("\n\n\n") }
    Text(text, color = Theme.colors.inkSoft, style = Theme.letters.footnote)
}

// Equalizer

@Composable
private fun ColumnScope.EqualizerSettings() {
    val model = LocalModel.current
    val equalizer = model.preferences.equalizer
    EqualizerBands(equalizer.gains, Modifier.fillMaxWidth().height(260.dp)) { band, gain -> model.setEqualizer(model.preferences.equalizer.withGain(band, gain)) }
    val presets = Equalizer.Preset.entries.filter { it != Equalizer.Preset.Custom || equalizer.preset == it || equalizer.custom.any { gain -> abs(gain) >= 0.05 } }
    Group(note = stringResource(Res.string.equalizer_text), rows = presets.map { preset ->
        {
            Setting(stringResource(preset.title), modifier = Modifier.pressable(0.99f, role = Role.RadioButton) { model.setEqualizer(equalizer.copy(preset = preset)) }) {
                if (preset == equalizer.preset) Icon(Icons.Check, null, Modifier.size(18.dp), Theme.colors.accent)
            }
        }
    })
}

/** Ten bands on one line that is pulled up and down. */
@Composable
private fun EqualizerBands(gains: List<Double>, modifier: Modifier, onChange: (band: Int, gain: Double) -> Unit) {
    val colors = Theme.colors
    val touch = LocalHapticFeedback.current
    val current by rememberUpdatedState(gains)
    val change by rememberUpdatedState(onChange)
    var held by remember { mutableStateOf<Int?>(null) }
    val shown = gains.map { animateFloatAsState(it.toFloat(), Motion.quick()).value }
    val measurer = rememberTextMeasurer()
    val small = Theme.letters.caption.copy(fontFeatureSettings = "tnum")
    val value = held?.let { decibels(gains[it]) }
    Box(modifier) {
        Canvas(
            Modifier.fillMaxSize().pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    val band = (down.position.x / size.width * Equalizer.BANDS).toInt().coerceIn(0, Equalizer.BANDS - 1)
                    val range = size.height - 2 * LABEL.toPx() - KNOB.toPx()
                    val start = current[band]
                    held = band
                    down.consume()
                    while (true) {
                        val event = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        val moved = (down.position.y - event.position.y) / range * 2 * Equalizer.LIMIT
                        // Half steps are enough for the ear, and zero is easy to find again.
                        val gain = ((start + moved) * 2).roundToInt() / 2.0
                        if (event.changedToUp()) {
                            event.consume()
                            break
                        }
                        if (abs(event.position.y - down.position.y) > 3 && gain.coerceIn(-Equalizer.LIMIT, Equalizer.LIMIT) != current[band]) {
                            if (abs(gain) < 0.05) touch.performHapticFeedback(HapticFeedbackType.SegmentTick)
                            change(band, gain)
                        }
                        event.consume()
                    }
                    held = null
                }
            },
        ) {
            val label = LABEL.toPx()
            val knob = KNOB.toPx()
            val plot = size.height - 2 * label
            val middle = label + plot / 2
            val step = size.width / gains.size
            val points = shown.mapIndexed { band, gain -> Offset(step * (band + 0.5f), middle - gain / Equalizer.LIMIT.toFloat() * (plot - knob) / 2) }
            val bar = 4.dp.toPx()
            for (point in points) drawRoundRect(colors.raised, Offset(point.x - bar / 2, label), Size(bar, plot), CornerRadius(bar / 2))
            drawRect(colors.hairline, Offset(0f, middle), Size(size.width, 1.dp.toPx()))
            val curve = Path().apply {
                moveTo(points.first().x, points.first().y)
                for ((from, to) in points.zipWithNext()) {
                    val half = (to.x - from.x) / 2
                    cubicTo(from.x + half, from.y, to.x - half, to.y, to.x, to.y)
                }
            }
            drawPath(curve, colors.accent, style = Stroke(2.5.dp.toPx(), cap = StrokeCap.Round))
            points.forEachIndexed { band, point ->
                val radius = knob / 2 * if (held == band) 1.35f else 1f
                drawCircle(colors.surface, radius, point)
                drawCircle(colors.accent, radius - 1.25.dp.toPx(), point, style = Stroke(2.5.dp.toPx()))
                val name = measurer.measure(bandName(band), small)
                drawText(name, if (held == band) colors.ink else colors.inkSoft, Offset(point.x - name.size.width / 2, size.height - label / 2 - name.size.height / 2 + 2.dp.toPx()))
            }
            val band = held
            if (band != null && value != null) {
                val text = measurer.measure(value, small)
                drawText(text, colors.ink, Offset((points[band].x - text.size.width / 2).coerceIn(0f, size.width - text.size.width), 0f))
            }
        }
        // For those who do not see the line, each band is a control of its own.
        Row(Modifier.fillMaxSize()) {
            gains.forEachIndexed { band, gain ->
                val text = decibels(gain)
                Box(Modifier.weight(1f).fillMaxSize().semantics {
                    contentDescription = "${bandName(band)} Hz"
                    stateDescription = text
                    progressBarRangeInfo = ProgressBarRangeInfo(gain.toFloat(), -Equalizer.LIMIT.toFloat()..Equalizer.LIMIT.toFloat(), 47)
                    setProgress { to -> onChange(band, to.toDouble()); true }
                })
            }
        }
    }
}

private val LABEL = 24.dp
private val KNOB = 18.dp

private fun bandName(band: Int): String = Equalizer.frequencies[band].let { if (it < 1000) "${it.roundToInt()}" else "${(it / 1000).roundToInt()}K" }
