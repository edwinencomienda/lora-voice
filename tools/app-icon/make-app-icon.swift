// Generates a macOS app icon (.icns) that macOS 26 displays as-is, with no grey "legacy" frame.
//
// Usage:
//   swift make-app-icon.swift --logo <logo.svg|pdf|png> --out <AppIcon.icns> [options]
//
// Options:
//   --background "#FFFFFF,#ECE6FF"  Tile fill: one hex color, or two for a top→bottom gradient.
//   --logo-width 720                Logo width in px on the 1024 canvas (the tile is 824 wide).
//                                   ~85% of the tile; see SKILL.md "Sizing the glyph".
//   --offset 12,8                   Nudge the logo (x right, y down) in 1024-canvas px, for
//                                   optical centering.
//   --mask <app-icon-mask.png>      Tile shape. Defaults to app-icon-mask.png next to this script.
//
// Why each rule exists (all verified on macOS 26):
//   1. PNGs must be 8-bit sRGB. SwiftUI's ImageRenderer outputs 16-bit Display P3, which gets framed.
//   2. The tile must match the system shape exactly: 1024 canvas, 824 tile inset 100. The artwork is
//      clipped to the mask. A drawn RoundedRectangle (radius 185 or even a closely fitted 220), a
//      drop shadow, a border, or a full-bleed square all get framed.
//   3. No 16/32 pt @1x variants (iconutil's legacy ic04/ic05). The @2x ones cover those sizes.
import AppKit
import SwiftUI

// MARK: - Arguments

func argument(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func color(hex: String) -> Color {
    let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
    guard digits.count == 6, let value = UInt32(digits, radix: 16) else { fail("bad color \(hex)") }
    return Color(
        red: Double((value >> 16) & 0xFF) / 255,
        green: Double((value >> 8) & 0xFF) / 255,
        blue: Double(value & 0xFF) / 255
    )
}

let scriptDirectory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
guard let logoPath = argument("--logo") else { fail("--logo is required") }
guard let outPath = argument("--out") else { fail("--out is required") }
let maskPath = argument("--mask") ?? scriptDirectory.appendingPathComponent("app-icon-mask.png").path
let backgroundColors = (argument("--background") ?? "#FFFFFF").split(separator: ",").map { color(hex: String($0)) }
let logoWidth = CGFloat(Double(argument("--logo-width") ?? "720") ?? 720)
let offsetParts = (argument("--offset") ?? "0,0").split(separator: ",").compactMap { Double($0) }
let logoOffset = CGSize(width: offsetParts.first ?? 0, height: offsetParts.count > 1 ? offsetParts[1] : 0)

func loadImage(_ path: String) -> NSImage {
    guard let image = NSImage(contentsOf: URL(fileURLWithPath: path)) else { fail("could not load \(path)") }
    return image
}

let logo = loadImage(logoPath)
let tileMask = loadImage(maskPath)

// MARK: - Artwork

struct AppIcon: View {
    let size: CGFloat

    var body: some View {
        let scale = size / 1024
        ZStack {
            LinearGradient(colors: backgroundColors.count > 1 ? backgroundColors : backgroundColors + backgroundColors,
                           startPoint: .top, endPoint: .bottom)
                .frame(width: 824 * scale, height: 824 * scale)
                .frame(width: size, height: size)
            Image(nsImage: logo)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: logoWidth * scale)
                .offset(x: logoOffset.width * scale, y: logoOffset.height * scale)
        }
        .frame(width: size, height: size)
        .mask {
            Image(nsImage: tileMask)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        }
    }
}

/// Redraw into a standard 8-bit sRGB bitmap (rule 1).
func sRGB8PNG(_ image: CGImage) -> Data? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil,
              width: image.width,
              height: image.height,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let converted = context.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: converted).representation(using: .png, properties: [:])
}

/// iconutil file names as (points, scale). No 16/32 @1x (rule 3).
let variants: [(points: Int, scale: Int)] = [
    (16, 2), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
]

let iconsetURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")

@MainActor
func renderIconset() throws {
    try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
    for variant in variants {
        let pixels = CGFloat(variant.points * variant.scale)
        let renderer = ImageRenderer(content: AppIcon(size: pixels))
        renderer.scale = 1
        guard let cgImage = renderer.cgImage, let png = sRGB8PNG(cgImage) else {
            fail("render failed at \(pixels) px")
        }
        let name = variant.scale == 1
            ? "icon_\(variant.points)x\(variant.points).png"
            : "icon_\(variant.points)x\(variant.points)@2x.png"
        try png.write(to: iconsetURL.appendingPathComponent(name))
    }
}

do {
    try MainActor.assumeIsolated { try renderIconset() }
} catch {
    fail("\(error)")
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", outPath]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconsetURL)
guard iconutil.terminationStatus == 0 else { fail("iconutil failed") }
print("Wrote \(outPath)")
