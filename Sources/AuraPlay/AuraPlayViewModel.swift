import AppKit
import Combine
import SwiftUI

/// AuraPlay の全体状態・再生情報・ゼロ容量ライブ検索・お気に入り棚を管理するメイン ViewModel
@MainActor
final class AuraPlayViewModel: ObservableObject {
    // 再生状態
    @Published var isPlaying: Bool = false
    @Published var hasMediaElement: Bool = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0

    // トラック＆アルバムメタデータ
    @Published var currentTitle: String = "YouTube Music ライブラリ"
    @Published var currentArtist: String = "AuraPlay Ready"
    @Published var currentAlbum: String = "Liquid Glass Edition"
    @Published var currentURL: String = ""
    @Published var currentArtworkURL: String = ""
    @Published var isYouTubeMusic: Bool = true

    // 1:1 アートワーク＆アンビエント抽出色
    @Published var artworkImage: NSImage
    @Published var primaryGlow: Color = Color(nsColor: NSColor(hex: "#E06D94"))
    @Published var secondaryGlow: Color = Color(nsColor: NSColor(hex: "#38BDF8"))
    @Published var primaryGlowNS: NSColor = NSColor(hex: "#E06D94")
    @Published var secondaryGlowNS: NSColor = NSColor(hex: "#38BDF8")

    // 棚カード・履歴カード用 メモリ内サムネイルキャッシュ（ディスク書き出しなし）
    @Published var shelfThumbnails: [String: NSImage] = [:]

    // 52本波形プロファイル
    @Published var waveformBars: [Double] = AuraPlayViewModel.generateWaveform(seed: "auraplay-init")
    @Published var animationPhase: Double = 0

    // 操作・UI状態
    @Published var volume: Double {
        didSet {
            UserDefaults.standard.set(volume, forKey: Keys.volume)
            webController?.setVolume(volume)
        }
    }

    @Published var browserZoom: Double {
        didSet {
            let clamped = min(max(browserZoom, 0.45), 1.10)
            if clamped != browserZoom {
                browserZoom = clamped
                return
            }
            guard oldValue != clamped else { return }
            UserDefaults.standard.set(clamped, forKey: Keys.browserZoom)
            webController?.setPageZoom(clamped)
        }
    }

    @Published var windowMode: AuraPlayWindowMode {
        didSet {
            guard oldValue != windowMode else { return }
            UserDefaults.standard.set(windowMode.rawValue, forKey: Keys.windowMode)
            onWindowModeChanged?(windowMode)
        }
    }

    @Published var alwaysOnTop: Bool {
        didSet {
            guard oldValue != alwaysOnTop else { return }
            UserDefaults.standard.set(alwaysOnTop, forKey: Keys.alwaysOnTop)
            onAlwaysOnTopChanged?(alwaysOnTop)
        }
    }

    @Published var showMenuBarTitle: Bool {
        didSet {
            guard oldValue != showMenuBarTitle else { return }
            UserDefaults.standard.set(showMenuBarTitle, forKey: Keys.showMenuBarTitle)
            onStatusItemNeedsRefresh?()
        }
    }

    @Published var showSettings: Bool = false {
        didSet {
            guard oldValue != showSettings else { return }
            onLayoutSizeNeedsUpdate?()
        }
    }

    @Published var ambientIntensity: Double {
        didSet {
            let clamped = min(max(ambientIntensity, 0.2), 1.0)
            if clamped != ambientIntensity {
                ambientIntensity = clamped
                return
            }
            guard oldValue != clamped else { return }
            UserDefaults.standard.set(clamped, forKey: Keys.ambientIntensity)
        }
    }

    @Published var launcherHotkey: LauncherHotkeyPreset {
        didSet {
            guard oldValue != launcherHotkey else { return }
            UserDefaults.standard.set(launcherHotkey.rawValue, forKey: Keys.launcherHotkey)
            onHotkeyPresetChanged?(launcherHotkey)
        }
    }

    @Published var openCardOnLauncherPlay: Bool {
        didSet {
            guard oldValue != openCardOnLauncherPlay else { return }
            UserDefaults.standard.set(openCardOnLauncherPlay, forKey: Keys.openCardOnPlay)
        }
    }

