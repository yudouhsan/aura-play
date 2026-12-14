import AppKit
import SwiftUI

/// macOS 26/27 純正 NSGlassEffectView ラッパー（旧 OS では NSVisualEffectView へフォールバック）
@MainActor
struct NativeLiquidGlassView: NSViewRepresentable {
    var cornerRadius: CGFloat = 24
    var tintColor: NSColor = NSColor(srgbRed: 0.07, green: 0.08, blue: 0.13, alpha: 0.28)

    func makeNSView(context: Context) -> NSView {
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glassView = glassClass.init(frame: .zero)
            glassView.setValue(cornerRadius, forKey: "cornerRadius")
            glassView.setValue(tintColor, forKey: "tintColor")
            return glassView
        }
        let fallback = NSVisualEffectView()
        fallback.material = .hudWindow
        fallback.blendingMode = .behindWindow
        fallback.state = .active
        fallback.wantsLayer = true
        return fallback
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let glassClass = NSClassFromString("NSGlassEffectView"), nsView.isKind(of: glassClass) {
            nsView.setValue(cornerRadius, forKey: "cornerRadius")
            nsView.setValue(tintColor, forKey: "tintColor")
        } else if let vfx = nsView as? NSVisualEffectView {
            vfx.state = .active
        }
    }
}

/// 液体的な弾力押し込みフィードバックを与えるボタンスタイル
struct LiquidPressButtonStyle: ButtonStyle {
    var pressScale: CGFloat = 0.91

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressScale : 1.0)
            .brightness(configuration.isPressed ? 0.08 : 0.0)
            .animation(.interpolatingSpring(stiffness: 360, damping: 22), value: configuration.isPressed)
    }
}

/// 案A：Liquid Glass & Ambient Glow デザインのメイン UI
struct ContentView: View {
    @ObservedObject var vm: AuraPlayViewModel
    var isPreviewMode: Bool = false

    var body: some View {
        Group {
            if vm.windowMode == .miniWidget {
                miniWidgetView
            } else {
                standardMainView
            }
        }
    }

    // MARK: - 通常モード：Liquid Glass フローティングカード（幅 372pt）

