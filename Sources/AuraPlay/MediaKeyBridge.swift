import AppKit
import MediaPlayer

private struct SendableImageBox: @unchecked Sendable {
    let cgImage: CGImage?
    let boundsSize: NSSize

    nonisolated func makeMPArtwork() -> MPMediaItemArtwork {
        let cg = self.cgImage
        let sz = self.boundsSize
        return MPMediaItemArtwork(boundsSize: sz) { requestedSize in
            if let cg {
                return NSImage(cgImage: cg, size: requestedSize)
            }
            return NSImage(size: requestedSize)
        }
    }
}

/// Mac 物理メディアキー・コントロールセンターと AuraPlay の再生状態を双方向連携するブリッジ
@MainActor
final class MediaKeyBridge {
    private var lastReportedTitle: String = ""
    private var lastReportedArtworkImage: NSImage?
    private var cachedMPArtwork: MPMediaItemArtwork?

    init(
        onPlay: @escaping @MainActor @Sendable () -> Void,
        onPause: @escaping @MainActor @Sendable () -> Void,
        onToggle: @escaping @MainActor @Sendable () -> Void,
        onNext: @escaping @MainActor @Sendable () -> Void,
        onPrevious: @escaping @MainActor @Sendable () -> Void,
        onSeek: @escaping @MainActor @Sendable (Double) -> Void
    ) {
        Self.registerRemoteCommands(
            onPlay: onPlay,
            onPause: onPause,
            onToggle: onToggle,
            onNext: onNext,
            onPrevious: onPrevious,
            onSeek: onSeek
        )
    }

    private nonisolated static func registerRemoteCommands(
        onPlay: @escaping @MainActor @Sendable () -> Void,
        onPause: @escaping @MainActor @Sendable () -> Void,
        onToggle: @escaping @MainActor @Sendable () -> Void,
        onNext: @escaping @MainActor @Sendable () -> Void,
        onPrevious: @escaping @MainActor @Sendable () -> Void,
        onSeek: @escaping @MainActor @Sendable (Double) -> Void
    ) {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { _ in
            Task { @MainActor in onPlay() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { _ in
            Task { @MainActor in onPause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in onToggle() }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { _ in
            Task { @MainActor in onNext() }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { _ in
            Task { @MainActor in onPrevious() }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = posEvent.positionTime
            Task { @MainActor in onSeek(target) }
            return .success
        }
    }

    /// コントロールセンター / Now Playing 情報を更新（アルバム名・1:1ジャケット含む）
    func updateNowPlaying(
        title: String,
        artist: String,
        album: String,
        artwork: NSImage?,
        currentTime: Double,
        duration: Double,
        isPlaying: Bool
    ) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title.isEmpty ? "AuraPlay" : title,
            MPMediaItemPropertyArtist: artist.isEmpty ? "YouTube Music" : artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, currentTime),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]

        if !album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if duration > 0 && duration.isFinite {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }

        if let artwork {
            if artwork !== lastReportedArtworkImage || title != lastReportedTitle {
                lastReportedArtworkImage = artwork
                lastReportedTitle = title
                let cg = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil)
                let box = SendableImageBox(cgImage: cg, boundsSize: NSSize(width: 512, height: 512))
                cachedMPArtwork = box.makeMPArtwork()
            }
            if let cachedMPArtwork {
                info[MPMediaItemPropertyArtwork] = cachedMPArtwork
            }
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
