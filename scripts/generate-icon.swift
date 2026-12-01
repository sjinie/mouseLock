#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Resources", isDirectory: true)
let iconset = root.appendingPathComponent("build/AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func drawIcon(size: Int) throws {
    let colorArray = [NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.23, alpha: 1).cgColor,
                      NSColor(calibratedRed: 0.20, green: 0.23, blue: 0.43, alpha: 1).cgColor] as CFArray
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
          let gradient = CGGradient(colorsSpace: colorSpace, colors: colorArray, locations: [0, 1]) else {
        throw NSError(domain: "MouseLockIcon", code: 1)
    }
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)
    context.saveGState()
    let background = CGPath(roundedRect: CGRect(x: 28, y: 28, width: 968, height: 968),
                            cornerWidth: 220, cornerHeight: 220, transform: nil)
    context.addPath(background)
    context.clip()
    context.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 900, y: 960), options: [])
    context.restoreGState()

    context.setStrokeColor(NSColor.white.withAlphaComponent(0.13).cgColor)
    context.setLineWidth(5)
    context.addPath(CGPath(roundedRect: CGRect(x: 48, y: 48, width: 928, height: 928), cornerWidth: 205, cornerHeight: 205, transform: nil))
    context.strokePath()
    context.setStrokeColor(NSColor(calibratedRed: 0.36, green: 0.88, blue: 1, alpha: 0.34).cgColor)
    context.setLineWidth(18)
    context.strokeEllipse(in: CGRect(x: 250, y: 250, width: 524, height: 524))
    context.setStrokeColor(NSColor.white.withAlphaComponent(0.48).cgColor)
    context.setLineWidth(8)
    context.strokeEllipse(in: CGRect(x: 342, y: 342, width: 340, height: 340))
    context.setStrokeColor(NSColor(calibratedRed: 0.34, green: 0.89, blue: 1, alpha: 0.85).cgColor)
    context.setLineWidth(14)
    context.move(to: CGPoint(x: 512, y: 730)); context.addLine(to: CGPoint(x: 512, y: 810))
    context.move(to: CGPoint(x: 730, y: 512)); context.addLine(to: CGPoint(x: 810, y: 512))
    context.move(to: CGPoint(x: 512, y: 294)); context.addLine(to: CGPoint(x: 512, y: 214))
    context.move(to: CGPoint(x: 294, y: 512)); context.addLine(to: CGPoint(x: 214, y: 512))
    context.strokePath()

    // Classic macOS cursor arrow pointing up-left (CoreGraphics origin is bottom-left).
    let cursor = CGMutablePath()
    cursor.move(to: CGPoint(x: 345, y: 715)) // sharp tip at top-left
    cursor.addLine(to: CGPoint(x: 345, y: 365)) // vertical left spine downward
    cursor.addLine(to: CGPoint(x: 438, y: 452)) // inner notch
    cursor.addLine(to: CGPoint(x: 500, y: 328)) // tail left edge
    cursor.addLine(to: CGPoint(x: 554, y: 355)) // tail bottom
    cursor.addLine(to: CGPoint(x: 492, y: 478)) // tail right edge
    cursor.addLine(to: CGPoint(x: 616, y: 486)) // wing tip
    cursor.closeSubpath()
    context.addPath(cursor)
    context.setFillColor(NSColor.white.cgColor); context.fillPath()
    context.addPath(cursor); context.setStrokeColor(NSColor(calibratedRed: 0.05, green: 0.11, blue: 0.22, alpha: 1).cgColor)
    context.setLineWidth(14); context.setLineJoin(.round); context.strokePath()

    // Compact cyan lock badge at bottom-right.
    let badgeCenter = CGPoint(x: 676, y: 332)
    context.setFillColor(NSColor(calibratedRed: 0.08, green: 0.14, blue: 0.28, alpha: 0.96).cgColor)
    context.fillEllipse(in: CGRect(x: badgeCenter.x - 118, y: badgeCenter.y - 118, width: 236, height: 236))
    context.setStrokeColor(NSColor(calibratedRed: 0.30, green: 0.88, blue: 1, alpha: 0.95).cgColor)
    context.setLineWidth(12)
    context.strokeEllipse(in: CGRect(x: badgeCenter.x - 112, y: badgeCenter.y - 112, width: 224, height: 224))
    // Lock shackle (top arch)
    let shackle = CGMutablePath()
    shackle.move(to: CGPoint(x: badgeCenter.x - 36, y: badgeCenter.y + 8))
    shackle.addLine(to: CGPoint(x: badgeCenter.x - 36, y: badgeCenter.y + 38))
    shackle.addArc(center: CGPoint(x: badgeCenter.x, y: badgeCenter.y + 38), radius: 36,
                   startAngle: .pi, endAngle: 0, clockwise: true)
    shackle.addLine(to: CGPoint(x: badgeCenter.x + 36, y: badgeCenter.y + 8))
    context.addPath(shackle)
    context.setStrokeColor(NSColor(calibratedRed: 0.30, green: 0.88, blue: 1, alpha: 1).cgColor)
    context.setLineWidth(16); context.setLineCap(.round); context.strokePath()
    // Lock body
    let bodyPath = CGPath(roundedRect: CGRect(x: badgeCenter.x - 56, y: badgeCenter.y - 62, width: 112, height: 78),
                          cornerWidth: 18, cornerHeight: 18, transform: nil)
    context.addPath(bodyPath)
    context.setFillColor(NSColor(calibratedRed: 0.30, green: 0.88, blue: 1, alpha: 1).cgColor)
    context.fillPath()
    context.setFillColor(NSColor(calibratedRed: 0.08, green: 0.14, blue: 0.28, alpha: 1).cgColor)
    context.fillEllipse(in: CGRect(x: badgeCenter.x - 11, y: badgeCenter.y - 34, width: 22, height: 22))

    guard let image = context.makeImage() else { throw NSError(domain: "MouseLockIcon", code: 2) }
    let bitmap = NSBitmapImageRep(cgImage: image)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw NSError(domain: "MouseLockIcon", code: 3) }
    try png.write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
}

