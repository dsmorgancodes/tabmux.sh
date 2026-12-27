import CoreGraphics

public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = Modifiers(rawValue: 1)
    public static let option = Modifiers(rawValue: 2)
    public static let shift = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)

    public init(_ flags: CGEventFlags) {
        var held: Modifiers = []
        if flags.contains(.maskControl) { held.insert(.control) }
        if flags.contains(.maskAlternate) { held.insert(.option) }
        if flags.contains(.maskShift) { held.insert(.shift) }
        if flags.contains(.maskCommand) { held.insert(.command) }
        self = held
    }

    /// In the order macOS menus show them.
    public var symbols: [String] {
        let all: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return all.filter { contains($0.0) }.map(\.1)
    }
}

public struct Shortcut: Codable, Hashable, Sendable {
    public let code: Int64
    public let modifiers: Modifiers

    public init(_ code: Int64, _ modifiers: Modifiers) {
        self.code = code
        self.modifiers = modifiers
    }

    static let digits: [Int64: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
    ]
    /// F1 to F20, which are safe to use without a modifier.
    static let functionKeys: Set<Int64> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]
}

/// Something a shortcut can be set for.
public enum Command: String, CaseIterable, Sendable {
    case switchWindows, goToSlot, makeFirst, moveToSlot, splitTwo, splitThree, splitFour
    case grow, shrink, fillEvenly, halfAndStack

    /// These use the numbers 1 to 9, so only the modifiers can change.
    public var usesNumbers: Bool { self == .goToSlot || self == .moveToSlot }
}

public enum ShortcutProblem: Equatable, Sendable {
    case needsModifier
    case needsNumber
    /// Shift goes backwards through the window list.
    case shiftGoesBack
    case usedBy(Command)
}

/// The shortcut chosen for each command.
public struct Shortcuts: Codable, Equatable, Sendable {
    private var chosen: [String: Shortcut?]

    public static let defaults = Shortcuts(chosen: [:])
    private static let standard: [Command: Shortcut] = [
        .switchWindows: Shortcut(48, .command),
        .goToSlot: Shortcut(18, .command),
        .moveToSlot: Shortcut(18, [.control, .command]),
        .makeFirst: Shortcut(36, [.option, .shift]),
        .splitTwo: Shortcut(19, [.shift, .command]),
        .splitThree: Shortcut(20, [.shift, .command]),
        .splitFour: Shortcut(21, [.shift, .command]),
        .grow: Shortcut(24, [.option, .shift]),
        .shrink: Shortcut(27, [.option, .shift]),
        .fillEvenly: Shortcut(14, [.option, .shift]),
        .halfAndStack: Shortcut(4, [.option, .shift]),
    ]

    /// Nil when the command is turned off.
    public subscript(_ command: Command) -> Shortcut? {
        if let choice = chosen[command.rawValue] { return choice }
        return Self.standard[command]
    }

    public mutating func turnOff(_ command: Command) {
        chosen.updateValue(nil, forKey: command.rawValue)
    }

    /// Changes nothing and says why when the shortcut cannot be used.
    public mutating func set(_ command: Command, to shortcut: Shortcut) -> ShortcutProblem? {
        if command.usesNumbers, Shortcut.digits[shortcut.code] == nil { return .needsNumber }
        let needsModifier = command.usesNumbers || command == .switchWindows
            || !Shortcut.functionKeys.contains(shortcut.code)
        if needsModifier, shortcut.modifiers.subtracting(.shift).isEmpty { return .needsModifier }
        if command == .switchWindows, shortcut.modifiers.contains(.shift) { return .shiftGoesBack }

        let wanted = Self.actions(command, shortcut)
        for other in Command.allCases where other != command {
            guard let taken = self[other] else { continue }
            if Self.actions(other, taken).keys.contains(where: { wanted[$0] != nil }) { return .usedBy(other) }
        }
        chosen.updateValue(shortcut, forKey: command.rawValue)
        return nil
    }

    /// Every key press that does something.
    var actions: [Shortcut: Action] {
        Command.allCases.reduce(into: [:]) { all, command in
            guard let shortcut = self[command] else { return }
            all.merge(Self.actions(command, shortcut)) { first, _ in first }
        }
    }

    private static func actions(_ command: Command, _ shortcut: Shortcut) -> [Shortcut: Action] {
        func numbered(_ action: (Int) -> Action) -> [Shortcut: Action] {
            Dictionary(uniqueKeysWithValues: Shortcut.digits.map { code, digit in
                (Shortcut(code, shortcut.modifiers), action(digit))
            })
        }
        switch command {
        case .switchWindows:
            let back = Shortcut(shortcut.code, shortcut.modifiers.union(.shift))
            return [shortcut: .switcherStep(1), back: .switcherStep(-1)]
        case .goToSlot: return numbered(Action.focusSlot)
        case .moveToSlot: return numbered(Action.moveToSlot)
        case .makeFirst: return [shortcut: .makeFirst]
        case .splitTwo: return [shortcut: .split(2)]
        case .splitThree: return [shortcut: .split(3)]
        case .splitFour: return [shortcut: .split(4)]
        case .grow: return [shortcut: .resize(1)]
        case .shrink: return [shortcut: .resize(-1)]
        case .fillEvenly: return [shortcut: .toggleLayout(.even)]
        case .halfAndStack: return [shortcut: .toggleLayout(.halfAndStack)]
        }
    }
}
