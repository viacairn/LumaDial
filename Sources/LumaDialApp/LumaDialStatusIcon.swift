import AppKit
import CoreGraphics

/// Resolution-independent monochrome template icon for the macOS menu bar (`MenuBarExtra`).
/// Mirrors the exact geometry of the LumaDial Option B app icon (precision rotary dial,
/// 1:30 capsule indicator, 7:30→1:30 active arc, and subtle inactive right-hand track)
/// rendered in crisp Apple HIG menu-bar line weights with `isTemplate = true`.
@MainActor
enum LumaDialStatusIcon {
    static let menuBarTemplateImage: NSImage = makeTemplateImage(size: NSSize(width: 18, height: 18))

    static func makeTemplateImage(size: NSSize) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            drawGlyph(in: rect)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawGlyph(in rect: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)

        let scale = min(rect.width, rect.height) / 18.0
        // Slight downward optical offset balances the open bottom gap of the outer arc
        // so the icon aligns optically with macOS Wi-Fi, Spotlight, and Control Center glyphs.
        let cx = rect.midX
        let cy = rect.midY - (0.65 * scale)
        let center = CGPoint(x: cx, y: cy)
        let deg: (CGFloat) -> CGFloat = { $0 * .pi / 180.0 }

        let arcRadius: CGFloat = 7.15 * scale
        ctx.setLineCap(.round)

        // 1. Active brightness arc: 7:30 (225°) clockwise over top to 1:30 (45°)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(1.5 * scale)
        ctx.addArc(center: center, radius: arcRadius, startAngle: deg(225), endAngle: deg(45), clockwise: true)
        ctx.strokePath()

        // 2. Subtle inactive track: ~2:05 (25°) clockwise down to 4:30 (-45°)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.34).cgColor)
        ctx.setLineWidth(1.25 * scale)
        ctx.addArc(center: center, radius: arcRadius, startAngle: deg(25), endAngle: deg(-45), clockwise: true)
        ctx.strokePath()

        // 3. Central precision dial ring
        let dialRadius: CGFloat = 4.2 * scale
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(1.4 * scale)
        ctx.addArc(center: center, radius: dialRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        // 4. Detached 1:30 capsule indicator echoing Option B's signature dial notch
        let angle = deg(45)
        let r0: CGFloat = 1.05 * scale
        let r1: CGFloat = 2.35 * scale
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(1.45 * scale)
        ctx.move(to: CGPoint(x: cx + cos(angle) * r0, y: cy + sin(angle) * r0))
        ctx.addLine(to: CGPoint(x: cx + cos(angle) * r1, y: cy + sin(angle) * r1))
        ctx.strokePath()

        ctx.restoreGState()
    }
}
