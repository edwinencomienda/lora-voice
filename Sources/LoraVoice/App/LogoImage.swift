import AppKit

/// The Lora Voice logo (a circle with a rounded L cut out of it), drawn in code so it stays sharp
/// at any scale. Geometry matches `tools/app-icon/logo.svg`, which uses a 600-unit canvas.
enum LogoImage {
    static let brandColor = NSColor(srgbRed: 0x8A / 255, green: 0x84 / 255, blue: 0xF3 / 255, alpha: 1)

    /// Menu bar version. Idle it is a template image, so macOS tints it for light and dark menu bars.
    /// While recording it is drawn in the brand color so the state is visible at a glance.
    static func menuBar(isRecording: Bool) -> NSImage {
        let image = make(size: 18, diameter: 16, color: isRecording ? brandColor : .black, cutWidth: 70)
        image.isTemplate = !isRecording
        image.accessibilityDescription = isRecording ? "Lora Voice — recording" : "Lora Voice"
        return image
    }

    /// - Parameters:
    ///   - size: Image size in points (square).
    ///   - diameter: Circle diameter in points, centered in the image.
    ///   - cutWidth: Width of the L cut in logo units (the SVG uses 54; small sizes need a wider cut).
    static func make(size: CGFloat, diameter: CGFloat, color: NSColor, cutWidth: CGFloat = 54) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = diameter / 600
            let origin = (size - diameter) / 2
            context.translateBy(x: origin, y: origin)
            context.scaleBy(x: scale, y: scale)

            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(x: 0, y: 0, width: 600, height: 600))

            // The L: down from above the circle, a rounded corner, then out past the right edge.
            let cut = CGMutablePath()
            cut.move(to: CGPoint(x: 228, y: -40))
            cut.addLine(to: CGPoint(x: 228, y: 288))
            cut.addArc(center: CGPoint(x: 318, y: 288), radius: 90,
                       startAngle: .pi, endAngle: .pi / 2, clockwise: true)
            cut.addLine(to: CGPoint(x: 660, y: 378))
            context.addPath(cut)
            context.setLineWidth(cutWidth)
            context.setBlendMode(.clear)
            context.strokePath()
            return true
        }
    }
}
