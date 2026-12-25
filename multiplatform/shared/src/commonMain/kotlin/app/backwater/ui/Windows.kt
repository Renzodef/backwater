package app.backwater.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.backwater.app.CoverDetail
import app.backwater.app.Message
import app.backwater.core.Playlist
import app.backwater.core.Song
import app.backwater.design.Hairline
import app.backwater.design.Icons
import app.backwater.design.Line
import app.backwater.design.Radius
import app.backwater.design.Space
import app.backwater.design.TextButton
import app.backwater.design.Theme
import app.backwater.design.pressable
import app.backwater.resources.*
import org.jetbrains.compose.resources.stringResource

/** A field for text that tells the app when the cursor is in it, so that the space bar writes a space. */
@Composable
fun TextBox(
    value: String, onChange: (String) -> Unit, modifier: Modifier = Modifier, prompt: String = "", label: String = prompt, style: TextStyle = Theme.letters.body,
    isSecret: Boolean = false, keyboard: KeyboardType = KeyboardType.Text, action: ImeAction = ImeAction.Done, capitals: KeyboardCapitalization = KeyboardCapitalization.None,
    selectsAll: Boolean = false, promptColor: Color = Theme.colors.inkSoft, onFocus: (Boolean) -> Unit = {}, onAction: () -> Unit = {},
) {
    val router = LocalRouter.current
    val colors = Theme.colors
    var isFocused by remember { mutableStateOf(false) }
    var field by remember { mutableStateOf(TextFieldValue(value, if (selectsAll) TextRange(0, value.length) else TextRange(value.length))) }
    if (field.text != value) field = TextFieldValue(value, TextRange(value.length))
    DisposableEffect(Unit) {
        onDispose { if (isFocused) router.typing-- }
    }
    BasicTextField(
        field,
        {
            field = it
            if (it.text != value) onChange(it.text)
        },
        modifier.semantics { contentDescription = label }.onFocusChanged {
            if (it.isFocused != isFocused) {
                isFocused = it.isFocused
                router.typing += if (isFocused) 1 else -1
                onFocus(isFocused)
            }
        },
        textStyle = style.copy(color = colors.ink), cursorBrush = SolidColor(colors.accent), singleLine = true,
        visualTransformation = if (isSecret) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(capitals, autoCorrectEnabled = false, keyboardType = if (isSecret) KeyboardType.Password else keyboard, imeAction = action),
        keyboardActions = KeyboardActions { onAction() },
        decorationBox = { content ->
            Box(contentAlignment = Alignment.CenterStart) {
                if (field.text.isEmpty()) Line(prompt, style, promptColor)
                content()
            }
        },
    )
}

@Composable
fun Card(onClose: () -> Unit, content: @Composable () -> Unit) = Dialog(onClose, DialogProperties()) {
    val shape = RoundedCornerShape(Radius.dock)
    Box(Modifier.widthIn(max = 420.dp).fillMaxWidth().background(Theme.colors.surface, shape).border(1.dp, Theme.colors.hairline, shape).padding(Space.large)) { content() }
}

@Composable
private fun Ask(title: String, text: String?, action: String, isDangerous: Boolean, onClose: () -> Unit, onYes: () -> Unit) = Card(onClose) {
    Column {
        Text(title, color = Theme.colors.ink, style = Theme.letters.heading)
        if (text != null) Text(text, Modifier.padding(top = Space.small), Theme.colors.inkSoft, style = Theme.letters.detail)
        Buttons(action, isDangerous, true, onClose, onYes)
    }
}

@Composable
private fun Buttons(action: String, isDangerous: Boolean, isEnabled: Boolean, onClose: () -> Unit, onYes: () -> Unit) =
    Row(Modifier.fillMaxWidth().padding(top = Space.standard), Arrangement.spacedBy(Space.large, Alignment.End)) {
        TextButton(stringResource(Res.string.cancel), color = Theme.colors.inkSoft, onClick = onClose)
        TextButton(action, color = if (isDangerous) Theme.colors.warning else Theme.colors.accent, isEnabled = isEnabled) {
            onClose()
            onYes()
        }
    }

