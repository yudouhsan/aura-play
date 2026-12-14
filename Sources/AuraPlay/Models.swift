import Carbon
import Foundation

/// グローバル Spotlight ランチャー呼び出しホットキーのプリセット
enum LauncherHotkeyPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case optionSpace = "option_space"
    case optionCommandM = "option_cmd_m"
    case controlSpace = "control_space"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionSpace: return "⌥Space"
        case .optionCommandM: return "⌥⌘M"
        case .controlSpace: return "⌃Space"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .optionSpace, .controlSpace: return UInt32(kVK_Space)
        case .optionCommandM: return UInt32(kVK_ANSI_M)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace: return UInt32(optionKey)
        case .optionCommandM: return UInt32(optionKey | cmdKey)
        case .controlSpace: return UInt32(controlKey)
        }
    }
}

/// ランチャー検索結果の種別フィルタ
enum SpotlightSearchFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case songs
    case videos

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "すべて"
        case .songs: return "曲"
        case .videos: return "動画"
        }
    }
}

/// ウィンドウの表示モード（通常フローティングカード / 172x172 ミニアートウィジェット）
enum AuraPlayWindowMode: String, Codable, Sendable {
    case standard
    case miniWidget
}

/// 棚・お気に入りに保存されるトラック／ステーション情報
struct SavedTrack: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    var title: String
    var artist: String
    var album: String
    var url: String
    var artworkURL: String
    var fallbackColorHex: String

    init(
        id: String = UUID().uuidString,
        title: String,
        artist: String,
        album: String = "",
        url: String,
        artworkURL: String = "",
        fallbackColorHex: String = "#5E9EFF"
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.url = url
        self.artworkURL = artworkURL
        self.fallbackColorHex = fallbackColorHex
    }

    /// URLから YouTube 動画ID（11文字等）を抽出するヘルパー
    var youtubeVideoID: String? {
        Self.extractYouTubeID(from: url)
    }

    static func extractYouTubeID(from urlString: String) -> String? {
        guard let components = URLComponents(string: urlString) else { return nil }
        if let v = components.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty {
            return v
        }
        let host = components.host?.lowercased() ?? ""
        let pathParts = components.path.split(separator: "/").map(String.init)
        if host.contains("youtu.be"), let first = pathParts.first, !first.isEmpty {
            return first
        }
        if let idx = pathParts.firstIndex(where: { $0 == "shorts" || $0 == "live" }),
           pathParts.indices.contains(idx + 1) {
            return pathParts[idx + 1]
        }
        return nil
    }

    /// 初期棚プリセット（4列 1:1 アルバムアート棚向け）
    static let defaultPresets: [SavedTrack] = [
        SavedTrack(
            id: "preset-lofi-girl",
            title: "lofi hip hop radio - beats to relax/study to",
            artist: "Lofi Girl",
            album: "Lofi Beats Selection",
            url: "https://www.youtube.com/watch?v=jfKfPfyJRdk",
            artworkURL: "https://i.ytimg.com/vi/jfKfPfyJRdk/maxresdefault.jpg",
            fallbackColorHex: "#F472B6"
        ),
        SavedTrack(
            id: "preset-synthwave",
            title: "synthwave radio - chill synth / retro beats",
            artist: "Lofi Girl",
            album: "Midnight Synthwave",
            url: "https://www.youtube.com/watch?v=4xDzrJKXOOY",
            artworkURL: "https://i.ytimg.com/vi/4xDzrJKXOOY/maxresdefault.jpg",
            fallbackColorHex: "#A855F7"
        ),
        SavedTrack(
            id: "preset-jazz-cafe",
            title: "Coffee Shop Jazz & Bossa Nova Radio",
            artist: "Cafe Music BGM",
            album: "Warm Espresso Sessions",
            url: "https://www.youtube.com/watch?v=Dx5qFachd3A",
            artworkURL: "https://i.ytimg.com/vi/Dx5qFachd3A/maxresdefault.jpg",
            fallbackColorHex: "#F59E0B"
        ),
        SavedTrack(
            id: "preset-yt-music-home",
            title: "YouTube Music ホーム",
            artist: "music.youtube.com",
            album: "アルバム＆ライブラリ検索",
            url: "https://music.youtube.com/",
            artworkURL: "",
            fallbackColorHex: "#38BDF8"
        )
    ]
}

/// WebView の JS ブリッジから受信するリアルタイム再生状態
struct PlayerSnapshot: Equatable, Sendable {
    var playing: Bool = false
    var hasMediaElement: Bool = false
    var currentTime: Double = 0
    var duration: Double = 0
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var artworkURL: String = ""
    var pageURL: String = ""
    var isYouTubeMusic: Bool = false
}

/// Spotlight風クイック検索の候補1件（曲または動画）
struct SearchResultItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String          // videoId
    let title: String
    let artist: String
    let album: String
    let durationText: String
    let isSong: Bool        // true=曲(YT Music), false=動画(YouTube)
    let thumbnailURL: String

    var watchURL: String {
        if isSong {
            return "https://music.youtube.com/watch?v=\(id)"
        } else {
            return "https://www.youtube.com/watch?v=\(id)"
        }
    }
}
