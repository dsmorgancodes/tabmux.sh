import CoreGraphics
import Foundation
import Testing
@testable import TabmuxCore

/// Numbers are NSNumber because that is what macOS returns.
private func info(layer: Int) -> [String: Any] {
    [
        kCGWindowLayer as String: NSNumber(value: layer),
        kCGWindowNumber as String: NSNumber(value: 42),
        kCGWindowOwnerPID as String: NSNumber(value: 100),
        kCGWindowOwnerName as String: "Terminal",
        kCGWindowBounds as String: ["X": 10, "Y": 20, "Width": 800, "Height": 600],
    ]
}

@Test func readsAnOrdinaryWindow() throws {
    let window = try #require(Window(info: info(layer: 0)))
    #expect(window.id == 42)
    #expect(window.pid == 100)
    #expect(window.app == "Terminal")
    #expect(window.frame == CGRect(x: 10, y: 20, width: 800, height: 600))
}

@Test func skipsMenuBarAndOverlays() {
    #expect(Window(info: info(layer: 25)) == nil)
}

@Test func skipsIncompleteEntries() {
    #expect(Window(info: [kCGWindowLayer as String: 0]) == nil)
}