    @Published var showBrowserDrawer: Bool = false {
        didSet {
            guard oldValue != showBrowserDrawer else { return }
            onLayoutSizeNeedsUpdate?()
            if !showBrowserDrawer {
                DispatchQueue.main.async { [weak self] in
                    self?.webController?.forceMoveToBackgroundHost()
                }
            }
        }
    }

    // 独立 Spotlight ランチャー状態
    @Published var isLauncherVisible: Bool = false
    @Published var searchQuery: String = "" {
        didSet {
            guard oldValue != searchQuery, !isPreviewMode else { return }
            scheduleLiveSearch(for: searchQuery)
        }
    }
    @Published var searchFilter: SpotlightSearchFilter = .all {
        didSet {
            guard oldValue != searchFilter else { return }
            selectedSearchIndex = 0
            onLauncherLayoutNeedsUpdate?()
        }
    }
    @Published var searchResults: [SearchResultItem] = []
    @Published var searchThumbnails: [String: NSImage] = [:]
    @Published var isSearching: Bool = false
    @Published var selectedSearchIndex: Int = 0

    @Published var savedTracks: [SavedTrack] {
        didSet {
            Self.persistTracks(savedTracks, key: Keys.savedTracks)
        }
    }

    /// 軽量テキスト履歴（最大5件、ローカル曲ファイル保存なし）
    @Published var recentTracks: [SavedTrack] {
        didSet {
            Self.persistTracks(recentTracks, key: Keys.recentTracks)
        }
    }

    @Published var activeTrackID: String?
    @Published var statusToast: String?

    var filteredSearchResults: [SearchResultItem] {
        switch searchFilter {
        case .all:
            return searchResults
        case .songs:
            return searchResults.filter { $0.isSong }
        case .videos:
            return searchResults.filter { !$0.isSong }
        }
    }

    let webController: YouTubeMusicController?
    private let isPreviewMode: Bool
    private var mediaKeyBridge: MediaKeyBridge?
    private var visualTimer: Timer?
    private var searchDebounceTask: Task<Void, Never>?
    private var lastLoadedArtworkKey: String = ""
    private var lastLoadedWaveformKey: String = ""
    private var toastClearTask: Task<Void, Never>?

    var onWindowModeChanged: ((AuraPlayWindowMode) -> Void)?
    var onAlwaysOnTopChanged: ((Bool) -> Void)?
    var onLayoutSizeNeedsUpdate: (() -> Void)?
    var onLauncherLayoutNeedsUpdate: (() -> Void)?
    var onStatusItemNeedsRefresh: (() -> Void)?
    var onOpenSpotlightLauncher: (() -> Void)?
    var onCloseSpotlightLauncher: (() -> Void)?
    var onHotkeyPresetChanged: ((LauncherHotkeyPreset) -> Void)?
    var onRevealMainCard: (() -> Void)?

    private enum Keys {
        static let savedTracks = "auraplay.savedTracks.v1"
        static let recentTracks = "auraplay.recentTracks.v1"
        static let volume = "auraplay.volume.v1"
        static let browserZoom = "auraplay.browserZoom.v1"
        static let windowMode = "auraplay.windowMode.v1"
        static let alwaysOnTop = "auraplay.alwaysOnTop.v1"
        static let showMenuBarTitle = "auraplay.showMenuBarTitle.v1"
        static let ambientIntensity = "auraplay.ambientIntensity.v1"
        static let launcherHotkey = "auraplay.launcherHotkey.v1"
        static let openCardOnPlay = "auraplay.openCardOnPlay.v1"
    }