@Composable
private fun Naming(title: String, action: String, first: String, text: String?, onClose: () -> Unit, onName: (String) -> Unit) = Card(onClose) {
    var name by remember { mutableStateOf(first) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    fun finish() {
        if (name.isBlank()) return
        onClose()
        onName(name.trim())
    }
    Column {
        Text(title, color = Theme.colors.ink, style = Theme.letters.heading)
        if (text != null) Text(text, Modifier.padding(top = Space.small), Theme.colors.inkSoft, style = Theme.letters.detail)
        TextBox(
            name, { name = it }, Modifier.fillMaxWidth().padding(top = Space.large, bottom = Space.small).focusRequester(focus),
            stringResource(Res.string.name), capitals = KeyboardCapitalization.Sentences, selectsAll = true, onAction = ::finish,
        )
        Hairline()
        Buttons(action, false, name.isNotBlank(), onClose) { onName(name.trim()) }
    }
}

@Composable
fun QuestionWindow() {
    val model = LocalModel.current
    val router = LocalRouter.current
    val library = model.library
    val close = { router.question = null }
    when (val question = router.question) {
        null -> Unit
        is Question.NewPlaylist -> Naming(
            stringResource(Res.string.new_playlist), stringResource(Res.string.create), "",
            if (question.songs.isEmpty()) null else count(Res.plurals.songs_will_be_added, question.songs.size), close,
        ) { name -> model.with { library.createPlaylist(name, question.songs) } }
        is Question.Rename -> Naming(stringResource(Res.string.rename_playlist), stringResource(Res.string.save), question.playlist.name, null, close) { name ->
            model.with { library.rename(question.playlist, name) }
        }
        is Question.Delete -> Ask(stringResource(Res.string.delete_playlist_question), stringResource(Res.string.delete_playlist_text), stringResource(Res.string.delete), true, close) {
            router.pages.removeAll { it is Page.OfPlaylist && it.playlist.id == question.playlist.id }
            model.with { library.delete(question.playlist) }
        }
        is Question.AddTo -> PlaylistPicker(question.songs, close)
        Question.DownloadFavorites -> Ask(
            stringResource(Res.string.download_favorites_question), stringResource(Res.string.download_favorites_text, library.starred.size), stringResource(Res.string.download), false, close,
        ) { model.setDownloadsFavorites(true) }
        Question.RemoveDownloads -> Ask(
            stringResource(Res.string.remove_downloads_question), stringResource(Res.string.music_stays), stringResource(Res.string.remove_all_downloads), true, close, model::removeAllDownloads,
        )
        Question.SignOut -> Ask(stringResource(Res.string.sign_out_question), stringResource(Res.string.sign_out_text), stringResource(Res.string.sign_out), true, close) {
            router.reset()
            model.with { model.signOut() }
        }
    }
}

@Composable
private fun PlaylistPicker(songs: List<Song>, onClose: () -> Unit) = Card(onClose) {
    val model = LocalModel.current
    val router = LocalRouter.current
    Column(Modifier.heightIn(max = 520.dp)) {
        Text(stringResource(Res.string.add_to_playlist), color = Theme.colors.ink, style = Theme.letters.heading)
        Spacer(Modifier.height(Space.small))
        LazyColumn {
            item {
                Row(Modifier.fillMaxWidth().pressable(0.99f) { router.question = Question.NewPlaylist(songs) }.padding(vertical = Space.small), Arrangement.spacedBy(Space.medium), Alignment.CenterVertically) {
                    Box(Modifier.size(48.dp).background(Theme.colors.raised, RoundedCornerShape(12.dp)), Alignment.Center) { Icon(Icons.Plus, null, Modifier.size(20.dp), Theme.colors.accent) }
                    Line(stringResource(Res.string.new_playlist), Theme.letters.body, Theme.colors.accent)
                }
            }
            items(model.library.playlists, { it.id }) { playlist: Playlist ->
                Row(
                    Modifier.fillMaxWidth().pressable(0.99f) {
                        onClose()
                        model.with { if (model.library.add(songs, playlist)) model.library.message = Message(Message.Kind.AddedToPlaylist, playlist.name) }
                    }.padding(vertical = Space.small),
                    Arrangement.spacedBy(Space.medium), Alignment.CenterVertically,
                ) {
                    Artwork(playlist.coverArt, CoverDetail.Thumbnail, Modifier.size(48.dp), 12.dp)
                    Column {
                        Line(playlist.name, Theme.letters.body, Theme.colors.ink)
                        Line(count(Res.plurals.songs, playlist.songCount ?: 0), Theme.letters.detail, Theme.colors.inkSoft)
                    }
                }
            }
        }
    }
}