    private var standardMainView: some View {
        VStack(spacing: 0) {
            topToolbar
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 6)

            if vm.showSettings {
                SettingsPanelView(vm: vm)
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity).combined(with: .scale(scale: 0.96)),
                            removal: .move(edge: .leading).combined(with: .opacity).combined(with: .scale(scale: 0.96))
                        )
                    )
            } else {
                VStack(spacing: 0) {
                    heroAlbumSection
                        .padding(.horizontal, 16)
                        .padding(.top, 2)

                    waveformScrubberSection
                        .padding(.horizontal, 16)
                        .padding(.top, 14)

                    transportAndVolumeBar
                        .padding(.horizontal, 16)
                        .padding(.top, 12)

                    if let toast = vm.statusToast {
                        Text(toast)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .padding(.top, 8)
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

                    shelfSection
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 14)
                }
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity).combined(with: .scale(scale: 0.97)),
                        removal: .move(edge: .trailing).combined(with: .opacity).combined(with: .scale(scale: 0.97))
                    )
                )
            }

            if vm.showBrowserDrawer {
                browserDrawerSection
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: vm.showBrowserDrawer ? 440 : 372)
        .background(liquidGlassBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.46),
                            Color.white.opacity(0.16),
                            Color.white.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .animation(.spring(response: 0.42, dampingFraction: 0.80, blendDuration: 0.18), value: vm.showSettings)
        .animation(.spring(response: 0.42, dampingFraction: 0.82, blendDuration: 0.18), value: vm.showBrowserDrawer)
        .animation(.easeOut(duration: 0.25), value: vm.statusToast)
    }

    // MARK: - 背景レイヤー（純正 Liquid Glass ＋ アルバム抽出色アンビエントグロー）

    private var liquidGlassBackground: some View {
        let playFactor = vm.isPlaying ? 1.0 : 0.68
        let primaryAlpha = 0.48 * vm.ambientIntensity * playFactor
        let secondaryAlpha = 0.34 * vm.ambientIntensity * playFactor

        return ZStack {
            if isPreviewMode {
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.09, blue: 0.14),
                        Color(red: 0.06, green: 0.07, blue: 0.11)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                NativeLiquidGlassView(
                    cornerRadius: 24,
                    tintColor: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.13, alpha: 0.28)
                )
                Color.black.opacity(0.24)
            }

            // ジャケット左側からの主アンビエント光彩
            Circle()
                .fill(vm.primaryGlow.opacity(primaryAlpha))
                .frame(width: 240, height: 240)
                .blur(radius: 56)
                .offset(x: -95, y: -115)

            // 右側〜下部へ広がる副アンビエント光彩
            Circle()
                .fill(vm.secondaryGlow.opacity(secondaryAlpha))
                .frame(width: 220, height: 220)
                .blur(radius: 62)
                .offset(x: 110, y: 80)

            // 上端スペキュラハイライト滲み
            LinearGradient(
                colors: [Color.white.opacity(0.12), Color.clear],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.25)
            )
        }
        .animation(.easeInOut(duration: 0.85), value: vm.primaryGlow)
        .animation(.easeInOut(duration: 0.85), value: vm.secondaryGlow)
    }

    // MARK: - トップヘッダ＆スマート操作ボタン

    private var topToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(vm.isPlaying ? Color(red: 0.35, green: 0.94, blue: 0.65) : Color.white.opacity(0.45))
                    .frame(width: 6.5, height: 6.5)
                    .shadow(color: vm.isPlaying ? Color(red: 0.35, green: 0.94, blue: 0.65).opacity(0.75) : .clear, radius: 4)

                Text(vm.isYouTubeMusic ? "YOUTUBE MUSIC" : "YOUTUBE")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.0)
                    .foregroundStyle(.white.opacity(0.72))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.08)))

            Spacer()

            HStack(spacing: 6) {
                GlassIconButton(
                    systemName: "magnifyingglass",
                    help: "AuraPlay Spotlight 検索 (\(vm.launcherHotkey.label) / ⌘F)",
                    isActive: vm.isLauncherVisible
                ) {
                    vm.onOpenSpotlightLauncher?()
                }

                GlassIconButton(
                    systemName: vm.isCurrentTrackSaved ? "heart.fill" : "heart",
                    help: "今の曲を棚へ保存",
                    isActive: vm.isCurrentTrackSaved,
                    activeColor: Color(red: 0.98, green: 0.45, blue: 0.62)
                ) {
                    vm.saveOrUpdateCurrentTrackToShelf()
                }

                GlassIconButton(
                    systemName: "square.on.square",
                    help: "ミニアートウィジェット切替",
                    isActive: vm.windowMode == .miniWidget
                ) {
                    vm.toggleWindowMode()
                }

                GlassIconButton(
                    systemName: "tv",
                    help: "YouTube / YT Music ブラウザを開閉",
                    isActive: vm.showBrowserDrawer
                ) {
                    vm.showBrowserDrawer.toggle()
                }

                GlassIconButton(
                    systemName: vm.alwaysOnTop ? "pin.fill" : "pin",
                    help: "デスクトップ最前面へピン留め",
                    isActive: vm.alwaysOnTop,
                    activeColor: Color(red: 0.46, green: 0.80, blue: 1.0)
                ) {
                    vm.alwaysOnTop.toggle()
                }

                GlassIconButton(
                    systemName: vm.showSettings ? "gearshape.fill" : "gearshape",
                    help: "設定 (⌘,)",
                    isActive: vm.showSettings,
                    activeColor: Color(red: 0.72, green: 0.84, blue: 1.0)
                ) {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.80, blendDuration: 0.18)) {
                        vm.showSettings.toggle()
                    }
                }
            }
        }
    }

    // MARK: - 主役：116x116 1:1 アルバムトップ画像 ＆ 曲名・アーティスト・アルバム名

    private var heroAlbumSection: some View {
        HStack(alignment: .center, spacing: 15) {
            ZStack {
                // ジャケット背後のカラーアンビエント発光
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(vm.primaryGlow.opacity(0.55))
                    .frame(width: 112, height: 112)
                    .blur(radius: 16)
                    .offset(y: 4)

                Image(nsImage: vm.artworkImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(1, contentMode: .fill)
                    .frame(width: 116, height: 116)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .id(vm.currentTitle + vm.currentArtworkURL)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.50), Color.white.opacity(0.10)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: .black.opacity(0.38), radius: 12, y: 6)
            }
            .animation(.spring(response: 0.48, dampingFraction: 0.82), value: vm.currentArtworkURL)
            .animation(.spring(response: 0.48, dampingFraction: 0.82), value: vm.currentTitle)

            VStack(alignment: .leading, spacing: 5) {
                Text(vm.currentTitle.isEmpty ? "再生中の曲なし" : vm.currentTitle)
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(vm.currentArtist.isEmpty ? "YouTube Music" : vm.currentArtist)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(1)

                // YouTube Music アルバム名表示バッジ
                albumBadgeView
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var albumBadgeView: some View {
        let albumText = vm.currentAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
        if !albumText.isEmpty {
            HStack(spacing: 5) {
                Image(systemName: "opticaldisc.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(vm.primaryGlow.opacity(0.95))

                Text(albumText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(vm.primaryGlow.opacity(0.18))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7))
            )
        } else {
            HStack(spacing: 4) {
                Image(systemName: "music.note")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
                Text(vm.isYouTubeMusic ? "YouTube Music シングル／動画" : "YouTube ストリーム")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
                    .lineLimit(1)
            }
            .padding(.top, 2)
        }
    }

    // MARK: - 52本 インタラクティブ波形シークバー ＆ 時刻表示

    private var waveformScrubberSection: some View {
        let progress = vm.duration > 0 ? min(max(vm.currentTime / vm.duration, 0), 1) : (vm.isPlaying ? 1.0 : 0.0)
        return VStack(spacing: 6) {
            WaveformScrubberView(
                bars: vm.waveformBars,
                progress: progress,
                isPlaying: vm.isPlaying,
                accentStart: .white,
                accentEnd: vm.primaryGlow,
                phase: vm.animationPhase
            ) { ratio in
                vm.seek(progress: ratio)
            }
            .frame(height: 28)

            HStack {
                Text(formatTime(vm.currentTime))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.68))

                Spacer()

                if vm.duration > 0 {
                    Text(formatTime(vm.duration))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    Text(vm.isPlaying ? "LIVE" : "--:--")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(vm.isPlaying ? vm.primaryGlow : .white.opacity(0.45))
                }
            }
        }
    }

    // MARK: - トランスポート操作 ＆ ガラス音量バー

    private var transportAndVolumeBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    vm.previousTrack()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(LiquidPressButtonStyle(pressScale: 0.88))

                Button {
                    vm.togglePlayPause()
                } label: {
                    Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: vm.isPlaying ? 0 : 1)
                        .frame(width: 42, height: 42)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.28), Color.white.opacity(0.12)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.36), lineWidth: 1.0))
                        )
                        .shadow(color: vm.primaryGlow.opacity(0.35), radius: 8, y: 2)
                }
                .buttonStyle(LiquidPressButtonStyle(pressScale: 0.88))

                Button {
                    vm.nextTrack()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(LiquidPressButtonStyle(pressScale: 0.88))
            }

            Spacer(minLength: 6)

            // 音量スライダー
            HStack(spacing: 8) {
                Button {
                    vm.toggleMute()
                } label: {
                    Image(systemName: volumeIconName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 18)
                }
                .buttonStyle(.plain)

                GlassCapsuleSlider(value: $vm.volume, accent: vm.secondaryGlow)
                    .frame(width: 98, height: 16)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.08))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7))
            )
        }
    }

    private var volumeIconName: String {
        if vm.volume <= 0.01 { return "speaker.slash.fill" }
        if vm.volume < 0.4 { return "speaker.wave.1.fill" }
        return "speaker.wave.2.fill"
    }

    // MARK: - 下段：YouTube Music 4列 1:1 アルバムアート棚

    private var shelfSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ライブラリ ／ アルバム棚")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.60))

                Spacer()

                Text("\(vm.launcherHotkey.label) 検索 · 右クリック削除")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.38))
            }

            HStack(spacing: 10) {
                ForEach(Array(vm.savedTracks.prefix(4))) { track in
                    ShelfAlbumCard(
                        track: track,
                        thumbnail: vm.shelfThumbnails[track.id],
                        isSelected: vm.activeTrackID == track.id,
                        onSelect: { vm.selectTrack(track) },
                        onDelete: { vm.removeTrack(track) }
                    )
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - 折りたたみ可能 YouTube / YT Music ブラウザドロワー

    private var browserDrawerSection: some View {
        VStack(spacing: 0) {
            Divider().background(Color.white.opacity(0.14))

            HStack(spacing: 6) {
                Button {
                    vm.webController?.webView.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("戻る")

                Button {
                    vm.webController?.webView.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("再読込")

                Button {
                    vm.openQuickSource(isYouTubeMusic: true)
                } label: {
                    Text("YT Music")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)

                Button {
                    vm.openQuickSource(isYouTubeMusic: false)
                } label: {
                    Text("YouTube")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)

                Spacer()

                // 拡大率調整カプセル（⌘- / ⌘0 / ⌘+ でも操作可能）
                HStack(spacing: 4) {
                    Button {
                        vm.zoomOutBrowser()
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("縮小 (⌘-)")

                    Button {
                        vm.resetBrowserZoom()
                    } label: {
                        Text("\(Int((vm.browserZoom * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(minWidth: 34)
                    }
                    .buttonStyle(.plain)
                    .help("標準倍率 65% に戻す (⌘0)")

                    Button {
                        vm.zoomInBrowser()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("拡大 (⌘+)")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7))
                )

                Button {
                    vm.showBrowserDrawer = false
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("ブラウザを閉じる")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.black.opacity(0.24))

            if let controller = vm.webController {
                PersistentWebViewContainer(controller: controller)
                    .frame(height: 360)
            }
        }
    }

    // MARK: - ミニ・アートウィジェットモード（176x176 デスクトップ浮遊枠）

    private var miniWidgetView: some View {
        MiniArtWidgetView(vm: vm, isPreviewMode: isPreviewMode)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - サブコンポーネント

private struct GlassIconButton: View {
    let systemName: String
    let help: String
    var isActive: Bool = false
    var activeColor: Color = .white
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isActive ? activeColor : Color.white.opacity(hovering ? 0.95 : 0.72))
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(isActive ? activeColor.opacity(0.18) : Color.white.opacity(hovering ? 0.14 : 0.08))
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(isActive ? 0.30 : 0.12), lineWidth: 0.7)
                        )
                )
        }
        .buttonStyle(LiquidPressButtonStyle(pressScale: 0.86))
        .help(help)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: hovering)
    }
}

