package app.backwater.core

import java.text.Normalizer

private val marks = Regex("\\p{Mn}+")

internal actual fun withoutAccents(text: String): String =
    if (text.all { it.code < 0x80 }) text else Normalizer.normalize(text, Normalizer.Form.NFKD).replace(marks, "")
