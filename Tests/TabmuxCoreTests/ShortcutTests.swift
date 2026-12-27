import CoreGraphics
import Foundation
import Testing
@testable import TabmuxCore

@Test func changedShortcutReplacesTheOldOne() {
    var s = Shortcuts.defaults
    #expect(s.set(.splitTwo, to: Shortcut(2, [.control, .option])) == nil)
    var k = Keys(s)
    #expect(k.keyDown(2, flags: [.maskControl, .maskAlternate], isRepeat: false) == .perform(.split(2)))
    #expect(k.keyDown(19, flags: [.maskCommand, .maskShift], isRepeat: false) == .pass)
}

@Test func numberShortcutsChangeAllNine() {
    var s = Shortcuts.defaults
    #expect(s.set(.goToSlot, to: Shortcut(23, .option)) == nil)
    var k = Keys(s)
    #expect(k.keyDown(18, flags: .maskAlternate, isRepeat: false) == .perform(.focusSlot(1)))
    #expect(k.keyDown(25, flags: .maskAlternate, isRepeat: false) == .perform(.focusSlot(9)))
    #expect(k.keyDown(18, flags: .maskCommand, isRepeat: false) == .pass)
}

@Test func clashesAreRefused() {
    var s = Shortcuts.defaults
    #expect(s.set(.splitTwo, to: Shortcut(26, .command)) == .usedBy(.goToSlot))
    #expect(s.set(.goToSlot, to: Shortcut(18, [.shift, .command])) == .usedBy(.splitTwo))
    #expect(s.set(.splitTwo, to: Shortcut(48, [.shift, .command])) == .usedBy(.switchWindows))
    #expect(s == .defaults)
    s.turnOff(.goToSlot)
    #expect(s.set(.splitTwo, to: Shortcut(26, .command)) == nil)
}

@Test func unusableShortcutsAreRefused() {
    var s = Shortcuts.defaults
    #expect(s.set(.splitTwo, to: Shortcut(0, .shift)) == .needsModifier)
    #expect(s.set(.splitTwo, to: Shortcut(96, [])) == nil)
    #expect(s.set(.goToSlot, to: Shortcut(0, .command)) == .needsNumber)
    #expect(s.set(.switchWindows, to: Shortcut(48, [])) == .needsModifier)
    #expect(s.set(.switchWindows, to: Shortcut(48, [.shift, .option])) == .shiftGoesBack)
}

@Test func switcherCommitsWhenItsOwnModifierIsReleased() {
    var s = Shortcuts.defaults
    #expect(s.set(.switchWindows, to: Shortcut(48, .option)) == nil)
    var k = Keys(s)
    #expect(k.keyDown(48, flags: .maskCommand, isRepeat: false) == .pass)
    #expect(k.keyDown(48, flags: .maskAlternate, isRepeat: false) == .perform(.switcherStep(1)))
    #expect(k.flagsChanged([.maskAlternate, .maskShift]) == nil)
    #expect(k.flagsChanged([]) == .switcherCommit)
}

@Test func savedShortcutsComeBack() throws {
    var s = Shortcuts.defaults
    s.turnOff(.splitFour)
    #expect(s.set(.splitThree, to: Shortcut(99, [])) == nil)
    let back = try JSONDecoder().decode(Shortcuts.self, from: JSONEncoder().encode(s))
    #expect(back == s)
    #expect(back[.splitFour] == nil)
    #expect(back[.splitThree] == Shortcut(99, []))
    #expect(back[.goToSlot] == Shortcut(18, .command))
}