/// 52本インタラクティブ波形シークバー
private struct WaveformScrubberView: View {
    let bars: [Double]
    let progress: Double
    let isPlaying: Bool
    let accentStart: Color
    let accentEnd: Color
    let phase: Double
    let onSeekRatio: (Double) -> Void

    @State private var dragProgress: Double?

    var body: some View {
        GeometryReader { geo in
            let activeProgress = dragProgress ?? progress
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(bars.indices, id: \.self) { idx in
                    let barRatio = Double(idx) / Double(max(1, bars.count - 1))
                    let filled = barRatio <= activeProgress
                    let pulse = isPlaying ? (1.0 + 0.08 * sin(phase * 4.0 + Double(idx) * 0.45)) : 1.0
                    let h = max(5, min(28, bars[idx] * 26 * pulse))

                    Capsule(style: .continuous)
                        .fill(
                            filled
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [accentStart.opacity(0.96), accentEnd.opacity(0.92)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            : AnyShapeStyle(Color.white.opacity(0.22))
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: h)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let r = min(max(value.location.x / max(1, geo.size.width), 0), 1)
                        dragProgress = r
                    }
                    .onEnded { value in
                        let r = min(max(value.location.x / max(1, geo.size.width), 0), 1)
                        dragProgress = nil
                        onSeekRatio(r)
                    }
            )
        }
    }
}