for px in [16, 32, 128, 256, 512, 1024] { try drawIcon(size: px) }
// iconutil expects exactly the standard 10 size/scale variants; duplicate equivalent rasters.
for (name, source) in [("icon_16x16@2x.png", 32), ("icon_32x32@2x.png", 64),
                        ("icon_128x128@2x.png", 256), ("icon_256x256@2x.png", 512),
                        ("icon_512x512@2x.png", 1024)] {
    let sourceURL = iconset.appendingPathComponent("icon_\(source)x\(source).png")
    if source == 64 { try drawIcon(size: 64) }
    try FileManager.default.copyItem(at: sourceURL,
                                     to: iconset.appendingPathComponent(name))
}
try FileManager.default.removeItem(at: iconset.appendingPathComponent("icon_1024x1024.png"))
try FileManager.default.removeItem(at: iconset.appendingPathComponent("icon_64x64.png"))
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", "-o", resources.appendingPathComponent("AppIcon.icns").path, iconset.path]
try process.run(); process.waitUntilExit()
if process.terminationStatus != 0 {
    // Some recent macOS iconutil builds reject otherwise correctly sized iconsets. Build the
    // equivalent PNG-backed ICNS container so release builds still get a valid native icon.
    func appendBigEndian(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xff)); data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff)); data.append(UInt8(value & 0xff))
    }
    var icns = Data([0x69, 0x63, 0x6e, 0x73, 0, 0, 0, 0])
    for (type, filename) in [("icp4", "icon_16x16.png"), ("icp5", "icon_32x32.png"),
                             ("icp6", "icon_32x32@2x.png"), ("ic07", "icon_128x128.png"),
                             ("ic08", "icon_256x256.png"), ("ic09", "icon_512x512.png"),
                             ("ic10", "icon_512x512@2x.png")] {
        let payload = try Data(contentsOf: iconset.appendingPathComponent(filename))
        icns.append(contentsOf: type.utf8)
        appendBigEndian(UInt32(payload.count + 8), to: &icns)
        icns.append(payload)
    }
    var length = Data()
    appendBigEndian(UInt32(icns.count), to: &length)
    icns.replaceSubrange(4..<8, with: length)
    try icns.write(to: resources.appendingPathComponent("AppIcon.icns"), options: .atomic)
    fputs("iconutil rejected the iconset; wrote the equivalent PNG-backed ICNS container.\n", stderr)
}
try FileManager.default.removeItem(at: iconset)
print("Generated Resources/AppIcon.icns")
