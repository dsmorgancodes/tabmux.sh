import CoreGraphics
import Testing
@testable import TabmuxCore

private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

@Test func evenLayoutFillsWithEveryWindow() {
    func columns(_ count: CGWindowID, max: Int = 3) -> [[CGWindowID]] {
        Arrangement(.even, ids: Array(1..<(count + 1)), maxColumns: max).columns
    }
    #expect(columns(0) == [])
    #expect(columns(1) == [[1]])
    #expect(columns(3) == [[1], [2], [3]])
    #expect(columns(4) == [[1, 2], [3, 4]])
    #expect(columns(4, max: 4) == [[1], [2], [3], [4]])
    #expect(columns(5) == [[1], [2, 3], [4, 5]])
    #expect(columns(10) == [[1, 2, 3], [4, 5, 6], [7, 8, 9, 10]])
}

@Test func halfAndStack() {
    let a = Arrangement(.halfAndStack, ids: [1, 2, 3], maxColumns: 3)
    let f = a.frames(in: screen)
    #expect(f.map(\.id) == [1, 2, 3])
    #expect(f[0].frame == CGRect(x: 0, y: 0, width: 500, height: 800))
    #expect(f[1].frame == CGRect(x: 500, y: 0, width: 500, height: 400))
    #expect(f[2].frame == CGRect(x: 500, y: 400, width: 500, height: 400))
    let right = a.frames(in: screen, mirrored: true).map(\.frame.minX)
    #expect(right == [500, 0, 0])
    #expect(Arrangement(.halfAndStack, ids: [1], maxColumns: 3).frames(in: screen).map(\.frame) == [screen])
}

@Test func resizingKeepsTheScreenFull() {
    var a = Arrangement(.even, ids: [1, 2], maxColumns: 3)
    let grew = a.resize(1, by: 0.05)
    #expect(grew)
    #expect(a.frames(in: screen).map(\.frame.width) == [550, 450])
    let shrank = a.resize(1, by: -0.05)
    #expect(shrank)
    #expect(a.frames(in: screen).map(\.frame.width) == [500, 500])
    // Growing a stacked window widens the whole stack.
    var b = Arrangement(.halfAndStack, ids: [1, 2, 3], maxColumns: 3)
    let widened = b.resize(3, by: 0.1)
    #expect(widened)
    #expect(b.frames(in: screen).map(\.frame.width) == [400, 600, 600])
}

@Test func resizingStopsAtTheLimit() {
    var a = Arrangement(.even, ids: [1, 2, 3], maxColumns: 3)
    var steps = 0
    while a.resize(2, by: 0.05), steps < 100 { steps += 1 }
    #expect(steps < 100)
    #expect(a.widths.allSatisfy { $0 >= 0.099 })
    #expect(abs(a.widths.reduce(0, +) - 1) < 0.0001)
    var alone = Arrangement(.even, ids: [1], maxColumns: 3)
    let changed = alone.resize(1, by: 0.05)
    #expect(!changed)
}

@Test func widthsAreRememberedForEachGroup() {
    var r = Arranger()
    func widths(_ ids: CGWindowID...) -> [CGFloat] {
        r.arrange(.even, ids: ids, maxColumns: 3).widths
    }
    var a = r.arrange(.even, ids: [1, 2], maxColumns: 3)
    _ = a.resize(1, by: 0.1)
    r.keep(a)
    // Another desktop, then back.
    let other = widths(7, 8)
    #expect(other == [0.5, 0.5])
    let back = widths(1, 2)
    #expect(back == a.widths)
    // A native tab swap keeps the widths; a new window starts even.
    let swapped = widths(1, 9)
    #expect(swapped == a.widths)
    let three = widths(1, 9, 3)
    #expect(three.allSatisfy { abs($0 - 1 / 3) < 0.001 })
    r.forgetWidths()
    let fresh = widths(1, 2)
    #expect(fresh == [0.5, 0.5])
}

@Test func layoutShortcuts() {
    var k = Keys()
    let held: CGEventFlags = [.maskAlternate, .maskShift]
    #expect(k.keyDown(24, flags: held, isRepeat: false) == .perform(.resize(1)))
    #expect(k.keyDown(27, flags: held, isRepeat: false) == .perform(.resize(-1)))
    #expect(k.keyDown(14, flags: held, isRepeat: false) == .perform(.toggleLayout(.even)))
    #expect(k.keyDown(4, flags: held, isRepeat: false) == .perform(.toggleLayout(.halfAndStack)))
}

@Test func defaultShortcutsDoNotClash() {
    let defaults = Shortcuts.defaults
    for command in Command.allCases {
        var s = defaults
        #expect(s.set(command, to: defaults[command]!) == nil)
    }
}

@Test func mirroringStillFillsAnOffsetScreen() {
    var a = Arrangement(.halfAndStack, ids: [1, 2], maxColumns: 3)
    _ = a.resize(1, by: 0.1)
    let f = a.frames(in: CGRect(x: 100, y: 0, width: 1001, height: 800), mirrored: true).map(\.frame)
    #expect(f[1].minX == 100)
    #expect(f[1].maxX == f[0].minX)
    #expect(f[0].maxX == 1101)
    #expect(f[0].width > f[1].width)
}