/// ガラス調カプセル音量スライダー
private struct GlassCapsuleSlider: View {
    @Binding var value: Double
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let clamped = min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 5)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.92), accent.opacity(0.88)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(5, w * clamped), height: 5)

                Circle()
                    .fill(.white)
                    .frame(width: 11, height: 11)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: max(0, min(w - 11, w * clamped - 5.5)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let next = min(max(drag.location.x / w, 0), 1)
                        value = next
                    }
            )
        }
    }
}

/// 4列 1:1 アルバムアート棚カード
private struct ShelfAlbumCard: View {
    let track: SavedTrack
    let thumbnail: NSImage?
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack {
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(1, contentMode: .fill)
                    } else {
                        LinearGradient(
                            colors: [
                                Color(nsColor: NSColor(hex: track.fallbackColorHex)).opacity(0.85),
                                Color.black.opacity(0.65)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .overlay(
                            Image(systemName: track.url == "https://music.youtube.com/" ? "music.quarternote.3" : "opticaldisc.fill")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                        )
                    }
                }
                .frame(width: 77, height: 77)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isSelected
                            ? Color.white.opacity(0.85)
                            : Color.white.opacity(hovering ? 0.38 : 0.16),
                            lineWidth: isSelected ? 1.5 : 0.8
                        )
                )
                .shadow(color: isSelected ? Color(nsColor: NSColor(hex: track.fallbackColorHex)).opacity(0.45) : .black.opacity(0.25), radius: 6, y: 3)
                .scaleEffect(hovering ? 1.03 : 1.0)

                Text(track.album.isEmpty ? track.title : track.album)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(isSelected ? 0.95 : 0.72))
                    .lineLimit(1)
                    .frame(width: 77, alignment: .leading)
            }
        }
        .buttonStyle(LiquidPressButtonStyle(pressScale: 0.94))
        .onHover { hovering = $0 }
        .animation(.interpolatingSpring(stiffness: 320, damping: 24), value: hovering)
        .contextMenu {
            Button("この曲を再生") { onSelect() }
            Button("棚から削除", role: .destructive) { onDelete() }
        }
    }
}

