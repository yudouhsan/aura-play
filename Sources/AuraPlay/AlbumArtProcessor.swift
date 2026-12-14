import AppKit
import CoreGraphics
import SwiftUI

/// アルバムアートの取得・YouTube Music高解像度化・黒帯カット1:1クロップ・アンビエント色抽出を行うプロセッサ
@MainActor
final class AlbumArtProcessor {
    static let shared = AlbumArtProcessor()

    struct ProcessedArt: @unchecked Sendable {
        let squareImage: NSImage
        let primaryGlow: Color
        let secondaryGlow: Color
        let primaryNSColor: NSColor
        let secondaryNSColor: NSColor
    }

    private var cache: [String: ProcessedArt] = [:]
    private var inFlightTasks: [String: Task<ProcessedArt?, Never>] = [:]

    private init() {}

    /// Googleusercontent URL のサイズ指定を =w544-h544 に引き上げる（YouTube Music アルバム高画質化）
    static func normalizedArtworkURLString(_ raw: String, videoID: String?) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if trimmed.contains("lh3.googleusercontent.com") || trimmed.contains("yt3.ggpht.com") {
                if let range = trimmed.range(of: #"=w\d+-h\d+[^\s]*"#, options: .regularExpression) {
                    return trimmed.replacingCharacters(in: range, with: "=w544-h544-l90-rj")
                }
                if let range = trimmed.range(of: #"=s\d+[^\s]*"#, options: .regularExpression) {
                    return trimmed.replacingCharacters(in: range, with: "=s544-l90-rj")
                }
                if !trimmed.contains("=") {
                    return trimmed + "=w544-h544-l90-rj"
                }
            }
            return trimmed
        }

        if let videoID, !videoID.isEmpty {
            return "https://i.ytimg.com/vi/\(videoID)/maxresdefault.jpg"
        }
        return ""
    }

    /// キャッシュ取得または非同期取得＆1:1加工を実行
    func loadProcessedArt(rawURL: String, videoID: String?) async -> ProcessedArt? {
        let resolvedURL = Self.normalizedArtworkURLString(rawURL, videoID: videoID)
        guard !resolvedURL.isEmpty else { return nil }

        if let cached = cache[resolvedURL] {
            return cached
        }
        if let existingTask = inFlightTasks[resolvedURL] {
            return await existingTask.value
        }

        let task = Task<ProcessedArt?, Never> { [weak self] in
            var candidateURLs: [String] = [resolvedURL]
            if let videoID, !videoID.isEmpty {
                let hq = "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg"
                let mq = "https://i.ytimg.com/vi/\(videoID)/mqdefault.jpg"
                if !candidateURLs.contains(hq) { candidateURLs.append(hq) }
                if !candidateURLs.contains(mq) { candidateURLs.append(mq) }
            }

            for urlStr in candidateURLs {
                guard let url = URL(string: urlStr) else { continue }
                do {
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 8
                    let (data, response) = try await URLSession.shared.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        continue
                    }
                    // YouTube maxresdefault が存在しない場合は極小ダミーが返ることがあるためサイズを確認
                    if let nsImage = NSImage(data: data),
                       let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
                       cgImage.width >= 180, cgImage.height >= 120 {
                        let processed = Self.processCGImage(cgImage)
                        self?.cache[resolvedURL] = processed
                        return processed
                    }
                } catch {
                    continue
                }
            }
            return nil
        }

        inFlightTasks[resolvedURL] = task
        let result = await task.value
        inFlightTasks[resolvedURL] = nil
        return result
    }

    /// 黒帯レターボックス自動検出トリミング + 1:1 正方形クロップ + ドミナント2色抽出
    static func processCGImage(_ source: CGImage) -> ProcessedArt {
        let cropped = cropBlackBarsAndSquare(source)
        let targetSide = min(max(cropped.width, 256), 544)
        let squareImage = NSImage(cgImage: cropped, size: NSSize(width: targetSide, height: targetSide))
        let (c1, c2) = extractAmbientColors(from: cropped)

        return ProcessedArt(
            squareImage: squareImage,
            primaryGlow: Color(nsColor: c1),
            secondaryGlow: Color(nsColor: c2),
            primaryNSColor: c1,
            secondaryNSColor: c2
        )
    }

    /// 16:9 / 4:3 サムネイルの上下・左右の黒帯を検出し、中心の 1:1 正方形を切り抜く
    private static func cropBlackBarsAndSquare(_ source: CGImage) -> CGImage {
        let w = source.width
        let h = source.height
        guard w > 16, h > 16 else { return source }

        // 縮小バッファに描画して上下黒帯をスキャン
        let sampleW = 96
        let sampleH = 96
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = ctx.data else {
            return centerSquareCrop(source)
        }

        ctx.interpolationQuality = .medium
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
        let ptr = data.bindMemory(to: UInt8.self, capacity: sampleW * sampleH * 4)

        func rowIsBlack(_ y: Int) -> Bool {
            var brightCount = 0
            for x in stride(from: 4, to: sampleW - 4, by: 2) {
                let offset = (y * sampleW + x) * 4
                let r = Int(ptr[offset])
                let g = Int(ptr[offset + 1])
                let b = Int(ptr[offset + 2])
                if r + g + b > 42 {
                    brightCount += 1
                }
            }
            return brightCount <= 2
        }

        // CoreGraphics のメモリ上は y=0 が下端（あるいは top-down で同じ対称判定）
        var trimStart = 0
        let maxTrim = Int(Double(sampleH) * 0.24)
        while trimStart < maxTrim && rowIsBlack(trimStart) {
            trimStart += 1
        }
        var trimEnd = sampleH - 1
        while trimEnd > sampleH - 1 - maxTrim && rowIsBlack(trimEnd) {
            trimEnd -= 1
        }

        let validHeightRatio = Double(max(16, trimEnd - trimStart + 1)) / Double(sampleH)
        let trimStartRatio = Double(trimStart) / Double(sampleH)

        let activeRect: CGRect
        if validHeightRatio < 0.94 && validHeightRatio > 0.48 {
            // 上下の黒帯を除去した有効領域（CoreGraphics bottom-up 座標と CGImage.cropping top-down の両立のため対称チェック）
            let insetY = Int(Double(h) * min(trimStartRatio, Double(sampleH - 1 - trimEnd) / Double(sampleH)))
            let cleanY = min(max(0, insetY), h / 4)
            let cleanH = max(16, h - cleanY * 2)
            activeRect = CGRect(x: 0, y: cleanY, width: w, height: cleanH)
        } else {
            activeRect = CGRect(x: 0, y: 0, width: w, height: h)
        }

        let side = min(activeRect.width, activeRect.height)
        let cropRect = CGRect(
            x: activeRect.midX - side / 2.0,
            y: activeRect.midY - side / 2.0,
            width: side,
            height: side
        ).integral

        return source.cropping(to: cropRect) ?? centerSquareCrop(source)
    }

    private static func centerSquareCrop(_ source: CGImage) -> CGImage {
        let w = source.width
        let h = source.height
        let side = min(w, h)
        let rect = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
        return source.cropping(to: rect) ?? source
    }

    /// ジャケット画像からアンビエント光彩用の鮮やかな 2 色を抽出する
    private static func extractAmbientColors(from cgImage: CGImage) -> (NSColor, NSColor) {
        let grid = 24
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: grid,
            height: grid,
            bitsPerComponent: 8,
            bytesPerRow: grid * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = ctx.data else {
            return (NSColor(calibratedRed: 0.37, green: 0.62, blue: 1.0, alpha: 1.0),
                    NSColor(calibratedRed: 0.88, green: 0.42, blue: 0.68, alpha: 1.0))
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: grid, height: grid))
        let ptr = data.bindMemory(to: UInt8.self, capacity: grid * grid * 4)

        struct Bucket {
            var count: Double = 0
            var rSum: Double = 0
            var gSum: Double = 0
            var bSum: Double = 0
        }

        // 12個の色相バケットで鮮やかな主色を順位付け
        var buckets = Array(repeating: Bucket(), count: 12)
        var fallbackRSum = 0.0, fallbackGSum = 0.0, fallbackBSum = 0.0, fallbackCount = 0.0

        for i in 0..<(grid * grid) {
            let offset = i * 4
            let a = Double(ptr[offset + 3]) / 255.0
            guard a > 0.2 else { continue }
            let r = min(1.0, Double(ptr[offset]) / 255.0 / a)
            let g = min(1.0, Double(ptr[offset + 1]) / 255.0 / a)
            let b = min(1.0, Double(ptr[offset + 2]) / 255.0 / a)

            fallbackRSum += r; fallbackGSum += g; fallbackBSum += b; fallbackCount += 1

            let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, alpha: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &v, alpha: &alpha)

            // 暗すぎる黒や飛びすぎた白を除外しつつ彩度重み付け
            if v > 0.16 && v < 0.96 && s > 0.18 {
                let weight = Double(s) * Double(0.4 + v * 0.6)
                let idx = Int(h * 12.0) % 12
                buckets[idx].count += weight
                buckets[idx].rSum += r * weight
                buckets[idx].gSum += g * weight
                buckets[idx].bSum += b * weight
            }
        }

        let sorted = buckets.enumerated()
            .filter { $0.element.count > 0.1 }
            .sorted { $0.element.count > $1.element.count }

        func normalizeGlow(_ r: Double, _ g: Double, _ b: Double) -> NSColor {
            let base = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, alpha: CGFloat = 0
            base.getHue(&h, saturation: &s, brightness: &v, alpha: &alpha)
            return NSColor(
                hue: h,
                saturation: min(max(s, 0.42), 0.82),
                brightness: min(max(v, 0.58), 0.90),
                alpha: 1.0
            )
        }

        if let first = sorted.first {
            let b1 = first.element
            let c1 = normalizeGlow(b1.rSum / b1.count, b1.gSum / b1.count, b1.bSum / b1.count)
            // 2色目は色相が少し離れたバケットを優先選択
            let second = sorted.dropFirst().first(where: { abs($0.offset - first.offset) >= 2 }) ?? sorted.dropFirst().first
            if let second {
                let b2 = second.element
                let c2 = normalizeGlow(b2.rSum / b2.count, b2.gSum / b2.count, b2.bSum / b2.count)
                return (c1, c2)
            } else {
                var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, alpha: CGFloat = 0
                c1.getHue(&h, saturation: &s, brightness: &v, alpha: &alpha)
                let shifted = NSColor(hue: (h + 0.12).truncatingRemainder(dividingBy: 1.0), saturation: s, brightness: v, alpha: 1.0)
                return (c1, shifted)
            }
        }

        if fallbackCount > 0 {
            let avg = normalizeGlow(fallbackRSum / fallbackCount, fallbackGSum / fallbackCount, fallbackBSum / fallbackCount)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, alpha: CGFloat = 0
            avg.getHue(&h, saturation: &s, brightness: &v, alpha: &alpha)
            let secondary = NSColor(hue: (h + 0.14).truncatingRemainder(dividingBy: 1.0), saturation: max(0.35, s), brightness: max(0.65, v), alpha: 1.0)
            return (avg, secondary)
        }

        return (NSColor(srgbRed: 0.36, green: 0.62, blue: 0.98, alpha: 1.0),
                NSColor(srgbRed: 0.85, green: 0.44, blue: 0.72, alpha: 1.0))
    }

    /// プレビュー・初期フォールバック用の美しい 1:1 グラデーションジャケット（Modal Soul / Twilight 風）を生成
    static func makeAtmosphericSampleArtwork(primaryHex: String = "#E06D94", secondaryHex: String = "#3B82F6", side: CGFloat = 400) -> NSImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let px = Int(side)
        guard let ctx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: px * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(size: NSSize(width: side, height: side))
        }

        let c1 = NSColor(hex: primaryHex).cgColor
        let c2 = NSColor(hex: secondaryHex).cgColor
        let deep = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.15, alpha: 1.0).cgColor

        if let bg = CGGradient(colorsSpace: colorSpace, colors: [deep, c2, c1] as CFArray, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
        }

        // オーガニックなトワイライトの光彩（中心から滑らかに減衰）
        let center = CGPoint(x: side * 0.54, y: side * 0.52)
        if let sunGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor(srgbRed: 1.0, green: 0.92, blue: 0.78, alpha: 0.90).cgColor,
                NSColor(srgbRed: 0.98, green: 0.48, blue: 0.62, alpha: 0.42).cgColor,
                NSColor(srgbRed: 0.25, green: 0.35, blue: 0.90, alpha: 0.0).cgColor
            ] as CFArray,
            locations: [0.0, 0.42, 1.0]
        ) {
            ctx.drawRadialGradient(
                sunGrad,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: side * 0.48,
                options: [.drawsBeforeStartLocation]
            )
        }

        // 微細なレコード同心円ライン（アート表現）
        ctx.setLineWidth(1.1)
        for radiusFactor in [0.18, 0.27, 0.36, 0.45] {
            let r = side * radiusFactor
            ctx.setStrokeColor(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.13).cgColor)
            ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }

        guard let cg = ctx.makeImage() else {
            return NSImage(size: NSSize(width: side, height: side))
        }
        return NSImage(cgImage: cg, size: NSSize(width: side, height: side))
    }

    /// メニューバー常駐 Live Pill 用イメージ（角丸16x16ptアートワーク + 5本アニメ波形バー）を生成
    static func buildMenuBarPillImage(
        artwork: NSImage?,
        isPlaying: Bool,
        phase: Double,
        accentColor: NSColor?
    ) -> NSImage {
        let size = NSSize(width: 40, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            // 1. 左側 16x16 角丸ジャケットサムネイル
            let artRect = NSRect(x: 1, y: 1, width: 16, height: 16)
            NSGraphicsContext.saveGraphicsState()
            let clip = NSBezierPath(roundedRect: artRect, xRadius: 4, yRadius: 4)
            clip.addClip()

            if let artwork {
                artwork.draw(in: artRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            } else {
                let fallback = NSGradient(
                    starting: NSColor(srgbRed: 0.28, green: 0.56, blue: 0.96, alpha: 1.0),
                    ending: NSColor(srgbRed: 0.78, green: 0.42, blue: 0.85, alpha: 1.0)
                )
                fallback?.draw(in: artRect, angle: -45)
            }
            NSGraphicsContext.restoreGraphicsState()

            // 微細なガラス枠
            NSColor.white.withAlphaComponent(0.32).setStroke()
            let border = NSBezierPath(roundedRect: artRect.insetBy(dx: 0.4, dy: 0.4), xRadius: 3.6, yRadius: 3.6)
            border.lineWidth = 0.8
            border.stroke()

            // 2. 右側 5本ミニ波形バー
            let heights: [CGFloat]
            if isPlaying {
                heights = (0..<5).map { idx in
                    let wave = 0.5 + 0.5 * sin(phase * 5.2 + Double(idx) * 1.15)
                    return 3.5 + CGFloat(wave) * 9.5
                }
            } else {
                heights = [4.0, 6.5, 9.0, 6.5, 4.0]
            }

            let baseX: CGFloat = 21
            let barW: CGFloat = 2.2
            let gap: CGFloat = 1.6
            let barColor = isPlaying
                ? (accentColor?.blended(withFraction: 0.45, of: .white) ?? NSColor.controlAccentColor)
                : NSColor.labelColor.withAlphaComponent(0.65)
            barColor.setFill()

            for (i, h) in heights.enumerated() {
                let x = baseX + CGFloat(i) * (barW + gap)
                let y = (rect.height - h) / 2.0
                let pill = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: barW, height: h), xRadius: 1.1, yRadius: 1.1)
                pill.fill()
            }

            return true
        }
        image.isTemplate = false
        return image
    }
}

extension NSColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: CGFloat
        if cleaned.count == 6 {
            r = CGFloat((int >> 16) & 0xFF) / 255.0
            g = CGFloat((int >> 8) & 0xFF) / 255.0
            b = CGFloat(int & 0xFF) / 255.0
        } else {
            r = 0.37; g = 0.62; b = 0.98
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
