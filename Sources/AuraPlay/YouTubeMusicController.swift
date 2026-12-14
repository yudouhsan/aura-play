import AppKit
import SwiftUI
import WebKit

/// 単体完結 WKWebView により YouTube / YouTube Music をバックグラウンド継続再生するエンジン
@MainActor
final class YouTubeMusicController: NSObject, ObservableObject {
    let webView: WKWebView

    private var backgroundHostWindow: NSWindow
    private var pollTimer: Timer?
    private var sleepActivity: NSObjectProtocol?
    private var desiredVolume: Double = 0.72
    private var desiredPageZoom: Double = 0.65

    var currentPageZoom: Double { desiredPageZoom }

    var onSnapshotUpdate: ((PlayerSnapshot) -> Void)?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true

        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        let userContentController = WKUserContentController()
        let observerScript = WKUserScript(
            source: Self.bootstrapJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        userContentController.addUserScript(observerScript)
        config.userContentController = userContentController

        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 300), configuration: config)
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"
        view.allowsMagnification = false
        view.pageZoom = CGFloat(desiredPageZoom)
        self.webView = view

        // ドロワーを閉じても YouTube / YouTube Music の音声が停止しないための透明 1x1 ホストウィンドウ
        let host = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        host.isReleasedWhenClosed = false
        host.alphaValue = 0.0
        host.ignoresMouseEvents = true
        host.canHide = false
        host.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        host.contentView = view
        host.orderBack(nil)
        self.backgroundHostWindow = host

        super.init()

        view.navigationDelegate = self
        view.uiDelegate = self
        userContentController.add(self, name: "auraPlayerState")

        startPolling()
    }

    func updateSleepAssertion(isPlaying: Bool) {
        if isPlaying {
            if sleepActivity == nil {
                sleepActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep],
                    reason: "AuraPlay Audio Playback"
                )
            }
        } else {
            if let sleepActivity {
                ProcessInfo.processInfo.endActivity(sleepActivity)
                self.sleepActivity = nil
            }
        }
    }

    /// ブラウザドロワーを閉じた時、WebView を安全に透明バックグラウンドホストへ退避させる
    func forceMoveToBackgroundHost() {
        guard webView.superview !== backgroundHostWindow.contentView else { return }
        webView.removeFromSuperview()
        backgroundHostWindow.contentView = webView
        webView.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        backgroundHostWindow.orderBack(nil)
    }

    func loadURL(_ urlString: String) {
        let cleaned = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        let finalURLString: String
        if cleaned.lowercased().hasPrefix("http://") || cleaned.lowercased().hasPrefix("https://") {
            finalURLString = cleaned
        } else {
            finalURLString = "https://" + cleaned
        }

        guard let url = URL(string: finalURLString) else { return }
        webView.load(URLRequest(url: url))
    }

    /// YouTube Music でのキーワード検索 URL を開く（⌘F / ⌥⌘M ブラウザ検索用）
    func searchYouTubeMusic(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // URL が直接入力された場合はそのまま読み込む
        if trimmed.contains("youtube.com/") || trimmed.contains("youtu.be/") || trimmed.hasPrefix("http") {
            loadURL(trimmed)
            return
        }

        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            loadURL("https://music.youtube.com/search?q=\(encoded)")
        }
    }

    func play() {
        runActionJS("window.__auraPlay && window.__auraPlay();")
    }

    func pause() {
        runActionJS("window.__auraPause && window.__auraPause();")
    }

    func togglePlayPause() {
        runActionJS("window.__auraToggle && window.__auraToggle();")
    }

    func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        runActionJS("window.__auraSeek && window.__auraSeek(\(clamped));")
    }

    func setVolume(_ value: Double) {
        desiredVolume = min(max(value, 0.0), 1.0)
        runActionJS("window.__auraSetVolume && window.__auraSetVolume(\(desiredVolume));")
    }

    func setPageZoom(_ zoom: Double) {
        let clamped = min(max(zoom, 0.45), 1.10)
        desiredPageZoom = clamped
        webView.pageZoom = CGFloat(clamped)
    }

    func nextTrack() {
        runActionJS("window.__auraNext && window.__auraNext();")
    }

    func previousTrack() {
        runActionJS("window.__auraPrev && window.__auraPrev();")
    }

    func pollNow() {
        webView.evaluateJavaScript("window.__auraPoll && window.__auraPoll();", completionHandler: nil)
    }

    /// 内蔵ブラウザで開いている YouTube Music / YouTube ページ上の楽曲を最大40件抽出する
    func extractVisibleTracksForSpotlight() async -> [SearchResultItem] {
        guard let jsonString = (try? await webView.evaluateJavaScript(Self.extractVisibleTracksJS)) as? String,
              let data = jsonString.data(using: .utf8),
              let rawList = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        return rawList.compactMap { dict in
            guard let id = dict["id"] as? String, !id.isEmpty,
                  let title = dict["title"] as? String, !title.isEmpty else {
                return nil
            }
            return SearchResultItem(
                id: id,
                title: title,
                artist: dict["artist"] as? String ?? "YouTube Music",
                album: dict["album"] as? String ?? "",
                durationText: dict["duration"] as? String ?? "",
                isSong: dict["isSong"] as? Bool ?? true,
                thumbnailURL: dict["thumbnail"] as? String ?? ""
            )
        }
    }

    private static let extractVisibleTracksJS: String = """
    (() => {
      try {
        const out = [];
        const seen = new Set();
        const extractVid = (href) => {
          if (!href) return '';
          const m = href.match(/[?&]v=([A-Za-z0-9_-]{11})/);
          return m ? m[1] : '';
        };
        const upgradeThumb = (src, vid) => {
          if (!src) return vid ? `https://i.ytimg.com/vi/${vid}/hqdefault.jpg` : '';
          if (src.includes('lh3.googleusercontent.com') || src.includes('yt3.googleusercontent.com')) {
            return src.replace(/=w\\d+-h\\d+[^\\s]*/i, '=w240-h240-l90-rj');
          }
          return src;
        };

        const ytmRows = document.querySelectorAll('ytmusic-responsive-list-item-renderer, ytmusic-two-row-item-renderer');
        for (const row of ytmRows) {
          if (out.length >= 40) break;
          const link = row.querySelector('a[href*="watch?v="]');
          const vid = extractVid(link?.getAttribute('href') || '');
          if (!vid || seen.has(vid)) continue;
          const title = (row.querySelector('.title')?.textContent || link?.textContent || '').trim();
          if (!title) continue;
          const artist = (row.querySelector('.secondary-flex-columns a, .subtitle a')?.textContent || 'YouTube Music').trim();
          const album = (row.querySelector('.secondary-flex-columns a[href*="browse/MPREb_"]')?.textContent || '').trim();
          const dur = (row.querySelector('.fixed-column')?.textContent || '').trim();
          const img = row.querySelector('img')?.src || '';
          seen.add(vid);
          out.push({
            id: vid,
            title,
            artist,
            album,
            duration: /^\\d+:\\d{2}/.test(dur) ? dur : '',
            isSong: location.hostname.includes('music.youtube.com'),
            thumbnail: upgradeThumb(img, vid)
          });
        }

        if (out.length === 0) {
          const ytCards = document.querySelectorAll('ytd-playlist-video-renderer, ytd-video-renderer, ytd-compact-video-renderer');
          for (const card of ytCards) {
            if (out.length >= 40) break;
            const link = card.querySelector('a#video-title, a[href*="watch?v="]');
            const vid = extractVid(link?.getAttribute('href') || '');
            if (!vid || seen.has(vid)) continue;
            const title = (link?.textContent || '').trim();
            if (!title) continue;
            const artist = (card.querySelector('#channel-name a, .ytd-channel-name')?.textContent || 'YouTube').trim();
            const img = card.querySelector('img')?.src || '';
            seen.add(vid);
            out.push({
              id: vid,
              title,
              artist,
              album: '',
              duration: '',
              isSong: false,
              thumbnail: upgradeThumb(img, vid)
            });
          }
        }
        return JSON.stringify(out);
      } catch (_) {
        return '[]';
      }
    })();
    """

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollNow()
            }
        }
    }

    private func runActionJS(_ script: String) {
        webView.evaluateJavaScript(script) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.pollNow()
            }
        }
    }

    // YouTube / YouTube Music 両対応：曲名・アーティスト・アルバム名・ジャケットURL・シーク・操作を統合する JS
    private static let bootstrapJS: String = """
    (() => {
      if (window.__auraInstalled) return;
      window.__auraInstalled = true;
      window.__auraDesiredVolume = 0.72;

      const pickVideo = () => {
        const vids = Array.from(document.querySelectorAll('video, audio'));
        if (!vids.length) return null;
        return vids.find(v => !v.paused && v.readyState > 0) || vids.find(v => v.duration > 0) || vids[0];
      };

      const upgradeArtworkUrl = (raw) => {
        if (!raw) return '';
        if (raw.includes('lh3.googleusercontent.com') || raw.includes('yt3.ggpht.com')) {
          return raw.replace(/=w\\d+-h\\d+[^\\s]*/i, '=w544-h544-l90-rj').replace(/=s\\d+[^\\s]*/i, '=s544-l90-rj');
        }
        return raw;
      };

      const pickMetadata = () => {
        const isYTM = location.hostname.includes('music.youtube.com');
        const ms = navigator.mediaSession && navigator.mediaSession.metadata;

        let title = (ms && ms.title) ? ms.title : '';
        let artist = (ms && ms.artist) ? ms.artist : '';
        let album = (ms && ms.album) ? ms.album : '';
        let artwork = '';

        if (ms && ms.artwork && ms.artwork.length) {
          const sorted = [...ms.artwork].sort((a, b) => {
            const sa = parseInt((a.sizes || '0').split('x')[0], 10) || 0;
            const sb = parseInt((b.sizes || '0').split('x')[0], 10) || 0;
            return sb - sa;
          });
          artwork = sorted[0]?.src || '';
        }

        if (isYTM) {
          if (!title) {
            title = document.querySelector('ytmusic-player-bar .title')?.textContent?.trim() || '';
          }
          const byline = document.querySelector('ytmusic-player-bar .byline');
          if (byline) {
            if (!artist) {
              artist = byline.querySelector('a[href^="channel/"], a[href*="browse/UC"], a')?.textContent?.trim() || '';
            }
            if (!album) {
              const albumAnchor = byline.querySelector('a[href*="browse/MPREb_"]');
              if (albumAnchor) {
                album = albumAnchor.textContent.trim();
              } else {
                const segments = (byline.textContent || '')
                  .split('•')
                  .map(s => s.trim())
                  .filter(Boolean);
                if (segments.length >= 2) {
                  const candidate = segments[1];
                  if (!/^\\d{4}$/.test(candidate) && !/views|回視聴|plays/i.test(candidate)) {
                    album = candidate;
                  }
                }
              }
            }
          }
          if (!artwork) {
            artwork = document.querySelector('ytmusic-player-bar img.image')?.src
              || document.querySelector('#song-image img')?.src
              || '';
          }
        } else {
          if (!title) {
            title = document.querySelector('h1.ytd-watch-metadata yt-formatted-string, #title h1')?.textContent?.trim()
              || document.title.replace(/\\s*-\\s*YouTube$/i, '').trim();
          }
          if (!artist) {
            artist = document.querySelector('#owner #channel-name a')?.textContent?.trim() || 'YouTube';
          }
        }

        artwork = upgradeArtworkUrl(artwork);
        return { title, artist, album, artwork, isYTM };
      };

      window.__auraPoll = () => {
        try {
          const v = pickVideo();
          const meta = pickMetadata();
          if (v && typeof window.__auraDesiredVolume === 'number') {
            if (Math.abs(v.volume - window.__auraDesiredVolume) > 0.03) {
              v.volume = window.__auraDesiredVolume;
            }
          }
          const payload = {
            playing: Boolean(v && !v.paused && !v.ended && v.readyState >= 2),
            hasMediaElement: Boolean(v),
            currentTime: v && isFinite(v.currentTime) ? v.currentTime : 0,
            duration: v && isFinite(v.duration) ? v.duration : 0,
            title: meta.title || '',
            artist: meta.artist || '',
            album: meta.album || '',
            artworkURL: meta.artwork || '',
            pageURL: location.href || '',
            isYouTubeMusic: meta.isYTM
          };
          window.webkit?.messageHandlers?.auraPlayerState?.postMessage(payload);
        } catch (_) {}
      };

      window.__auraPlay = () => {
        const ytmBtn = document.querySelector('ytmusic-player-bar #play-pause-button');
        const v = pickVideo();
        if (ytmBtn && (!v || v.paused)) { ytmBtn.click(); return; }
        v?.play?.();
      };

      window.__auraPause = () => {
        const ytmBtn = document.querySelector('ytmusic-player-bar #play-pause-button');
        const v = pickVideo();
        if (ytmBtn && v && !v.paused) { ytmBtn.click(); return; }
        v?.pause?.();
      };

      window.__auraToggle = () => {
        const ytmBtn = document.querySelector('ytmusic-player-bar #play-pause-button');
        if (ytmBtn) { ytmBtn.click(); return; }
        const ytBtn = document.querySelector('.ytp-play-button');
        if (ytBtn) { ytBtn.click(); return; }
        const v = pickVideo();
        if (v) { v.paused ? v.play() : v.pause(); }
      };

      window.__auraSeek = (sec) => {
        const v = pickVideo();
        if (v && isFinite(v.duration) && v.duration > 0) {
          v.currentTime = Math.max(0, Math.min(sec, v.duration));
        }
      };

      window.__auraSetVolume = (vol) => {
        const clamped = Math.max(0, Math.min(1, vol));
        window.__auraDesiredVolume = clamped;
        document.querySelectorAll('video, audio').forEach(v => {
          v.volume = clamped;
          v.muted = (clamped <= 0.001);
        });
      };

      window.__auraNext = () => {
        const btn = document.querySelector('ytmusic-player-bar .next-button, .ytp-next-button');
        if (btn) btn.click();
      };

      window.__auraPrev = () => {
        const v = pickVideo();
        if (v && v.currentTime > 4) { v.currentTime = 0; return; }
        const btn = document.querySelector('ytmusic-player-bar .previous-button, .ytp-prev-button');
        if (btn) btn.click(); else history.back();
      };

      setTimeout(window.__auraPoll, 300);
    })();
    """
}