/// 176x176 デスクトップ常駐 ミニ・アートウィジェットモード
private struct MiniArtWidgetView: View {
    @ObservedObject var vm: AuraPlayViewModel
    var isPreviewMode: Bool
    @State private var hovering = false

    var body: some View {
        let progress = vm.duration > 0 ? min(max(vm.currentTime / vm.duration, 0), 1) : (vm.isPlaying ? 1.0 : 0.0)
        ZStack {
            Image(nsImage: vm.artworkImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(1, contentMode: .fill)
                .frame(width: 176, height: 176)

            // 下部視認性グラデーションスクリム
            LinearGradient(
                colors: [Color.black.opacity(0.10), Color.black.opacity(0.78)],
                startPoint: .center,
                endPoint: .bottom
            )

            if hovering || isPreviewMode {
                Color.black.opacity(isPreviewMode ? 0.18 : 0.34)
            }

            VStack(spacing: 0) {
                HStack {
                    if !vm.currentAlbum.isEmpty {
                        Text(vm.currentAlbum)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(.ultraThinMaterial))
                    }
                    Spacer()
                    if hovering || isPreviewMode {
                        Button {
                            vm.windowMode = .standard
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.black.opacity(0.45)))
                        }
                        .buttonStyle(.plain)
                        .help("通常カードへ戻す")
                    }
                }
                .padding(10)

                Spacer()

                if hovering || isPreviewMode {
                    HStack(spacing: 12) {
                        Button { vm.previousTrack() } label: {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color.black.opacity(0.42)))
                        }
                        .buttonStyle(.plain)

                        Button { vm.togglePlayPause() } label: {
                            Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(
                                    Circle()
                                        .fill(Color.white.opacity(0.26))
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                                )
                        }
                        .buttonStyle(.plain)

                        Button { vm.nextTrack() } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color.black.opacity(0.42)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.bottom, 8)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(vm.currentTitle)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(vm.currentArtist)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.24))
                            Capsule()
                                .fill(vm.primaryGlow)
                                .frame(width: max(4, geo.size.width * progress))
                        }
                    }
                    .frame(height: 2.5)
                    .padding(.top, 2)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
        .frame(width: 176, height: 176)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.48), Color.white.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: hovering)
    }
}

/// Liquid Glass 設定パネル
private struct SettingsPanelView: View {
    @ObservedObject var vm: AuraPlayViewModel

