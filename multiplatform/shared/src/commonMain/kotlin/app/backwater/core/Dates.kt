package app.backwater.core

import kotlin.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/** Servers write dates with nanoseconds, without a zone, or as a number. */
object SubsonicDates {
    private val zone = Regex("([+-]\\d{2}):?(\\d{2})$")
    private const val MILLISECONDS_FROM = 100_000_000_000

    fun parse(text: String): Instant? {
        text.toDoubleOrNull()?.let { number ->
            return if (number > MILLISECONDS_FROM) Instant.fromEpochMilliseconds(number.toLong()) else Instant.fromEpochMilliseconds((number * 1000).toLong())
        }
        val hasZone = text.endsWith("Z") || (text.contains('T') && zone.containsMatchIn(text.substringAfter('T')))
        val value = if (hasZone) text.replace(zone, "$1:$2") else text + "Z"
        return Instant.parseOrNull(value)
    }
}

internal object InstantSerializer : KSerializer<Instant?> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("app.backwater.Instant", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): Instant? = SubsonicDates.parse(decoder.decodeString())

    override fun serialize(encoder: Encoder, value: Instant?) = encoder.encodeString(value?.toString().orEmpty())
}
