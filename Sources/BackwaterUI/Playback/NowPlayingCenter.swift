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
        guard let song = player.currentSong else {
            clear()
            return
        }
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
        if let override = player.nowPlayingSubtitleOverride {
            info[MPMediaItemPropertyArtist] = override
        }
        if let artwork = player.artwork {
            let key = ObjectIdentifier(artwork.image)
            if artworkKey != key {
                artworkKey = key
                let image = Self.platformImage(artwork.image)
                artworkItem = MPMediaItemArtwork(boundsSize: CGSize(width: artwork.image.width, height: artwork.image.height)) { _ in image }
            }
            info[MPMediaItemPropertyArtwork] = artworkItem
        } else {
            artworkKey = nil
            artworkItem = nil
        }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        #if os(macOS)
        center.playbackState = player.isPlaying ? .playing : .paused
        #endif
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
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak player] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            MainActor.assumeIsolated {
                guard let player else { return }
                if type == .began {
                    interrupted = player.intendsToPlay
                    if interrupted { player.pause() }
                } else if type == .ended, interrupted, options?.contains(.shouldResume) == true {
                    interrupted = false
                    player.resume()
                }
            }
        })
        tokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak player] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                if reason == .oldDeviceUnavailable { player?.pause() }
            }
        })
        #endif
    }

    private static var interrupted = false

    static func activate() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
}
