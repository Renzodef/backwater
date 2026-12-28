import AVFoundation
import Foundation
import MediaPlayer
import BackwaterKit

#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

@MainActor
final class NowPlayingCenter {
    private unowned let player: Player
    private var installed = false
    private var artworkKey: ObjectIdentifier?
    private var artworkItem: MPMediaItemArtwork?

    init(player: Player) {
        self.player = player
    }

    func install() {
        guard !installed else { return }
        installed = true
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in self?.run { $0.resume() } ?? .commandFailed }
        commands.pauseCommand.addTarget { [weak self] _ in self?.run { $0.pause() } ?? .commandFailed }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in self?.run { $0.togglePlayPause() } ?? .commandFailed }
        commands.nextTrackCommand.addTarget { [weak self] _ in self?.run { $0.next() } ?? .commandFailed }
        commands.previousTrackCommand.addTarget { [weak self] _ in self?.run { $0.previous() } ?? .commandFailed }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            return self?.run { $0.seek(to: position) } ?? .commandFailed
        }
        commands.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let mode = (event as? MPChangeShuffleModeCommandEvent)?.shuffleType else { return .commandFailed }
            return self?.run { $0.setShuffled(mode != .off) } ?? .commandFailed
        }
        commands.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let mode = (event as? MPChangeRepeatModeCommandEvent)?.repeatType else { return .commandFailed }
            return self?.run { $0.setRepeat(mode == .one ? .one : mode == .all ? .all : .off) } ?? .commandFailed
        }
        commands.likeCommand.addTarget { [weak self] _ in self?.run { $0.toggleStarOnCurrent() } ?? .commandFailed }
        refreshModes()
    }

    private func run(_ action: @MainActor (Player) -> Void) -> MPRemoteCommandHandlerStatus {
        guard player.current != nil else { return .noActionableNowPlayingItem }
        action(player)
        return .success
    }

    func refreshModes() {
        guard installed else { return }
        let commands = MPRemoteCommandCenter.shared()
        commands.changeShuffleModeCommand.currentShuffleType = player.queue.isShuffled ? .items : .off
        commands.changeRepeatModeCommand.currentRepeatType = switch player.queue.repeatMode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
        if let song = player.currentSong {
            commands.likeCommand.isActive = player.hooks.isStarred(song)
        }
    }

    func refresh() {
        // A model that is only drawn, for a picture or a test, must not change the widget.
        if installed { player.glance.update() }
        guard let info = describe() else {
            clear()
            return
        }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        #if os(macOS)
        center.playbackState = player.isPlaying ? .playing : .paused
        #endif
    }

    func describe() -> [String: Any]? {
        guard let song = player.currentSong else { return nil }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist ?? "",
            MPMediaItemPropertyAlbumTitle: song.album ?? "",
            MPMediaItemPropertyPlaybackDuration: player.clock.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.clock.time,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackQueueCount: player.queue.items.count,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: player.queue.currentIndex ?? 0,
        ]
        if let override = player.nowPlayingOverride.subtitle {
            info[MPMediaItemPropertyArtist] = override
        }
        if let artwork = player.nowPlayingOverride.artwork ?? player.artwork?.image {
            let key = ObjectIdentifier(artwork)
            if artworkKey != key {
                artworkKey = key
                let image = Self.platformImage(artwork)
                artworkItem = MPMediaItemArtwork(boundsSize: CGSize(width: artwork.width, height: artwork.height)) { _ in image }
            }
            info[MPMediaItemPropertyArtwork] = artworkItem
        } else {
            artworkKey = nil
            artworkItem = nil
        }
        return info
    }

    func clear() {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        #if os(macOS)
        center.playbackState = .stopped
        #endif
    }

    static func platformImage(_ image: CGImage) -> PlatformImage {
        #if canImport(UIKit)
        UIImage(cgImage: image)
        #else
        NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        #endif
    }
}

@MainActor
enum AudioSessionBridge {
    private static var tokens: [NSObjectProtocol] = []

    static func install(player: Player) {
        #if os(iOS)
        configurePlayback()
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak player] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            MainActor.assumeIsolated {
                guard let player else { return }
                if type == .began {
                    interrupted = player.intendsToPlay || resumesAfterListening
                    resumesAfterListening = false
                    onListeningInterrupted?()
                    if interrupted { player.pause() }
                } else if type == .ended, interrupted, options?.contains(.shouldResume) == true {
                    interrupted = false
                    player.resumeAfterInterruption()
                }
            }
        })
        tokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak player] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable {
                    resumesAfterListening = false
                    player?.pause()
                }
            }
        })
        #endif
    }

    private static var interrupted = false

    #if os(iOS)
    static func configurePlayback() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
    }

    static func configureListening() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP, .defaultToSpeaker])
        try session.setActive(true)
    }

    /// True while voice search has paused the music and should start it again.
    static var resumesAfterListening = false
    static var onListeningInterrupted: (() -> Void)?

    static func endListening(keepActive: Bool) {
        resumesAfterListening = false
        onListeningInterrupted = nil
        if !keepActive { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        configurePlayback()
    }
    #endif

    #if os(iOS)
    private static var backgroundTime = UIBackgroundTaskIdentifier.invalid
    #endif

    /// Without sound the system stops the app soon after the screen is off. This buys the time to find the server or another song.
    static func holdBackgroundTime() {
        #if os(iOS)
        releaseBackgroundTime()
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "reconnect") {
            MainActor.assumeIsolated { releaseBackgroundTime() }
        }
        #endif
    }

    static func releaseBackgroundTime() {
        #if os(iOS)
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
        #endif
    }

    /// Other apps get the sound back, and the system has no reason left to keep this one awake.
    static func deactivate() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    @discardableResult
    static func activate() -> Bool {
        #if os(iOS)
        (try? AVAudioSession.sharedInstance().setActive(true)) != nil
        #else
        true
        #endif
    }
}
