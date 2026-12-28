import Foundation
import TabmuxCore

/// Holds the shortcuts, saves changes, and records new ones.
final class SettingsModel: ObservableObject {
    @Published private(set) var shortcuts: Shortcuts
    @Published private(set) var layouts: LayoutChoices
    @Published private(set) var firstOnRight: Bool
    @Published private(set) var recording: Command?
    @Published private(set) var problem: (command: Command, text: String)?
    /// False until macOS allows tabmux to see the keyboard.
    @Published var hasPermission = false

    /// Called with a new set of shortcuts.
    var onChange: (Shortcuts) -> Void = { _ in }
    var onLayout: () -> Void = {}
    /// Called with true to send the next key press to `record`, and false to stop.
    var onRecording: (Bool) -> Void = { _ in }

    private let store: UserDefaults
    private static let key = "shortcuts"
    private static let layoutKey = "layout"
    private static let desktopLayoutsKey = "desktopLayouts"
    private static let sideKey = "firstOnRight"
    private static let escape: Int64 = 53

    init(store: UserDefaults = .standard) {
        self.store = store
        shortcuts = store.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Shortcuts.self, from: $0) } ?? .defaults
        let byDesktop = store.dictionary(forKey: Self.desktopLayoutsKey) as? [String: String] ?? [:]
        layouts = LayoutChoices(
            everywhere: store.string(forKey: Self.layoutKey).flatMap(Layout.init) ?? .off,
            byDesktop: byDesktop.compactMapValues(Layout.init)
        )
        firstOnRight = store.object(forKey: Self.sideKey) as? Bool ?? true
    }

    func setFirstOnRight(_ new: Bool) {
        firstOnRight = new
        store.set(new, forKey: Self.sideKey)
        onLayout()
    }

    func setLayoutEverywhere(_ new: Layout) {
        layouts.setEverywhere(new)
        saveLayouts()
    }

    func toggle(_ layout: Layout, on desktop: String) {
        layouts.toggle(layout, on: desktop)
        saveLayouts()
    }

    private func saveLayouts() {
        store.set(layouts.everywhere.rawValue, forKey: Self.layoutKey)
        store.set(layouts.byDesktop.mapValues(\.rawValue), forKey: Self.desktopLayoutsKey)
        onLayout()
    }

    func startRecording(_ command: Command) {
        problem = nil
        recording = command
        onRecording(true)
    }

    func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        onRecording(false)
    }

    /// Takes one key press, whether or not it can be used, so the keyboard is never held for long.
    func record(_ shortcut: Shortcut) {
        guard let command = recording else { return }
        stopRecording()
        if shortcut == Shortcut(Self.escape, []) { return }
        var changed = shortcuts
        if let problem = changed.set(command, to: shortcut) {
            self.problem = (command, problem.text)
        } else {
            save(changed)
        }
    }

    func turnOff(_ command: Command) {
        stopRecording()
        problem = nil
        var changed = shortcuts
        changed.turnOff(command)
        save(changed)
    }

    func restoreDefaults() {
        stopRecording()
        problem = nil
        save(.defaults)
    }

    private func save(_ changed: Shortcuts) {
        shortcuts = changed
        store.set(try? JSONEncoder().encode(changed), forKey: Self.key)
        onChange(changed)
    }
}

extension Command {
    var title: String {
        switch self {
        case .switchWindows: "Switch windows"
        case .goToSlot: "Go to a window"
        case .makeFirst: "Make this window 1"
        case .moveToSlot: "Give a window a number"
        case .splitTwo: "Split in two"
        case .splitThree: "Split in three"
        case .splitFour: "Split in four"
        case .grow: "Make window wider"
        case .shrink: "Make window narrower"
        case .fillEvenly: "Fill evenly, on or off"
        case .halfAndStack: "Half and stack, on or off"
        }
    }

    var detail: String? {
        switch self {
        case .switchWindows: "Tap to flip to the last window. Hold to step through your order; add Shift to go back."
        case .goToSlot: "Opens the window with that number."
        case .makeFirst: "Swaps the window you're in with window 1."
        case .moveToSlot: "Moves the window you're in to that number."
        default: nil
        }
    }
}

private extension ShortcutProblem {
    var text: String {
        switch self {
        case .needsModifier: "Include Command, Option or Control."
        case .needsNumber: "Hold the keys you want and press any number from 1 to 9."
        case .shiftGoesBack: "Leave out Shift. It steps backwards through your windows."
        case .usedBy(let other): "Already used by “\(other.title)”. Change that one first."
        }
    }
}

/// What a shortcut takes over from macOS or other apps.
func replaces(_ command: Command, _ shortcut: Shortcut) -> String? {
    if command == .goToSlot, shortcut.modifiers == .command {
        return "Replaces tab switching in browsers and terminals."
    }
    let screenshots: [Shortcut] = [Shortcut(20, [.shift, .command]), Shortcut(21, [.shift, .command])]
    if !command.usesNumbers, screenshots.contains(shortcut) {
        return "Replaces a Mac screenshot shortcut. Shift-Command-5 still works."
    }
    if command == .shrink, shortcut == Shortcut(27, [.option, .shift]) {
        return "Replaces typing a long dash (—)."
    }
    return nil
}
