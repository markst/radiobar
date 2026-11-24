#!/usr/bin/env swift
// Renders the RadioBar app icon (a radio tuning dial) into the asset catalog.
// Usage: swift scripts/make-icon.swift
import AppKit

let outputDirectory = "RadioBar/Resources/Assets.xcassets/AppIcon.appiconset"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Draws on a 1024-unit canvas, scaled to `pixels`.
func render(pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    ctx.setLineCap(.round)

    // Body with the standard macOS icon margin and a soft drop shadow.
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x000000, 0.35))
    ctx.addPath(body)
    ctx.setFillColor(color(0xEDE9E0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(0xF6F3EC), color(0xDFDACE)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])

    // Tuning arc.
    let center = CGPoint(x: 512, y: 350)
    let ticks = 30
    for i in 0...ticks {
        let degrees = 150.0 - 120.0 * Double(i) / Double(ticks)
        let angle = CGFloat(degrees * .pi / 180)
        let major = i % 5 == 0
        let inner: CGFloat = 300
        let outer: CGFloat = major ? 420 : 366
        ctx.setStrokeColor(color(0x2A2A2A))
        ctx.setLineWidth(major ? 16 : 9)
        ctx.move(to: CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
        ctx.addLine(to: CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer))
        ctx.strokePath()
    }

    // Needle and pivot.
    let accent = color(0xE8472B)
    let needle = CGFloat(72.0 * .pi / 180)
    ctx.setStrokeColor(accent)
    ctx.setLineWidth(18)
    ctx.move(to: CGPoint(x: center.x - cos(needle) * 70, y: center.y - sin(needle) * 70))
    ctx.addLine(to: CGPoint(x: center.x + cos(needle) * 440, y: center.y + sin(needle) * 440))
    ctx.strokePath()
    ctx.setFillColor(accent)
    ctx.fillEllipse(in: CGRect(x: center.x - 40, y: center.y - 40, width: 80, height: 80))

    // Station presets, one active.
    for i in 0..<5 {
        let x = 352 + CGFloat(i) * 80
        let active = i == 1
        ctx.setFillColor(active ? accent : color(0x2A2A2A, 0.35))
        let r: CGFloat = active ? 20 : 16
        ctx.fillEllipse(in: CGRect(x: x - r, y: 200 - r, width: r * 2, height: r * 2))
    }
    ctx.restoreGState()

    let image = ctx.makeImage()!
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

let slots: [(size: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var images: [[String: String]] = []
for slot in slots {
    let name = "icon_\(slot.size)x\(slot.size)@\(slot.scale)x.png"
    try render(pixels: slot.size * slot.scale).write(to: URL(fileURLWithPath: "\(outputDirectory)/\(name)"))
    images.append(["filename": name, "idiom": "mac", "scale": "\(slot.scale)x", "size": "\(slot.size)x\(slot.size)"])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: URL(fileURLWithPath: "\(outputDirectory)/Contents.json"))