    init(previewMode: Bool = false) {
        let initialVolume = UserDefaults.standard.object(forKey: Keys.volume) as? Double ?? 0.72
        let initialZoom = min(max(UserDefaults.standard.object(forKey: Keys.browserZoom) as? Double ?? 0.65, 0.45), 1.10)
        let initialModeRaw = UserDefaults.standard.string(forKey: Keys.windowMode) ?? AuraPlayWindowMode.standard.rawValue
        let initialMode = AuraPlayWindowMode(rawValue: initialModeRaw) ?? .standard
        let initialTop = UserDefaults.standard.object(forKey: Keys.alwaysOnTop) as? Bool ?? false
        let initialMenuBarTitle = UserDefaults.standard.object(forKey: Keys.showMenuBarTitle) as? Bool ?? true
        let initialAmbient = min(max(UserDefaults.standard.object(forKey: Keys.ambientIntensity) as? Double ?? 0.78, 0.2), 1.0)
        let initialHotkeyRaw = UserDefaults.standard.string(forKey: Keys.launcherHotkey) ?? LauncherHotkeyPreset.optionSpace.rawValue
        let initialHotkey = LauncherHotkeyPreset(rawValue: initialHotkeyRaw) ?? .optionSpace
        let initialOpenCardOnPlay = UserDefaults.standard.object(forKey: Keys.openCardOnPlay) as? Bool ?? false
        let initialTracks = Self.loadPersistedTracks(key: Keys.savedTracks, fallback: SavedTrack.defaultPresets)
        let initialRecent = Self.loadPersistedTracks(key: Keys.recentTracks, fallback: [])

        self.isPreviewMode = previewMode
        self.volume = min(max(initialVolume, 0.0), 1.0)
        self.browserZoom = initialZoom
        self.windowMode = initialMode
        self.alwaysOnTop = initialTop
        self.showMenuBarTitle = initialMenuBarTitle
        self.ambientIntensity = initialAmbient
        self.launcherHotkey = initialHotkey
        self.openCardOnLauncherPlay = initialOpenCardOnPlay
        self.savedTracks = initialTracks
        self.recentTracks = initialRecent
        self.artworkImage = AlbumArtProcessor.makeAtmosphericSampleArtwork()

        if previewMode {
            self.webController = nil
            return
        }

        let ytController = YouTubeMusicController()
        self.webController = ytController

        ytController.onSnapshotUpdate = { [weak self] snapshot in
            self?.applySnapshot(snapshot)
        }

        let bridge = MediaKeyBridge(
            onPlay: { [weak self] in self?.webController?.play() },
            onPause: { [weak self] in self?.webController?.pause() },
            onToggle: { [weak self] in self?.togglePlayPause() },
            onNext: { [weak self] in self?.nextTrack() },
            onPrevious: { [weak self] in self?.previousTrack() },
            onSeek: { [weak self] seconds in self?.seek(to: seconds) }
        )
        self.mediaKeyBridge = bridge

        ytController.setVolume(initialVolume)
        ytController.setPageZoom(initialZoom)

        // 初回ロード：保存棚の先頭（YouTube Music / プリセット）を読み込む
        if let firstTrack = initialTracks.first {
            self.activeTrackID = firstTrack.id
            self.currentTitle = firstTrack.title
            self.currentArtist = firstTrack.artist
            self.currentAlbum = firstTrack.album
            self.currentURL = firstTrack.url
            self.currentArtworkURL = firstTrack.artworkURL
            self.waveformBars = Self.generateWaveform(seed: firstTrack.url)
            ytController.loadURL(firstTrack.url)
            refreshMainArtwork(rawURL: firstTrack.artworkURL, trackURL: firstTrack.url, fallbackHex: firstTrack.fallbackColorHex)
        }

        preloadShelfThumbnails()
        startVisualAnimationTimer()
    }

    /// ヘッドレス視覚検証（--dump-preview）用のサンプル状態生成
    static func makePreviewViewModel() -> AuraPlayViewModel {
        let vm = AuraPlayViewModel(previewMode: true)
        vm.windowMode = .standard
        vm.isPlaying = true
        vm.hasMediaElement = true
        vm.currentTitle = "Luv(sic.) pt3"
        vm.currentArtist = "Nujabes feat. Shing02"
        vm.currentAlbum = "Modal Soul"
        vm.currentTime = 102
        vm.duration = 278
        vm.isYouTubeMusic = true
        vm.primaryGlowNS = NSColor(hex: "#EC4899")
        vm.secondaryGlowNS = NSColor(hex: "#38BDF8")
        vm.primaryGlow = Color(nsColor: vm.primaryGlowNS)
        vm.secondaryGlow = Color(nsColor: vm.secondaryGlowNS)
        vm.artworkImage = AlbumArtProcessor.makeAtmosphericSampleArtwork(primaryHex: "#EC4899", secondaryHex: "#38BDF8", side: 420)
        vm.waveformBars = generateWaveform(seed: "nujabes-modal-soul-pt3")
        vm.animationPhase = 1.8

        let palettePairs: [(String, String)] = [
            ("#F472B6", "#6366F1"),
            ("#A855F7", "#06B6D4"),
            ("#F59E0B", "#EF4444"),
            ("#38BDF8", "#8B5CF6")
        ]
        for (idx, track) in vm.savedTracks.prefix(4).enumerated() {
            let pair = palettePairs[idx % palettePairs.count]
            vm.shelfThumbnails[track.id] = AlbumArtProcessor.makeAtmosphericSampleArtwork(
                primaryHex: pair.0,
                secondaryHex: pair.1,
                side: 180
            )
        }
        vm.activeTrackID = vm.savedTracks.first?.id
        return vm
    }

