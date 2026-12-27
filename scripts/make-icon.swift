// Draws the app icon from the logo: swift scripts/make-icon.swift OUT.iconset
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func icon(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    // Apple's grid: the shape fills 824 of 1024.
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    let shape = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.addPath(CGPath(roundedRect: shape, cornerWidth: 186, cornerHeight: 186, transform: nil))
    context.setFillColor(CGColor(srgbRed: 0xc9 / 255, green: 0x3a / 255, blue: 0x12 / 255, alpha: 1))
    context.fillPath()
    // The logo is drawn on a 64-point square, measured from the top.
    context.translateBy(x: 100, y: 924)
    context.scaleBy(x: 824 / 64, y: -824 / 64)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 20, y: 14)); path.addLine(to: CGPoint(x: 20, y: 49))
    path.move(to: CGPoint(x: 12, y: 26)); path.addLine(to: CGPoint(x: 28, y: 26))
    path.addQuadCurve(to: CGPoint(x: 35, y: 33), control: CGPoint(x: 35, y: 26)); path.addLine(to: CGPoint(x: 35, y: 49))
    path.move(to: CGPoint(x: 35, y: 33)); path.addQuadCurve(to: CGPoint(x: 42, y: 26), control: CGPoint(x: 35, y: 26))
    path.addLine(to: CGPoint(x: 43, y: 26)); path.addQuadCurve(to: CGPoint(x: 50, y: 33), control: CGPoint(x: 50, y: 26))
    path.addLine(to: CGPoint(x: 50, y: 49))
    context.addPath(path)
    context.setStrokeColor(.white); context.setLineWidth(8); context.setLineCap(.round); context.setLineJoin(.round)
    context.strokePath()
    return rep.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try icon(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try icon(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
