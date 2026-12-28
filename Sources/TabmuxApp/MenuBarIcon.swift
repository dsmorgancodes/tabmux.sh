import AppKit

/// The logo without its square. macOS colors it to match the menu bar.
func menuBarIcon() -> NSImage {
    // The logo's own coordinates, measured from the top, including the width of its lines.
    let logo = CGRect(x: 8, y: 10, width: 46, height: 43)
    let height: CGFloat = 15
    let scale = height / logo.height
    let image = NSImage(size: NSSize(width: (logo.width * scale).rounded(.up), height: height), flipped: true) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -logo.minX, y: -logo.minY)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        context.move(to: point(20, 14)); context.addLine(to: point(20, 49))
        context.move(to: point(12, 26)); context.addLine(to: point(28, 26))
        context.addQuadCurve(to: point(35, 33), control: point(35, 26)); context.addLine(to: point(35, 49))
        context.move(to: point(35, 33)); context.addQuadCurve(to: point(42, 26), control: point(35, 26))
        context.addLine(to: point(43, 26)); context.addQuadCurve(to: point(50, 33), control: point(50, 26))
        context.addLine(to: point(50, 49))
        context.setLineWidth(8)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "tabmux"
    return image
}
