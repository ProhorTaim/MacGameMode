#!/usr/bin/env swift
// Генератор иконки приложения MacGameMode.
// Минималистичный squircle в фирменных синем и красном цветах с белым
// системным символом геймпада (gamecontroller.fill) — в духе иконки игрового
// режима macOS. Собирает AppIcon.icns через iconutil.
// Запуск: swift tools/make_icon.swift Resources
import AppKit
import CoreGraphics
import Foundation

let fm = FileManager.default
let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 ? args[1] : "Resources")

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha)
}

/// Непрерывный squircle, близкий к системному контуру иконок macOS.
func squirclePath(center: CGPoint, size: CGFloat, exponent n: CGFloat = 5.0, steps: Int = 360) -> CGPath {
    let a = size / 2
    let p = CGMutablePath()
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = center.x + a * copysign(pow(abs(c), 2 / n), c)
        let y = center.y + a * copysign(pow(abs(s), 2 / n), s)
        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
    }
    p.closeSubpath()
    return p
}

func fillGradient(_ ctx: CGContext, path: CGPath, colors: [CGColor], locations: [CGFloat], start: CGPoint, end: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    if let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) {
        ctx.drawLinearGradient(g, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    ctx.restoreGState()
}

/// Белый системный символ геймпада — тот же глиф, что у игрового режима macOS.
func gamepadSymbol(pointSize: CGFloat, color: NSColor) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    return NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg)
}

func makeMasterPNG() -> Data {
    let size = 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = graphics
    let ctx = graphics.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let center = CGPoint(x: 512, y: 512)
    let body = squirclePath(center: center, size: 824, exponent: 5.0)

    // Мягкая тень под иконкой (как у системных иконок macOS).
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 40, color: rgb(0x040814, 0.38))
    ctx.addPath(body)
    ctx.setFillColor(rgb(0x1B2B7A))
    ctx.fillPath()
    ctx.restoreGState()

    // Фон: фирменный синий → индиго → красный. Градиент идёт по дуге:
    // концентрические полосы вокруг точки за верхним левым углом иконки,
    // поэтому переход цвета плавно изгибается, а не режет squircle по диагонали.
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    let space = CGColorSpaceCreateDeviceRGB()
    let arcCenter = CGPoint(x: -260, y: 1260)
    if let g = CGGradient(colorsSpace: space,
                          colors: [rgb(0x3B7BFF), rgb(0x4B6BFF), rgb(0x5442EC), rgb(0xC03570), rgb(0xFF3B4E)] as CFArray,
                          locations: [0.0, 0.28, 0.52, 0.80, 1.0]) {
        ctx.drawRadialGradient(g, startCenter: arcCenter, startRadius: 250,
                               endCenter: arcCenter, endRadius: 1700,
                               options: [.drawsAfterEndLocation])
    }

    // Лёгкое свечение сверху слева и тёплое — снизу справа.
    if let g = CGGradient(colorsSpace: space, colors: [rgb(0x9CC0FF, 0.26), rgb(0x9CC0FF, 0.0)] as CFArray, locations: [0, 1]) {
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: 250, y: 860), startRadius: 0,
                               endCenter: CGPoint(x: 250, y: 860), endRadius: 620, options: [])
    }
    if let g = CGGradient(colorsSpace: space, colors: [rgb(0xFF8A5C, 0.26), rgb(0xFF5A5A, 0.0)] as CFArray, locations: [0, 1]) {
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: 850, y: 140), startRadius: 0,
                               endCenter: CGPoint(x: 850, y: 140), endRadius: 560, options: [])
    }
    // Тонкий блик по верхней кромке.
    if let g = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.20), rgb(0xFFFFFF, 0.0)] as CFArray, locations: [0, 1]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: 512, y: 940), end: CGPoint(x: 512, y: 720), options: [])
    }
    ctx.restoreGState()

    // Тонкая внутренняя светлая окантовка.
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    ctx.addPath(body)
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.24))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    // MARK: Геймпад — системный символ, белый, по центру.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -14)
    shadow.shadowBlurRadius = 30
    shadow.shadowColor = NSColor(srgbRed: 0.04, green: 0.05, blue: 0.20, alpha: 0.42)
    shadow.set()

    guard let symbol = gamepadSymbol(pointSize: 390, color: .white) else {
        fatalError("Не найден системный символ gamecontroller.fill")
    }
    let targetWidth: CGFloat = 684
    let scale = targetWidth / symbol.size.width
    let drawSize = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
    let drawRect = NSRect(x: center.x - drawSize.width / 2,
                          y: center.y - drawSize.height / 2 + 4,
                          width: drawSize.width, height: drawSize.height)
    symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = outDir.appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)

let master = outDir.appendingPathComponent("AppIcon-1024.png")
try makeMasterPNG().write(to: master)

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    let dst = iconset.appendingPathComponent("\(name).png")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
    p.arguments = ["-z", "\(px)", "\(px)", master.path, "--out", dst.path]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
}

let icns = outDir.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    fputs("iconutil failed\n", stderr)
    exit(1)
}
try? fm.removeItem(at: iconset)
print("Готово: \(icns.path) и \(master.path)")
