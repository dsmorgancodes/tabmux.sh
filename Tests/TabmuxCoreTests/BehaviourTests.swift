import CoreGraphics
import Testing
@testable import TabmuxCore

private func win(_ id: CGWindowID, pid: pid_t = 1, x: CGFloat? = nil) -> Window {
    Window(id: id, pid: pid, app: "App", frame: CGRect(x: x ?? CGFloat(id), y: 0, width: 100, height: 100))
}

private func order(_ ids: CGWindowID...) -> WindowOrder {
    var order = WindowOrder()
    order.update(shown: ids.map { win($0) }, existing: Set(ids))
    return order
}

@Test func switchingWindowsDoesNotReorder() {
    var o = order(1, 2, 3)
    o.update(shown: [win(3), win(1), win(2)], existing: [1, 2, 3])
    #expect(o.visible == [1, 2, 3])
}

@Test func newWindowsGoLastAndClosedOnesLeave() {
    var o = order(1, 2, 3)
    o.update(shown: [win(4), win(1), win(3)], existing: [1, 3, 4])
    #expect(o.visible == [1, 3, 4])
}

@Test func hiddenWindowComesBackToItsPlace() {
    var o = order(1, 2, 3)
    o.update(shown: [win(1), win(3)], existing: [1, 2, 3])
    #expect(o.visible == [1, 3])
    o.update(shown: [win(2), win(1), win(3)], existing: [1, 2, 3])
    #expect(o.visible == [1, 2, 3])
}

@Test func changingNativeTabKeepsTheSlot() {
    var o = order(1, 2, 3)
    o.update(shown: [win(9, x: 2), win(1), win(3)], existing: [1, 2, 3, 9])
    #expect(o.visible == [1, 9, 3])
    o.update(shown: [win(2), win(1), win(3)], existing: [1, 2, 3, 9])
    #expect(o.visible == [1, 2, 3])
}

@Test func movesToASlot() {
    var o = order(1, 2, 3)
    o.move(3, toSlot: 1)
    #expect(o.visible == [3, 1, 2])
    o.move(3, toSlot: 2)
    #expect(o.visible == [1, 3, 2])
    o.move(1, toSlot: 9)
    #expect(o.visible == [3, 2, 1])
    #expect(o.window(inSlot: 1) == 3)
    #expect(o.window(inSlot: 4) == nil)
}

@Test func makingAWindowFirstOnlySwapsTwo() {
    var o = order(1, 2, 3, 4)
    o.swapWithFirst(3, among: [1, 2, 3, 4])
    #expect(o.visible == [3, 2, 1, 4])
    o.swapWithFirst(3, among: [1, 2, 3, 4])
    #expect(o.visible == [3, 2, 1, 4])
    // On a second screen holding 2 and 4.
    o.swapWithFirst(4, among: [2, 4])
    #expect(o.visible == [3, 4, 1, 2])
    var k = Keys()
    #expect(k.keyDown(36, flags: [.maskAlternate, .maskShift], isRepeat: false) == .perform(.makeFirst))
}

@Test func splitCyclesThroughGroups() {
    var s = SplitCycle()
    let ids: [CGWindowID] = [1, 2, 3, 4, 5]
    #expect(s.next(2, order: ids, focused: 1) == [1, 2])
    #expect(s.next(2, order: ids, focused: 1) == [3, 4])
    #expect(s.next(2, order: ids, focused: 3) == [5, 1])
    #expect(s.next(2, order: ids, focused: 5) == [1, 2])
}

@Test func splitStartsWithTheFocusedWindowsGroup() {
    var s = SplitCycle()
    #expect(s.next(2, order: [1, 2, 3, 4], focused: 4) == [3, 4])
    #expect(s.next(3, order: [1, 2], focused: 1) == [1, 2])
    #expect(s.next(2, order: [], focused: nil) == [])
}

@Test func columnsFillTheArea() {
    let c = Arrangement(columns: [[1], [2], [3]])
        .frames(in: CGRect(x: 0, y: 30, width: 2560, height: 1410)).map(\.frame)
    #expect(c.map(\.minX) == [0, 853, 1707])
    #expect(c.last?.maxX == 2560)
    #expect(c.allSatisfy { $0.height == 1410 && $0.minY == 30 })
}

@Test func shortcuts() {
    var k = Keys()
    #expect(k.keyDown(19, flags: .maskCommand, isRepeat: false) == .perform(.focusSlot(2)))
    #expect(k.keyDown(19, flags: .maskCommand, isRepeat: true) == .swallow)
    #expect(k.keyDown(19, flags: [.maskCommand, .maskControl], isRepeat: false) == .perform(.moveToSlot(2)))
    #expect(k.keyDown(21, flags: [.maskCommand, .maskShift], isRepeat: false) == .perform(.split(4)))
    #expect(k.keyDown(23, flags: [.maskCommand, .maskShift], isRepeat: false) == .pass)
    #expect(k.keyDown(19, flags: .maskAlternate, isRepeat: false) == .pass)
    #expect(k.keyDown(19, flags: [], isRepeat: false) == .pass)
    #expect(k.keyDown(53, flags: [], isRepeat: false) == .pass)
}

@Test func commandTabCommitsOnRelease() {
    var k = Keys()
    #expect(k.flagsChanged([]) == nil)
    #expect(k.keyDown(48, flags: .maskCommand, isRepeat: false) == .perform(.switcherStep(1)))
    #expect(k.keyDown(48, flags: [.maskCommand, .maskShift], isRepeat: false) == .perform(.switcherStep(-1)))
    #expect(k.flagsChanged(.maskCommand) == nil)
    #expect(k.flagsChanged([]) == .switcherCommit)
    #expect(k.flagsChanged([]) == nil)
    _ = k.keyDown(48, flags: .maskCommand, isRepeat: false)
    #expect(k.keyDown(53, flags: .maskCommand, isRepeat: false) == .perform(.switcherCancel))
    #expect(k.flagsChanged([]) == nil)
}

@Test func otherKeysDoNothingWhileTheListIsOpen() {
    var k = Keys()
    #expect(k.keyDown(12, flags: .maskCommand, isRepeat: false) == .pass)
    _ = k.keyDown(48, flags: .maskCommand, isRepeat: false)
    #expect(k.keyDown(12, flags: .maskCommand, isRepeat: false) == .swallow)
    #expect(k.keyDown(13, flags: [.maskCommand, .maskShift], isRepeat: false) == .swallow)
    // If macOS never reported Command being let go, typing must still work.
    #expect(k.keyDown(12, flags: [], isRepeat: false) == .pass)
    #expect(k.flagsChanged([]) == .switcherCommit)
    #expect(k.keyDown(12, flags: .maskCommand, isRepeat: false) == .pass)
}
