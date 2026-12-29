import SwiftUI
import TabmuxCore

/// What stands between opening tabmux and using it.
final class WelcomeModel: ObservableObject {
    @Published private(set) var license: License?
    @Published var hasPermission = false
    @Published var keyIsWrong = false

    /// Days left in the trial, counting today. Nil before it starts.
    @Published private(set) var daysLeft: Int?

    /// True with a license or during the trial.
    var canUse: Bool { license != nil || (daysLeft ?? 0) > 0 }

    private let store: UserDefaults
    private let publicKey: String
    private let trialStore: TrialStore
    private var trial: Trial?
    private static let key = "license"

    init(
        store: UserDefaults = .standard, publicKey: String = Bundle.main.licensePublicKey,
        trialFile: URL = TrialStore.standardFile
    ) {
        self.store = store
        trialStore = TrialStore(store: store, file: trialFile)
        trial = trialStore.load()
        self.publicKey = publicKey
        license = store.string(forKey: Self.key).flatMap { License(key: $0, publicKey: publicKey) }
        checkTrial()
    }

    func startTrial() {
        guard trial == nil else { return }
        let new = Trial(started: Date())
        trial = new
        trialStore.save(new)
        checkTrial()
    }

    /// Runs often, so it only saves once an hour.
    func checkTrial(at now: Date = Date()) {
        guard var current = trial else { return }
        if now.timeIntervalSince(current.latest) > 3600 {
            current.see(now)
            trial = current
            trialStore.save(current)
        }
        let left = current.daysLeft(at: now)
        if left != daysLeft { daysLeft = left }
    }

    func unlock(with key: String) {
        guard let license = License(key: key, publicKey: publicKey) else {
            keyIsWrong = true
            return
        }
        keyIsWrong = false
        self.license = license
        store.set(license.key, forKey: Self.key)
    }
}

private extension Bundle {
    var licensePublicKey: String { object(forInfoDictionaryKey: "TabmuxLicenseKey") as? String ?? "" }
}

struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var settings: SettingsModel
    @ObservedObject var login: LoginItem
    let close: () -> Void
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to tabmux").font(.title2.bold())
                    Text("Like tmux, for your whole Mac.").foregroundStyle(.secondary)
                }
            }
            step(1, firstTitle, done: model.canUse) { unlock }
            step(2, "Let tabmux move your windows", done: model.hasPermission) { permission }
            if model.canUse, model.hasPermission {
                step(3, "You're ready", done: true) { ready }
            }
        }
        .padding(28)
        .frame(width: 520, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ number: Int, _ title: String, done: Bool, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2)
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .accessibilityLabel(done ? "Done" : "Step \(number)")
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content()
            }
        }
    }

    private var firstTitle: String {
        if model.license != nil { return "tabmux is unlocked" }
        switch model.daysLeft {
        case nil: return "Try tabmux free for 14 days"
        case 0: return "Your free trial has ended"
        case 1: return "Last day of your free trial"
        case let days?: return "\(days) days left in your free trial"
        }
    }

    @ViewBuilder private var unlock: some View {
        if model.license == nil {
            switch model.daysLeft {
            case nil: Text("Every feature is included. After that, tabmux costs $5, once, with every future update.")
            case 0: Text("Keep using tabmux for $5, once. Every future update is included. Your shortcuts and layout are saved.")
            default: Text("Every feature is included. Keep tabmux for $5, once, with every future update.")
            }
            HStack {
                if model.daysLeft == nil {
                    Button("Start Free Trial", action: model.startTrial).buttonStyle(.borderedProminent)
                }
                Button("Buy tabmux for $5") { NSWorkspace.shared.open(URL(string: "https://tabmux.sh/buy")!) }
            }
            Text("Already paid? Paste your license key.").foregroundStyle(.secondary).padding(.top, 4)
            HStack {
                TextField("License key", text: $key).onSubmit(submit)
                Button("Unlock", action: submit).disabled(key.isEmpty)
            }
            if model.keyIsWrong {
                Text("That key doesn't work. Copy the whole key from your tabmux.sh page and try again.")
                    .foregroundStyle(.red)
            }
        } else {
            Text("Thank you. Every future update is included.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var permission: some View {
        if model.hasPermission {
            Text("Allowed.").foregroundStyle(.secondary)
        } else {
            Text("macOS asks before any app can do this. Turn on tabmux in the Accessibility list. tabmux doesn't record what you type.")
            Button("Open Accessibility Settings", action: askForAccessibility)
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(hints)
            Toggle("Open tabmux when I log in", isOn: Binding(get: { login.isOn }, set: login.set))
            Button("Start using tabmux", action: close).keyboardShortcut(.defaultAction)
        }
    }

    /// Names the keys as they are set now, on this keyboard.
    private var hints: String {
        func keys(_ command: Command) -> String? {
            settings.shortcuts[command].map { keyCaps($0, for: command).joined(separator: " ") }
        }
        return [
            keys(.switchWindows).map { "Tap \($0) to flip between two windows." },
            keys(.fillEvenly).map { "Press \($0) to fill your desktop evenly." },
            "To change a shortcut, click the tabmux logo in the menu bar.",
        ].compactMap { $0 }.joined(separator: " ")
    }

    private func submit() { model.unlock(with: key) }
}

/// Adds tabmux to the Accessibility list and shows the list.
func askForAccessibility() {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
    _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
}

final class WelcomeWindow {
    private let model: WelcomeModel
    private let settings: SettingsModel
    private let login: LoginItem
    private lazy var window: NSWindow = {
        let view = WelcomeView(model: model, settings: settings, login: login) { [weak self] in self?.window.close() }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "tabmux"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()

    init(model: WelcomeModel, settings: SettingsModel, login: LoginItem) {
        self.model = model
        self.settings = settings
        self.login = login
    }

    func show() {
        login.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
