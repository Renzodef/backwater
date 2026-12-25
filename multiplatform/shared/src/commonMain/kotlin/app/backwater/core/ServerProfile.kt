package app.backwater.core

import kotlinx.serialization.Serializable

@Serializable
data class ServerProfile(val remoteUrl: String? = null, val localUrl: String? = null, val username: String = "") {
    /** The home address first, so that playback stays on that network when you are there. */
    val candidates: List<String> get() = listOfNotNull(localUrl, remoteUrl)

    val displayHost: String get() = (remoteUrl ?: localUrl).orEmpty().substringAfter("://").substringBefore('/')
}

/** Something the server has to be told when it can be reached again. */
@Serializable
data class PendingAction(val songId: String, val starred: Boolean? = null, val playedAt: Long? = null)

@Serializable
data class PendingActions(val items: List<PendingAction> = emptyList()) {
    /** Only the last word on a heart counts. Every play does. */
    fun adding(action: PendingAction): PendingActions =
        PendingActions((if (action.starred != null) items.filterNot { it.starred != null && it.songId == action.songId } else items) + action)
}