    var body: some View {
        let zoomNormalizedBinding = Binding<Double>(
            get: { (vm.browserZoom - 0.45) / (1.10 - 0.45) },
            set: { vm.browserZoom = 0.45 + min(max($0, 0), 1) * (1.10 - 0.45) }
        )

        let ambientNormalizedBinding = Binding<Double>(
            get: { (vm.ambientIntensity - 0.2) / 0.8 },
            set: { vm.ambientIntensity = 0.2 + min(max($0, 0), 1) * 0.8 }
        )

        VStack(alignment: .leading, spacing: 11) {
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(vm.secondaryGlow)
                    Text("AuraPlay 設定")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.95))
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.80, blendDuration: 0.18)) {
                        vm.showSettings = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                        Text("戻る")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.14))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                    )
                }
                .buttonStyle(LiquidPressButtonStyle())
            }

            if let toast = vm.statusToast {
                Text(toast)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.94))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(vm.primaryGlow.opacity(0.28)))
            }

            // 1. 外観 & Liquid Glass
            SettingsGlassCard(title: "外観 ＆ Liquid Glass", icon: "sparkles") {
                VStack(spacing: 9) {
                    HStack(spacing: 10) {
                        Text("アンビエント発光の強さ")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.84))
                        Spacer()
                        GlassCapsuleSlider(value: ambientNormalizedBinding, accent: vm.primaryGlow)
                            .frame(width: 96, height: 16)
                        Text("\(Int((vm.ambientIntensity * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.68))
                            .frame(width: 34, alignment: .trailing)
                    }

                    SettingsToggleRow(title: "メニューバーに再生中の曲名を表示", isOn: $vm.showMenuBarTitle, accent: vm.primaryGlow)
                    SettingsToggleRow(title: "デスクトップ最前面へピン留め", isOn: $vm.alwaysOnTop, accent: vm.secondaryGlow)
                }
            }

            // 2. 内蔵ブラウザ拡大率
            SettingsGlassCard(title: "内蔵 YouTube / YT Music ブラウザ", icon: "safari") {
                HStack(spacing: 10) {
                    Text("標準ズーム倍率")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                    Spacer()
                    GlassCapsuleSlider(value: zoomNormalizedBinding, accent: vm.secondaryGlow)
                        .frame(width: 96, height: 16)
                    Text("\(Int((vm.browserZoom * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.76))
                        .frame(width: 34, alignment: .trailing)
                    Button {
                        vm.resetBrowserZoom()
                    } label: {
                        Text("65%")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(LiquidPressButtonStyle())
                }
            }

            // 3. AuraPlay Spotlight ランチャー（ゼロ容量・一気通貫再生）
            SettingsGlassCard(title: "AuraPlay Spotlight ランチャー", icon: "magnifyingglass.circle.fill", badge: "容量消費 0") {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Text("呼出キー")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.84))
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(LauncherHotkeyPreset.allCases) { preset in
                                let selected = vm.launcherHotkey == preset
                                Button {
                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                                        vm.launcherHotkey = preset
                                    }
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                                        .foregroundStyle(.white.opacity(selected ? 0.98 : 0.65))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule()
                                                .fill(selected ? vm.primaryGlow.opacity(0.45) : Color.white.opacity(0.08))
                                                .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.34 : 0.12), lineWidth: 0.7))
                                        )
                                }
                                .buttonStyle(LiquidPressButtonStyle())
                            }
                        }
                    }

                    SettingsToggleRow(title: "曲を選んだらミニプレーヤーも開く", isOn: $vm.openCardOnLauncherPlay, accent: vm.primaryGlow)

                    Text("※ 曲ファイルはローカル保存せずそのままストリーミング再生します")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.54))
                }
            }

            // 4. ショートカット一覧
            HStack(spacing: 8) {
                ShortcutChip(keys: vm.launcherHotkey.label, label: "呼出")
                ShortcutChip(keys: "⌘F", label: "検索")
                ShortcutChip(keys: "⌘,", label: "設定")
                ShortcutChip(keys: "⌘-/+", label: "拡大率")
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct SettingsGlassCard<Content: View>: View {
    let title: String
    let icon: String
    var badge: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.78))
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.90))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                }
            }
            content()
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), Color.white.opacity(0.07)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.8
                        )
                )
        )
    }
}

private struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var accent: Color = Color(red: 0.46, green: 0.80, blue: 1.0)

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                isOn.toggle()
            }
        } label: {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                Spacer()
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(
                            isOn
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [accent.opacity(0.78), accent.opacity(0.48)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            : AnyShapeStyle(Color.white.opacity(0.16))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(isOn ? 0.38 : 0.18), lineWidth: 0.8)
                        )
                    Circle()
                        .fill(.white)
                        .frame(width: 15, height: 15)
                        .shadow(color: .black.opacity(0.32), radius: 2.5, y: 1)
                        .padding(2)
                }
                .frame(width: 34, height: 19)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ShortcutChip: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.60))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.08))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
        )
    }
}
