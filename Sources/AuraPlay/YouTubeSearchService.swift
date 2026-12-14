import Foundation

/// API キー不要で YouTube Music / YouTube から曲・動画候補を高速取得する検索サービス
enum YouTubeSearchService {
    private static let safariUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"

    /// 曲名・動画名・アーティスト名で検索し、最大8件の候補を返す
    static func search(query: String) async -> [SearchResultItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !looksLikeURL(trimmed) else { return [] }

        // 1. プライマリ: YouTube Music Innertube (WEB_REMIX)
        let ytmItems = await searchYouTubeMusic(query: trimmed)
        if !ytmItems.isEmpty {
            return Array(ytmItems.prefix(8))
        }

        // 2. フォールバック: YouTube Web 検索 (ytInitialData)
        let ytItems = await searchYouTubeWeb(query: trimmed)
        return Array(ytItems.prefix(8))
    }

    static func looksLikeURL(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.contains("youtube.com/")
            || lower.contains("youtu.be/")
    }

    // MARK: - YouTube Music Innertube

    private static func searchYouTubeMusic(query: String) async -> [SearchResultItem] {
        guard let url = URL(string: "https://music.youtube.com/youtubei/v1/search?prettyPrint=false") else {
            return []
        }

        let bodyObj: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": "1.20250101.01.00",
                    "hl": "ja",
                    "gl": "JP"
                ]
            ],
            "query": query
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else { return [] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 6
        req.httpBody = bodyData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(safariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return []
            }
            return parseYTMusicJSON(data)
        } catch {
            return []
        }
    }

    private static func parseYTMusicJSON(_ data: Data) -> [SearchResultItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var collected: [SearchResultItem] = []
        var seenIDs = Set<String>()

        func extractText(_ obj: Any?) -> String {
            guard let dict = obj as? [String: Any],
                  let runs = dict["runs"] as? [[String: Any]] else { return "" }
            return runs.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func findVideoID(_ obj: Any) -> String? {
            if let dict = obj as? [String: Any] {
                if let watch = dict["watchEndpoint"] as? [String: Any],
                   let vid = watch["videoId"] as? String, !vid.isEmpty {
                    return vid
                }
                if let vid = dict["videoId"] as? String, !vid.isEmpty {
                    return vid
                }
                for value in dict.values {
                    if let found = findVideoID(value) { return found }
                }
            } else if let arr = obj as? [Any] {
                for item in arr {
                    if let found = findVideoID(item) { return found }
                }
            }
            return nil
        }

        func parseRenderer(_ renderer: [String: Any]) -> SearchResultItem? {
            guard let videoID = findVideoID(renderer), !seenIDs.contains(videoID) else { return nil }

            let flexCols = renderer["flexColumns"] as? [[String: Any]] ?? []
            var columnTexts: [String] = []
            for col in flexCols {
                let inner = col["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any]
                let text = extractText(inner?["text"])
                if !text.isEmpty {
                    columnTexts.append(text)
                }
            }
            guard let title = columnTexts.first, !title.isEmpty else { return nil }

            let subLine = columnTexts.count >= 2 ? columnTexts[1] : ""
            let parts = subLine.split(separator: "•").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

            var isSong = true
            var artist = ""
            var album = ""
            var durationText = ""

            var metaParts = parts
            if let first = metaParts.first {
                let lower = first.lowercased()
                if first == "曲" || lower == "song" {
                    isSong = true
                    metaParts.removeFirst()
                } else if first == "動画" || lower == "video" {
                    isSong = false
                    metaParts.removeFirst()
                }
            }

            if !metaParts.isEmpty {
                artist = metaParts[0]
            }
            for seg in metaParts.dropFirst() {
                if isDurationFormat(seg) {
                    durationText = seg
                } else if !isViewsOrYear(seg) && album.isEmpty {
                    album = seg
                }
            }

            let thumbRenderer = (renderer["thumbnail"] as? [String: Any])?["musicThumbnailRenderer"] as? [String: Any]
            let thumbs = (thumbRenderer?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]] ?? []
            let rawThumb = thumbs.last?["url"] as? String ?? "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
            let finalThumb = upgradeThumbURL(rawThumb, videoID: videoID)

            seenIDs.insert(videoID)
            return SearchResultItem(
                id: videoID,
                title: title,
                artist: artist.isEmpty ? (isSong ? "YouTube Music" : "YouTube") : artist,
                album: album,
                durationText: durationText,
                isSong: isSong,
                thumbnailURL: finalThumb
            )
        }

        func walk(_ node: Any) {
            if collected.count >= 10 { return }
            if let dict = node as? [String: Any] {
                if let renderer = dict["musicResponsiveListItemRenderer"] as? [String: Any],
                   let item = parseRenderer(renderer) {
                    collected.append(item)
                }
                for value in dict.values {
                    walk(value)
                    if collected.count >= 10 { return }
                }
            } else if let arr = node as? [Any] {
                for elem in arr {
                    walk(elem)
                    if collected.count >= 10 { return }
                }
            }
        }

        walk(root)
        return collected
    }

    // MARK: - YouTube Web Fallback

    private static func searchYouTubeWeb(query: String) async -> [SearchResultItem] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://www.youtube.com/results?search_query=\(encoded)") else {
            return []
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue(safariUA, forHTTPHeaderField: "User-Agent")
        req.setValue("ja,en-US;q=0.9", forHTTPHeaderField: "Accept-Language")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return []
            }
            guard let html = String(data: data, encoding: .utf8) else { return [] }
            return parseYTWebHTML(html)
        } catch {
            return []
        }
    }

    private static func parseYTWebHTML(_ html: String) -> [SearchResultItem] {
        let marker = "var ytInitialData = "
        guard let startRange = html.range(of: marker) else { return [] }
        let after = html[startRange.upperBound...]
        guard let endRange = after.range(of: ";</script>") else { return [] }
        let jsonStr = String(after[..<endRange.lowerBound])
        guard let jsonData = jsonStr.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) else { return [] }

        var results: [SearchResultItem] = []
        var seen = Set<String>()

        func joinRuns(_ obj: Any?) -> String {
            guard let dict = obj as? [String: Any],
                  let runs = dict["runs"] as? [[String: Any]] else { return "" }
            return runs.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func walk(_ node: Any) {
            if results.count >= 8 { return }
            if let dict = node as? [String: Any] {
                if let vr = dict["videoRenderer"] as? [String: Any],
                   let vid = vr["videoId"] as? String, !vid.isEmpty, !seen.contains(vid) {
                    let title = joinRuns(vr["title"])
                    if !title.isEmpty {
                        let owner = joinRuns(vr["ownerText"])
                        let dur = (vr["lengthText"] as? [String: Any])?["simpleText"] as? String ?? ""
                        let thumbs = (vr["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]] ?? []
                        let rawThumb = thumbs.last?["url"] as? String ?? "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
                        seen.insert(vid)
                        results.append(
                            SearchResultItem(
                                id: vid,
                                title: title,
                                artist: owner.isEmpty ? "YouTube" : owner,
                                album: "",
                                durationText: dur,
                                isSong: false,
                                thumbnailURL: rawThumb
                            )
                        )
                    }
                }
                for val in dict.values {
                    walk(val)
                    if results.count >= 8 { return }
                }
            } else if let arr = node as? [Any] {
                for item in arr {
                    walk(item)
                    if results.count >= 8 { return }
                }
            }
        }

        walk(root)
        return results
    }

    // MARK: - Helpers

    private static func upgradeThumbURL(_ raw: String, videoID: String) -> String {
        if raw.contains("lh3.googleusercontent.com") || raw.contains("yt3.ggpht.com") || raw.contains("yt3.googleusercontent.com") {
            if let range = raw.range(of: #"=w\d+-h\d+[^\s]*"#, options: .regularExpression) {
                return raw.replacingCharacters(in: range, with: "=w180-h180-l90-rj")
            }
        }
        return raw.isEmpty ? "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg" : raw
    }

    private static func isDurationFormat(_ s: String) -> Bool {
        let parts = s.split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    private static func isViewsOrYear(_ s: String) -> Bool {
        let lower = s.lowercased()
        if s.range(of: #"^\d{4}$"#, options: .regularExpression) != nil { return true }
        return lower.contains("回視聴") || lower.contains("views") || lower.contains("plays") || lower.contains("視聴")
    }
}
