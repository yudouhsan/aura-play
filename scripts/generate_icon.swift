#!/usr/bin/env swift
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// AuraPlay アプリアイコン (1024x1024 PNG) を CoreGraphics で生成するスクリプト
let outputPath: String
if CommandLine.arguments.count > 1 {
    outputPath = CommandLine.arguments[1]
} else {
    outputPath = "AppIcon_1024.png"
}

let size: CGFloat = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: Int(size) * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo
) else {
    fputs("CGContext の生成に失敗しました\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

func cgColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r / 255.0, g / 255.0, b / 255.0, a])!
}

// 1. 外枠 macOS Squircle 形状（パディング 72px）
let pad: CGFloat = 72
let outerRect = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
let outerPath = CGPath(roundedRect: outerRect, cornerWidth: 196, cornerHeight: 196, transform: nil)

// ソフトドロップシャドウ
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 42, color: cgColor(0, 0, 0, 0.45))
ctx.setFillColor(cgColor(16, 18, 28, 1.0))
ctx.addPath(outerPath)
ctx.fillPath()
ctx.restoreGState()

// クリッピング内でベースグラデーション＆アンビエント光彩を描画
ctx.saveGState()
ctx.addPath(outerPath)
ctx.clip()

let bgColors = [cgColor(24, 28, 44, 1.0), cgColor(10, 12, 18, 1.0)] as CFArray
if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: outerRect.minX, y: outerRect.maxY),
        end: CGPoint(x: outerRect.maxX, y: outerRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

// アンビエントグロー（右上ローズバイオレット、左下オーシャンシアン）
func drawRadialGlow(center: CGPoint, radius: CGFloat, color: CGColor) {
    let transparent = color.copy(alpha: 0.0)!
    let colors = [color, transparent] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            grad,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: []
        )
    }
}

drawRadialGlow(center: CGPoint(x: 340, y: 340), radius: 460, color: cgColor(56, 189, 248, 0.46))
drawRadialGlow(center: CGPoint(x: 700, y: 690), radius: 470, color: cgColor(192, 132, 252, 0.44))
drawRadialGlow(center: CGPoint(x: 680, y: 310), radius: 340, color: cgColor(244, 114, 182, 0.28))

// リキッドグラスのスペキュラ斜め光沢
let sheenColors = [cgColor(255, 255, 255, 0.14), cgColor(255, 255, 255, 0.0)] as CFArray
if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        sheen,
        start: CGPoint(x: outerRect.minX, y: outerRect.maxY),
        end: CGPoint(x: outerRect.midX + 120, y: outerRect.midY - 60),
        options: []
    )
}

// 2. 中央のリキッドグラス 1:1 アルバムフレーム
let innerSize: CGFloat = 540
let innerRect = CGRect(
    x: (size - innerSize) / 2,
    y: (size - innerSize) / 2,
    width: innerSize,
    height: innerSize
)
let innerPath = CGPath(roundedRect: innerRect, cornerWidth: 112, cornerHeight: 112, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 36, color: cgColor(0, 0, 0, 0.45))
ctx.setFillColor(cgColor(255, 255, 255, 0.10))
ctx.addPath(innerPath)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(innerPath)
ctx.clip()
let cardColors = [cgColor(255, 255, 255, 0.22), cgColor(255, 255, 255, 0.05)] as CFArray
if let cardGrad = CGGradient(colorsSpace: colorSpace, colors: cardColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        cardGrad,
        start: CGPoint(x: innerRect.minX, y: innerRect.maxY),
        end: CGPoint(x: innerRect.maxX, y: innerRect.minY),
        options: []
    )
}
ctx.restoreGState()

// 内側ガラスフレームのエッジハイライト
ctx.saveGState()
ctx.setLineWidth(4.5)
ctx.setStrokeColor(cgColor(255, 255, 255, 0.45))
ctx.addPath(innerPath)
ctx.strokePath()
ctx.restoreGState()

// 3. 中央の 5本波形カプセルバー（AuraPlay シンボル）
let barHeights: [CGFloat] = [110, 210, 290, 185, 130]
let barWidth: CGFloat = 34
let barSpacing: CGFloat = 24
let totalWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
let startX = (size - totalWidth) / 2

for (index, height) in barHeights.enumerated() {
    let x = startX + CGFloat(index) * (barWidth + barSpacing)
    let y = (size - height) / 2
    let barRect = CGRect(x: x, y: y, width: barWidth, height: height)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: cgColor(125, 211, 252, 0.45))
    ctx.addPath(barPath)
    ctx.clip()

    let barColors = [cgColor(255, 255, 255, 0.98), cgColor(186, 230, 253, 0.86)] as CFArray
    if let barGrad = CGGradient(colorsSpace: colorSpace, colors: barColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            barGrad,
            start: CGPoint(x: barRect.midX, y: barRect.maxY),
            end: CGPoint(x: barRect.midX, y: barRect.minY),
            options: []
        )
    }
    ctx.restoreGState()
}

ctx.restoreGState() // 外枠クリッピング解除

// 4. 外枠ガラスベゼルのスペキュラハイライト
ctx.saveGState()
ctx.setLineWidth(6.0)
ctx.setStrokeColor(cgColor(255, 255, 255, 0.24))
ctx.addPath(outerPath)
ctx.strokePath()
ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("CGImage の生成に失敗しました\n", stderr)
    exit(1)
}

let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fputs("PNG 書き出し先を作成できません\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(dest, cgImage, nil)
guard CGImageDestinationFinalize(dest) else {
    fputs("PNG 書き出しに失敗しました\n", stderr)
    exit(1)
}

print("Generated icon at \(outputPath)")
