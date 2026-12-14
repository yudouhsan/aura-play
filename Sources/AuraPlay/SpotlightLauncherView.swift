import AppKit
import SwiftUI

extension Notification.Name {
    static let auraFocusLauncher = Notification.Name("AuraPlayFocusLauncherNotification")
}

/// 画面中央上部に浮かぶ macOS 純正 Spotlight × Apple Music 風の独立 Liquid Glass 検索ランチャー（幅 600pt）
struct SpotlightLauncherView: View {
    @ObservedObject var vm: AuraPlayViewModel
    var isPreviewMode: Bool = false
    @FocusState private var queryFocused: Bool

    var body: some View {
        let filtered = vm.filteredSearchResults
        let trimmed = vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(spacing: 0) {
            // 1. ワイド Spotlight 検索バー（高さ 58pt）
            HStack(spacing: 12) {
                Group {
                    if vm.isSearching {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white.opacity(0.85))
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                }
                .frame(width: 22, height: 22)

                if isPreviewMode {
                    Text(vm.searchQuery.isEmpty ? "曲名・アーティスト・アルバム・URL を検索…" : vm.searchQuery)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(vm.searchQuery.isEmpty ? .white.opacity(0.40) : .white.opacity(0.96))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("曲名・アーティスト・アルバム・URL を検索…", text: $vm.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.96))
                        .focused($queryFocused)
                        .onSubmit {
                            vm.confirmSearchSelection()
                        }
                }

                if !vm.searchQuery.isEmpty {
                    Button {
                        vm.clearLauncherQuery()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(LiquidPressButtonStyle())
                }

                // 種別フィルタ（すべて / 曲 / 動画）
                HStack(spacing: 3) {
                    ForEach(SpotlightSearchFilter.allCases) { filter in
                        let selected = vm.searchFilter == filter
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                vm.searchFilter = filter
                            }
                        } label: {
                            Text(filter.label)
                                .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                                .foregroundStyle(.white.opacity(selected ? 0.98 : 0.62))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.white.opacity(0.22) : Color.clear)
                                )
                        }
                        .buttonStyle(LiquidPressButtonStyle(pressScale: 0.93))
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.white.opacity(0.08)))

                // 右端 AuraPlay 音符アイコンバッジ
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [vm.primaryGlow.opacity(0.45), vm.secondaryGlow.opacity(0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
                        )
                    Image(systemName: "music.note")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 28, height: 28)
            }
            .padding(.horizontal, 18)
            .frame(height: 58)

            // 2. 候補リスト部
            if !trimmed.isEmpty {
                if !filtered.isEmpty {
                    Divider().background(Color.white.opacity(0.14))

                    VStack(spacing: 4) {
                        ForEach(Array(filtered.prefix(6).enumerated()), id: \.element.id) { idx, item in
                            LauncherResultRow(
                                item: item,
                                thumbnail: vm.searchThumbnails[item.id],
                                isSelected: idx == vm.selectedSearchIndex,
                                accent: item.isSong ? vm.primaryGlow : vm.secondaryGlow,
                                onPlay: { vm.playSearchResult(item) },
                                onSaveAndPlay: { vm.playSearchResult(item, saveToShelf: true) }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                } else if !YouTubeSearchService.looksLikeURL(trimmed) {
                    Divider().background(Color.white.opacity(0.14))

                    HStack(spacing: 8) {
                        Text(vm.isSearching ? "YouTube Music から候補を取得中…" : "該当する候補が見つかりませんでした")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.66))
                        Spacer()
                        Button {
                            vm.openSearchInBrowser()
                        } label: {
                            Text("YT Music ブラウザで検索 ↗")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(vm.secondaryGlow)
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            } else {
                // 未入力時：最近の再生 / 棚からすぐ再生（ローカルディスク保存なしの軽量リスト）
                let quickItems = quickResumeItems()
                if !quickItems.isEmpty {
                    Divider().background(Color.white.opacity(0.12))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("最近再生・保存棚からすぐ再生")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.horizontal, 6)

                        VStack(spacing: 3) {
                            ForEach(Array(quickItems.prefix(3))) { track in
                                QuickTrackRow(
                                    track: track,
                                    thumbnail: vm.shelfThumbnails[track.id]
                                ) {
                                    vm.selectTrack(track)
                                    vm.onCloseSpotlightLauncher?()
                                    if vm.openCardOnLauncherPlay { vm.onRevealMainCard?() }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }

            // 3. フッターガイドバー
            Divider().background(Color.white.opacity(0.10))

            HStack {
                Text("↑↓ 選択 · Enter 即再生 · ⌘Enter 棚保存して再生 · Tab 種別切替 · Esc 閉じる")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
                Spacer()
                if !trimmed.isEmpty {
                    Button {
                        vm.openSearchInBrowser()
                    } label: {
                        HStack(spacing: 3) {
                            Text("YT Music で全件見る")
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(vm.secondaryGlow.opacity(0.95))
                    }
                    .buttonStyle(LiquidPressButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(Color.black.opacity(0.14))
        }
        .frame(width: 600)
        .background(launcherGlassBackground)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.52),
                            Color.white.opacity(0.18),
                            Color.white.opacity(0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .onReceive(NotificationCenter.default.publisher(for: .auraFocusLauncher)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                queryFocused = true
            }
        }
        .onChange(of: vm.isLauncherVisible) { _, visible in
            if visible {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    queryFocused = true
                }
            } else {
                queryFocused = false
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: vm.searchFilter)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: filtered.count)
    }

    private var launcherGlassBackground: some View {
        ZStack {
            if isPreviewMode {
                LinearGradient(
                    colors: [
                        Color(red: 0.10, green: 0.11, blue: 0.17),
                        Color(red: 0.07, green: 0.08, blue: 0.13)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                NativeLiquidGlassView(
                    cornerRadius: 26,
                    tintColor: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.14, alpha: 0.32)
                )
                Color.black.opacity(0.26)
            }

            Circle()
                .fill(vm.primaryGlow.opacity(0.28 * vm.ambientIntensity))
                .frame(width: 280, height: 280)
                .blur(radius: 68)
                .offset(x: -170, y: -90)

            Circle()
                .fill(vm.secondaryGlow.opacity(0.24 * vm.ambientIntensity))
                .frame(width: 260, height: 260)
                .blur(radius: 68)
                .offset(x: 180, y: 70)
        }
    }

    private func quickResumeItems() -> [SavedTrack] {
        var seen = Set<String>()
        var combined: [SavedTrack] = []
        for t in vm.recentTracks + vm.savedTracks {
            let trimmed = t.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmed == "https://music.youtube.com" || trimmed == "https://www.youtube.com" {
                continue
            }
            let key = SavedTrack.extractYouTubeID(from: t.url) ?? t.url
            if seen.insert(key).inserted {
                combined.append(t)
            }
        }
        return combined
    }
}

private struct LauncherResultRow: View {
    let item: SearchResultItem
    let thumbnail: NSImage?
    let isSelected: Bool
    let accent: Color
    let onPlay: () -> Void
    let onSaveAndPlay: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    ZStack {
                        if let thumbnail {
                            Image(nsImage: thumbnail)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(1, contentMode: .fill)
                        } else {
                            LinearGradient(
                                colors: [accent.opacity(0.55), Color.black.opacity(0.55)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            .overlay(
                                Image(systemName: item.isSong ? "music.note" : "play.rectangle.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                            )
                        }
                    }
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.96))
                            .lineLimit(1)

                        let metaText = buildMetaLine(for: item)
                        Text(metaText)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button(action: onSaveAndPlay) {
                    Image(systemName: "heart")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(hovering || isSelected ? 0.88 : 0.45))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(LiquidPressButtonStyle())
                .help("棚に保存して再生 (⌘Enter)")

                Button(action: onPlay) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        if isSelected {
                            Text("↵ 再生")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, isSelected ? 10 : 8)
                    .frame(height: 26)
                    .background(
                        Capsule()
                            .fill(isSelected ? accent.opacity(0.55) : Color.white.opacity(0.12))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(isSelected ? 0.38 : 0.16), lineWidth: 0.7))
                    )
                }
                .buttonStyle(LiquidPressButtonStyle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(height: 58)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(
                    isSelected
                    ? Color.white.opacity(0.16)
                    : (hovering ? Color.white.opacity(0.09) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(isSelected ? 0.24 : 0.0), lineWidth: 0.8)
                )
        )
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isSelected)
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private func buildMetaLine(for item: SearchResultItem) -> String {
        var parts = [item.isSong ? "曲" : "動画"]
        if !item.artist.isEmpty { parts.append(item.artist) }
        if !item.album.isEmpty { parts.append(item.album) }
        if !item.durationText.isEmpty { parts.append(item.durationText) }
        return parts.joined(separator: " · ")
    }
}

private struct QuickTrackRow: View {
    let track: SavedTrack
    let thumbnail: NSImage?
    let onTap: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                ZStack {
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(1, contentMode: .fill)
                    } else {
                        Color(nsColor: NSColor(hex: track.fallbackColorHex)).opacity(0.65)
                            .overlay(
                                Image(systemName: "music.note")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white)
                            )
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    let sub = [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · ")
                    Text(sub.isEmpty ? "AuraPlay" : sub)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(hovering ? 0.92 : 0.42))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovering ? Color.white.opacity(0.11) : Color.white.opacity(0.04))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressButtonStyle(pressScale: 0.97))
        .onHover { hovering = $0 }
    }
}