    /// 独立 Liquid Glass Spotlight ランチャーのプレビュー用サンプル生成
    static func makeSearchPreviewViewModel() -> AuraPlayViewModel {
        let vm = makePreviewViewModel()
        vm.windowMode = .standard
        vm.isLauncherVisible = true
        vm.searchQuery = "Lemon 米津玄師"
        vm.searchFilter = .all
        vm.selectedSearchIndex = 0
        vm.searchResults = [
            SearchResultItem(
                id: "SX_ViT4Ra7k",
                title: "Lemon",
                artist: "米津玄師",
                album: "STRAY SHEEP",
                durationText: "4:16",
                isSong: true,
                thumbnailURL: ""
            ),
            SearchResultItem(
                id: "dcYJg5gGHC0",
                title: "Luv(sic.), Pt. 3 (feat. Shing02)",
                artist: "Nujabes",
                album: "Modal Soul",
                durationText: "5:36",
                isSong: true,
                thumbnailURL: ""
            ),
            SearchResultItem(
                id: "h5IJl1TkdNo",
                title: "Modal Soul (feat. Uyama Hiroto)",
                artist: "Nujabes",
                album: "Modal Soul",
                durationText: "4:42",
                isSong: true,
                thumbnailURL: ""
            ),
            SearchResultItem(
                id: "hwJo9Cs7vSU",
                title: "米津玄師 MV「Lemon」Live Ver.",
                artist: "Kenshi Yonezu",
                album: "",
                durationText: "4:32",
                isSong: false,
                thumbnailURL: ""
            )
        ]
        vm.searchThumbnails = [
            "SX_ViT4Ra7k": AlbumArtProcessor.makeAtmosphericSampleArtwork(primaryHex: "#FDE047", secondaryHex: "#38BDF8", side: 140),
            "dcYJg5gGHC0": AlbumArtProcessor.makeAtmosphericSampleArtwork(primaryHex: "#EC4899", secondaryHex: "#38BDF8", side: 140),
            "h5IJl1TkdNo": AlbumArtProcessor.makeAtmosphericSampleArtwork(primaryHex: "#A855F7", secondaryHex: "#06B6D4", side: 140),
            "hwJo9Cs7vSU": AlbumArtProcessor.makeAtmosphericSampleArtwork(primaryHex: "#60A5FA", secondaryHex: "#F472B6", side: 140)
        ]
        return vm
    }

    /// Liquid Glass 設定画面のプレビュー用サンプル生成
    static func makeSettingsPreviewViewModel() -> AuraPlayViewModel {
        let vm = makePreviewViewModel()
        vm.windowMode = .standard
        vm.showSettings = true
        return vm
    }

    // MARK: - 再生操作

    func togglePlayPause() {
        webController?.togglePlayPause()
    }

    func nextTrack() {
        webController?.nextTrack()
    }

