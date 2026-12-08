// 生成 App 图标：蓝色渐变圆角方块 + 白色声波 + 记录圆点
// 用法：swift make_icon.swift <输出 icns 路径>
// 不依赖 Xcode，用 CoreGraphics 直接画 PNG，再交给 iconutil 打包。

import AppKit
import Foundation

let outPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "AppIcon.icns"

let master = 1024

// MARK: - 绘制

func drawIcon(size: Int) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let s = CGFloat(size)

    // macOS 图标是"方形圆角"（squircle），不是普通圆角矩形。
    // 用超椭圆方程近似：|x/a|^n + |y/b|^n = 1，n ≈ 5 是 Apple 的观感。
    let rect = CGRect(x: 0, y: 0, width: s, height: s)
    let path = squirclePath(in: rect, exponent: 5.0)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    // 蓝色渐变（自上而下：亮蓝 → 深蓝）
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.29, green: 0.62, blue: 1.00, alpha: 1.0),   // #4A9EFF
        CGColor(red: 0.08, green: 0.36, blue: 0.92, alpha: 1.0),   // #145CEB
        CGColor(red: 0.04, green: 0.22, blue: 0.72, alpha: 1.0),   // #0A38B8
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(gradient,
                               start: CGPoint(x: 0, y: s),
                               end: CGPoint(x: 0, y: 0),
                               options: [])
    }

    // 顶部高光（模拟玻璃反光）
    if let gloss = CGGradient(colorsSpace: colorSpace,
                              colors: [
                                CGColor(red: 1, green: 1, blue: 1, alpha: 0.22),
                                CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
                              ] as CFArray,
                              locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(gloss,
                               start: CGPoint(x: 0, y: s),
                               end: CGPoint(x: 0, y: s * 0.45),
                               options: [])
    }

    // 声波（白色圆角竖条），中间高两边低
    let barCount = 5
    let barWidth = s * 0.082
    let gap = s * 0.052
    let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * gap
    let startX = (s - totalWidth) / 2
    let centerY = s * 0.575
    let heights: [CGFloat] = [0.155, 0.265, 0.355, 0.245, 0.14]  // 相对 s

    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.97))
    for (i, h) in heights.enumerated() {
        let barHeight = s * h
        let x = startX + CGFloat(i) * (barWidth + gap)
        let rect = CGRect(x: x, y: centerY - barHeight / 2, width: barWidth, height: barHeight)
        let r = barWidth / 2
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
    }

    // 底部：录音圆点 + 一条底线，暗示"记录"
    let dotR = s * 0.042
    let dotCenter = CGPoint(x: s / 2, y: s * 0.205)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    ctx.addEllipse(in: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR,
                               width: dotR * 2, height: dotR * 2))
    ctx.fillPath()

    // 圆点外圈（录音中的空心效果）
    let ringR = s * 0.075
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.42))
    ctx.setLineWidth(s * 0.016)
    ctx.addEllipse(in: CGRect(x: dotCenter.x - ringR, y: dotCenter.y - ringR,
                               width: ringR * 2, height: ringR * 2))
    ctx.strokePath()

    ctx.restoreGState()
    image.unlockFocus()
    return image
}

/// 超椭圆（squircle）路径
func squirclePath(in rect: CGRect, exponent: Double) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2
    let b = rect.height / 2
    let cx = rect.midX
    let cy = rect.midY
    let steps = 512
    let n = exponent

    for i in 0...steps {
        let t = Double(i) / Double(steps) * 2 * Double.pi
        let ct = cos(t), st = sin(t)
        let x = cx + a * CGFloat(pow(abs(ct), 2 / n) * (ct < 0 ? -1 : 1))
        let y = cy + b * CGFloat(pow(abs(st), 2 / n) * (st < 0 ? -1 : 1))
        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

// MARK: - 导出

func png(from image: NSImage, size: Int) -> Data? {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                pixelsWide: size, pixelsHigh: size,
                                bitsPerSample: 8, samplesPerPixel: 4,
                                hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB,
                                bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size),
               from: NSRect(x: 0, y: 0, width: size, height: size),
               operation: .copy,
               fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let iconsetDir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconsetDir)
try? FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let masterImage = drawIcon(size: master)
let masterPNG = png(from: masterImage, size: master)!
try masterPNG.write(to: iconsetDir.appendingPathComponent("icon_512x512@2x.png"))

// iconutil 需要的尺寸表
let variants: [(name: String, size: Int, scale: Int)] = [
    ("icon_16x16", 16, 1), ("icon_16x16@2x", 32, 2),
    ("icon_32x32", 32, 1), ("icon_32x32@2x", 64, 2),
    ("icon_128x128", 128, 1), ("icon_128x128@2x", 256, 2),
    ("icon_256x256", 256, 1), ("icon_256x256@2x", 512, 2),
]
for v in variants {
    let img = v.scale == 2 ? masterImage : drawIcon(size: v.size)
    let data = png(from: img, size: v.size)!
    try data.write(to: iconsetDir.appendingPathComponent("\(v.name).png"))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outPath]
try proc.run()
proc.waitUntilExit()
print("exit=\(proc.terminationStatus) -> \(outPath)")