extension YouTubeMusicController: WKScriptMessageHandler {
    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        MainActor.assumeIsolated {
            guard message.name == "auraPlayerState",
                  let dict = message.body as? [String: Any] else { return }

            let snapshot = PlayerSnapshot(
                playing: dict["playing"] as? Bool ?? false,
                hasMediaElement: dict["hasMediaElement"] as? Bool ?? false,
                currentTime: dict["currentTime"] as? Double ?? 0,
                duration: dict["duration"] as? Double ?? 0,
                title: dict["title"] as? String ?? "",
                artist: dict["artist"] as? String ?? "",
                album: dict["album"] as? String ?? "",
                artworkURL: dict["artworkURL"] as? String ?? "",
                pageURL: dict["pageURL"] as? String ?? "",
                isYouTubeMusic: dict["isYouTubeMusic"] as? Bool ?? false
            )

            self.onSnapshotUpdate?(snapshot)
        }
    }
}

extension YouTubeMusicController: WKNavigationDelegate, WKUIDelegate {
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            self.setVolume(self.desiredVolume)
            self.webView.pageZoom = CGFloat(self.desiredPageZoom)
            self.pollNow()
        }
    }

    nonisolated func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        MainActor.assumeIsolated {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}

/// ブラウザドロワー表示時に WKWebView をマウントし、非表示時は透明ホスト窓へ戻すコンテナ
@MainActor
struct PersistentWebViewContainer: NSViewRepresentable {
    let controller: YouTubeMusicController

    func makeNSView(context: Context) -> NSView {
        let host = NSView(frame: .zero)
        attachWebView(to: host)
        return host
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        attachWebView(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        // dismantle はドロワーが閉じられるタイミングでも呼ばれるため安全にバックグラウンド退避させる
    }

    private func attachWebView(to container: NSView) {
        let webView = controller.webView
        webView.pageZoom = CGFloat(controller.currentPageZoom)
        if webView.superview !== container {
            webView.removeFromSuperview()
            webView.frame = container.bounds
            webView.autoresizingMask = [.width, .height]
            container.addSubview(webView)
        }
    }
}