    func previousTrack() {
        webController?.previousTrack()
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, 1)))
        currentTime = clamped
        webController?.seek(to: clamped)
    }

    func seek(progress ratio: Double) {
        guard duration > 0 else { return }
        let clamped = min(max(ratio, 0), 1)
        seek(to: duration * clamped)
    }

    func toggleMute() {
        if volume > 0.01 {
            UserDefaults.standard.set(volume, forKey: "auraplay.lastNonZeroVolume")
            volume = 0
        } else {
            let restored = UserDefaults.standard.object(forKey: "auraplay.lastNonZeroVolume") as? Double ?? 0.72
            volume = max(restored, 0.25)
        }
    }

    // MARK: - 棚操作

    var isCurrentTrackSaved: Bool {
        let normCurrent = normalizeComparableURL(currentURL)
        return savedTracks.contains { track in
            let normSaved = normalizeComparableURL(track.url)
            if !normCurrent.isEmpty && normSaved == normCurrent { return true }
            return !currentTitle.isEmpty && track.title == currentTitle && track.artist == currentArtist
        }
    }

    func selectTrack(_ track: SavedTrack) {
        activeTrackID = track.id
        currentTitle = track.title
        currentArtist = track.artist
        currentAlbum = track.album
        currentURL = track.url
        currentArtworkURL = track.artworkURL
        isYouTubeMusic = track.url.contains("music.youtube.com")
        waveformBars = Self.generateWaveform(seed: track.url + track.title)

        webController?.loadURL(track.url)

        if track.url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "https://music.youtube.com" {
            showBrowserDrawer = true
            showToast("YouTube Music から曲やアルバムを選べます")
        }

        if let cachedThumb = shelfThumbnails[track.id] {
            artworkImage = cachedThumb
        }
        refreshMainArtwork(rawURL: track.artworkURL, trackURL: track.url, fallbackHex: track.fallbackColorHex)
        onStatusItemNeedsRefresh?()
    }

    func saveOrUpdateCurrentTrackToShelf() {
        let targetURL = currentURL.isEmpty ? "https://music.youtube.com/" : currentURL
        let cleanTitle = currentTitle.isEmpty ? "YouTube Music トラック" : currentTitle
        let cleanArtist = currentArtist.isEmpty ? (isYouTubeMusic ? "YouTube Music" : "YouTube") : currentArtist
        let cleanAlbum = currentAlbum

        let normCurrent = normalizeComparableURL(targetURL)
        if let existingIdx = savedTracks.firstIndex(where: { normalizeComparableURL($0.url) == normCurrent }) {
            savedTracks[existingIdx].title = cleanTitle
            savedTracks[existingIdx].artist = cleanArtist
            if !cleanAlbum.isEmpty {
                savedTracks[existingIdx].album = cleanAlbum
            }
            if !currentArtworkURL.isEmpty {
                savedTracks[existingIdx].artworkURL = currentArtworkURL
            }
            shelfThumbnails[savedTracks[existingIdx].id] = artworkImage
            activeTrackID = savedTracks[existingIdx].id
            showToast("棚のジャケット＆アルバム情報を更新しました")
            return
        }

        let newTrack = SavedTrack(
            title: cleanTitle,
            artist: cleanArtist,
            album: cleanAlbum,
            url: targetURL,
            artworkURL: currentArtworkURL,
            fallbackColorHex: "#38BDF8"
        )
        savedTracks.insert(newTrack, at: 0)
        if savedTracks.count > 12 {
            savedTracks = Array(savedTracks.prefix(12))
        }
        shelfThumbnails[newTrack.id] = artworkImage
        activeTrackID = newTrack.id
        showToast("「\(cleanTitle)」を棚に保存しました")
    }

    func saveSearchItemToShelf(_ item: SearchResultItem) {
        let track = SavedTrack(
            id: "shelf-\(item.id)",
            title: item.title,
            artist: item.artist,
            album: item.album,
            url: item.watchURL,
            artworkURL: item.thumbnailURL,
            fallbackColorHex: item.isSong ? "#EC4899" : "#38BDF8"
        )
        let normTarget = normalizeComparableURL(track.url)
        if let existingIdx = savedTracks.firstIndex(where: { normalizeComparableURL($0.url) == normTarget }) {
            savedTracks[existingIdx].title = track.title
            savedTracks[existingIdx].artist = track.artist
            if !track.album.isEmpty { savedTracks[existingIdx].album = track.album }
            if let thumb = searchThumbnails[item.id] {
                shelfThumbnails[savedTracks[existingIdx].id] = thumb
            }
        } else {
            savedTracks.insert(track, at: 0)
            if savedTracks.count > 12 {
                savedTracks = Array(savedTracks.prefix(12))
            }
            if let thumb = searchThumbnails[item.id] {
                shelfThumbnails[track.id] = thumb
            }
        }
    }

    func removeTrack(_ track: SavedTrack) {
        savedTracks.removeAll { $0.id == track.id }
        shelfThumbnails.removeValue(forKey: track.id)
        if savedTracks.isEmpty {
            savedTracks = SavedTrack.defaultPresets
            preloadShelfThumbnails()
        }
    }

    // MARK: - 独立 Spotlight ランチャー・ゼロ容量ライブ検索

    private func scheduleLiveSearch(for rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchDebounceTask?.cancel()

        guard !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            selectedSearchIndex = 0
            onLauncherLayoutNeedsUpdate?()
            return
        }

        guard !YouTubeSearchService.looksLikeURL(trimmed) else {
            searchResults = []
            isSearching = false
            onLauncherLayoutNeedsUpdate?()
            return
        }

        isSearching = true
        onLauncherLayoutNeedsUpdate?()

        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, let self else { return }
            let results = await YouTubeSearchService.search(query: trimmed)
            guard !Task.isCancelled else { return }
            guard self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }

            self.searchResults = results
            self.selectedSearchIndex = 0
            self.isSearching = false
            self.onLauncherLayoutNeedsUpdate?()
            self.prefetchSearchThumbnails(for: results)
        }
    }

    private func prefetchSearchThumbnails(for items: [SearchResultItem]) {
        for item in items.prefix(8) where searchThumbnails[item.id] == nil {
            Task { [weak self] in
                guard let self else { return }
                if let art = await AlbumArtProcessor.shared.loadProcessedArt(rawURL: item.thumbnailURL, videoID: item.id) {
                    self.searchThumbnails[item.id] = art.squareImage
                }
            }
        }
    }

    func cycleSearchFilter() {
        let allCases = SpotlightSearchFilter.allCases
        guard let idx = allCases.firstIndex(of: searchFilter) else { return }
        searchFilter = allCases[(idx + 1) % allCases.count]
    }

    func moveSearchSelection(delta: Int) {
        let list = filteredSearchResults
        guard !list.isEmpty else { return }
        let count = list.count
        selectedSearchIndex = (selectedSearchIndex + delta % count + count) % count
    }

    func confirmSearchSelection(saveToShelf: Bool = false) {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if YouTubeSearchService.looksLikeURL(trimmed) {
            webController?.loadURL(trimmed)
            onCloseSpotlightLauncher?()
            searchQuery = ""
            showToast("URL を読み込み中…")
            if openCardOnLauncherPlay { onRevealMainCard?() }
            return
        }

        let candidates = filteredSearchResults
        if !candidates.isEmpty {
            let idx = min(max(0, selectedSearchIndex), candidates.count - 1)
            playSearchResult(candidates[idx], saveToShelf: saveToShelf)
            return
        }

        // まだ検索結果取得前なら即検索を実行し、ヒットした先頭曲を自動再生（一気通貫）
        searchDebounceTask?.cancel()
        isSearching = true
        onLauncherLayoutNeedsUpdate?()

        Task { [weak self] in
            guard let self else { return }
            let results = await YouTubeSearchService.search(query: trimmed)
            self.searchResults = results
            self.isSearching = false
            self.prefetchSearchThumbnails(for: results)
            let filtered = self.filteredSearchResults
            if let first = filtered.first ?? results.first {
                self.playSearchResult(first, saveToShelf: saveToShelf)
            } else {
                self.onLauncherLayoutNeedsUpdate?()
            }
        }
    }

    func playSearchResult(_ item: SearchResultItem, saveToShelf: Bool = false) {
        activeTrackID = nil
        currentTitle = item.title
        currentArtist = item.artist
        currentAlbum = item.album
        currentURL = item.watchURL
        currentArtworkURL = item.thumbnailURL
        isYouTubeMusic = item.isSong
        waveformBars = Self.generateWaveform(seed: item.watchURL + item.title)

        if let thumb = searchThumbnails[item.id] {
            artworkImage = thumb
        }

        webController?.loadURL(item.watchURL)
        refreshMainArtwork(rawURL: item.thumbnailURL, trackURL: item.watchURL, fallbackHex: nil)

        recordRecentTrack(
            SavedTrack(
                id: "recent-\(item.id)",
                title: item.title,
                artist: item.artist,
                album: item.album,
                url: item.watchURL,
                artworkURL: item.thumbnailURL,
                fallbackColorHex: item.isSong ? "#EC4899" : "#38BDF8"
            )
        )

        if saveToShelf {
            saveSearchItemToShelf(item)
        }

        searchDebounceTask?.cancel()
        searchQuery = ""
        searchResults = []
        selectedSearchIndex = 0
        isSearching = false
        onCloseSpotlightLauncher?()
        showToast(saveToShelf ? "「\(item.title)」を棚保存＆再生中" : "「\(item.title)」を再生中")
        onStatusItemNeedsRefresh?()

        if openCardOnLauncherPlay {
            onRevealMainCard?()
        }
    }

    /// URL スキーム（auraplay://play?q=曲名）経由の検索→即再生
    func playByQueryFromExternal(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onRevealMainCard?()
            return
        }
        if YouTubeSearchService.looksLikeURL(trimmed) {
            webController?.loadURL(trimmed)
            showToast("URL を再生中…")
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let results = await YouTubeSearchService.search(query: trimmed)
            if let first = results.first {
                self.playSearchResult(first)
            } else {
                self.webController?.searchYouTubeMusic(query: trimmed)
                self.showBrowserDrawer = true
                self.onRevealMainCard?()
            }
        }
    }

    func openSearchInBrowser() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        webController?.searchYouTubeMusic(query: trimmed)
        onCloseSpotlightLauncher?()
        showBrowserDrawer = true
        onRevealMainCard?()
        showToast("「\(trimmed)」を YT Music で開きました")
    }

    func clearLauncherQuery() {
        searchDebounceTask?.cancel()
        searchQuery = ""
        searchResults = []
        selectedSearchIndex = 0
        isSearching = false
    }

    func toggleWindowMode() {
        windowMode = (windowMode == .standard) ? .miniWidget : .standard
    }

    func openQuickSource(isYouTubeMusic: Bool) {
        let url = isYouTubeMusic ? "https://music.youtube.com/" : "https://www.youtube.com/"
        webController?.loadURL(url)
        showBrowserDrawer = true
    }

    func zoomOutBrowser() {
        browserZoom = max(0.45, (browserZoom * 100 - 5).rounded() / 100)
    }

    func zoomInBrowser() {
        browserZoom = min(1.10, (browserZoom * 100 + 5).rounded() / 100)
    }

    func resetBrowserZoom() {
        browserZoom = 0.65
    }

    // MARK: - スナップショット同期・画像・波形

    private func applySnapshot(_ snap: PlayerSnapshot) {
        let playStateChanged = (isPlaying != snap.playing)
        isPlaying = snap.playing
        hasMediaElement = snap.hasMediaElement
        webController?.updateSleepAssertion(isPlaying: snap.playing)

        if snap.duration > 0 && snap.duration.isFinite {
            duration = snap.duration
            currentTime = min(max(0, snap.currentTime), snap.duration)
        } else {
            duration = 0
            currentTime = max(0, snap.currentTime)
        }

        if !snap.pageURL.isEmpty {
            currentURL = snap.pageURL
        }
        isYouTubeMusic = snap.isYouTubeMusic || snap.pageURL.contains("music.youtube.com")

        let titleChanged = !snap.title.isEmpty && snap.title != currentTitle
        if !snap.title.isEmpty {
            currentTitle = snap.title
        }
        if !snap.artist.isEmpty {
            currentArtist = snap.artist
        }
        if !snap.album.isEmpty {
            currentAlbum = snap.album
        } else if titleChanged {
            currentAlbum = ""
        }

        let waveformSeed = snap.title.isEmpty ? snap.pageURL : "\(snap.title)-\(snap.artist)"
        if !waveformSeed.isEmpty && waveformSeed != lastLoadedWaveformKey {
            lastLoadedWaveformKey = waveformSeed
            waveformBars = Self.generateWaveform(seed: waveformSeed)
        }

        if !snap.artworkURL.isEmpty {
            currentArtworkURL = snap.artworkURL
        }

        refreshMainArtwork(rawURL: snap.artworkURL, trackURL: snap.pageURL, fallbackHex: nil)

        mediaKeyBridge?.updateNowPlaying(
            title: currentTitle,
            artist: currentArtist,
            album: currentAlbum,
            artwork: artworkImage,
            currentTime: currentTime,
            duration: duration,
            isPlaying: isPlaying
        )

        if playStateChanged || titleChanged {
            onStatusItemNeedsRefresh?()
        }
    }

    private func refreshMainArtwork(rawURL: String, trackURL: String, fallbackHex: String?) {
        let vid = SavedTrack.extractYouTubeID(from: trackURL)
        let normalizedKey = AlbumArtProcessor.normalizedArtworkURLString(rawURL, videoID: vid)
        guard !normalizedKey.isEmpty, normalizedKey != lastLoadedArtworkKey else { return }
        lastLoadedArtworkKey = normalizedKey

        Task { [weak self] in
            guard let self else { return }
            if let processed = await AlbumArtProcessor.shared.loadProcessedArt(rawURL: rawURL, videoID: vid) {
                self.artworkImage = processed.squareImage
                self.primaryGlow = processed.primaryGlow
                self.secondaryGlow = processed.secondaryGlow
                self.primaryGlowNS = processed.primaryNSColor
                self.secondaryGlowNS = processed.secondaryNSColor
                if let activeTrackID = self.activeTrackID {
                    self.shelfThumbnails[activeTrackID] = processed.squareImage
                }
                self.mediaKeyBridge?.updateNowPlaying(
                    title: self.currentTitle,
                    artist: self.currentArtist,
                    album: self.currentAlbum,
                    artwork: processed.squareImage,
                    currentTime: self.currentTime,
                    duration: self.duration,
                    isPlaying: self.isPlaying
                )
                self.onStatusItemNeedsRefresh?()
            } else if let fallbackHex {
                self.artworkImage = AlbumArtProcessor.makeAtmosphericSampleArtwork(primaryHex: fallbackHex, secondaryHex: "#38BDF8")
            }
        }
    }

    private func preloadShelfThumbnails() {
        for track in savedTracks {
            let vid = track.youtubeVideoID
            Task { [weak self] in
                guard let self else { return }
                if let processed = await AlbumArtProcessor.shared.loadProcessedArt(rawURL: track.artworkURL, videoID: vid) {
                    self.shelfThumbnails[track.id] = processed.squareImage
                }
            }
        }
    }

    private func recordRecentTrack(_ track: SavedTrack) {
        let normNew = normalizeComparableURL(track.url)
        recentTracks.removeAll { normalizeComparableURL($0.url) == normNew }
        recentTracks.insert(track, at: 0)
        if recentTracks.count > 5 {
            recentTracks = Array(recentTracks.prefix(5))
        }
    }

    private func startVisualAnimationTimer() {
        visualTimer?.invalidate()
        visualTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isPlaying {
                    self.animationPhase += 0.35
                    self.onStatusItemNeedsRefresh?()
                }
            }
        }
    }

    func showToast(_ text: String) {
        statusToast = text
        toastClearTask?.cancel()
        toastClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.statusToast = nil
        }
    }

    private func normalizeComparableURL(_ urlString: String) -> String {
        if let vid = SavedTrack.extractYouTubeID(from: urlString) {
            return "yt:\(vid)"
        }
        return urlString.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }

    static func generateWaveform(seed: String, count: Int = 52) -> [Double] {
        var hash: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        if hash == 0 { hash = 0x9E3779B97F4A7C15 }

        return (0..<count).map { i in
            hash ^= hash >> 12
            hash ^= hash << 25
            hash ^= hash >> 27
            let rnd = Double((hash &* 2685821657736338717) % 1000) / 1000.0
            let envelope = sin(Double(i) / Double(count) * .pi)
            let beat = 0.5 + 0.5 * sin(Double(i) * 0.55)
            return min(1.0, max(0.20, 0.22 + 0.42 * rnd + 0.24 * envelope + 0.14 * beat))
        }
    }

    private static func loadPersistedTracks(key: String, fallback: [SavedTrack]) -> [SavedTrack] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SavedTrack].self, from: data),
              !decoded.isEmpty else {
            return fallback
        }
        return decoded
    }

    private static func persistTracks(_ tracks: [SavedTrack], key: String) {
        if let data = try? JSONEncoder().encode(tracks) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
