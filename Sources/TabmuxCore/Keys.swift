import CoreGraphics

public enum Action: Equatable, Sendable {
    case focusSlot(Int)
    case moveToSlot(Int)
    /// Swaps the current window with window 1.
    case makeFirst
    case split(Int)
    /// 1 to grow, -1 to shrink.
    case resize(Int)
    /// Turns the layout on, or off when it is already on.
    case toggleLayout(Layout)
    case switcherStep(Int)
    case switcherCommit
    case switcherCancel
}

public enum KeyResult: Equatable, Sendable {
    /// Not ours: the app in front gets the key.
    case pass
    /// Ours, but nothing to do, such as a held-down number.
    case swallow
    case perform(Action)
}

/// Turns key presses into actions.
public struct Keys: Sendable {
    private static let escape: Int64 = 53

    private let actions: [Shortcut: Action]
    /// Letting go of any of these picks the highlighted window.
    private let switcherModifiers: Modifiers
    private var switching = false

    public init(_ shortcuts: Shortcuts = .defaults) {
        actions = shortcuts.actions
        switcherModifiers = shortcuts[.switchWindows]?.modifiers ?? []
    }

    public mutating func keyDown(_ code: Int64, flags: CGEventFlags, isRepeat: Bool) -> KeyResult {
        if code == Self.escape, switching {
            switching = false
            return .perform(.switcherCancel)
        }
        let held = Modifiers(flags)
        guard let action = actions[Shortcut(code, held)] else {
            // Otherwise Command-Q would quit the app you are leaving, not the one highlighted.
            return switching && held.isSuperset(of: switcherModifiers) ? .swallow : .pass
        }
        if case .switcherStep = action {
            switching = true
            return .perform(action)
        }
        if isRepeat { return .swallow }
        switching = false
        return .perform(action)
    }

    public mutating func flagsChanged(_ flags: CGEventFlags) -> Action? {
        guard switching, !Modifiers(flags).isSuperset(of: switcherModifiers) else { return nil }
        switching = false
        return .switcherCommit
    }
}
