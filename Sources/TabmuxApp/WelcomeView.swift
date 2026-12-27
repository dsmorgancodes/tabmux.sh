import ServiceManagement
import SwiftUI
import TabmuxCore

/// What stands between opening tabmux and using it.
final class WelcomeModel: ObservableObject {
    @Published private(set) var license: License?
    @Published var hasPermission = false
    @Published var keyIsWrong = false
    @Published private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled

    private let store: UserDefaults
    private let publicKey: String
    private static let key = "license"

    init(store: UserDefaults = .standard, publicKey: String = Bundle.main.licensePublicKey) {
        self.store = store
        self.publicKey = publicKey
        license = store.string(forKey: Self.key).flatMap { License(key: $0, publicKey: publicKey) }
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

    func setOpensAtLogin(_ opens: Bool) {
        try? opens ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private extension Bundle {
    var licensePublicKey: String { object(forInfoDictionaryKey: "TabmuxLicenseKey") as? String ?? "" }
}

struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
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
            step(1, "Unlock tabmux", done: model.license != nil) { unlock }
            step(2, "Let tabmux move your windows", done: model.hasPermission) { permission }
            if model.license != nil, model.hasPermission {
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

    @ViewBuilder private var unlock: some View {
        if model.license == nil {
            Text("tabmux costs $5, once. Every future update is included.")
            Button("Buy tabmux for $5") { NSWorkspace.shared.open(URL(string: "https://tabmux.sh/buy")!) }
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
            Text("Tap ⌘ Tab to flip between two windows. Press ⌥ ⇧ E to fill your desktop evenly. Change any shortcut from “tabmux” in the menu bar.")
            Toggle("Open tabmux when I log in", isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
            Button("Start using tabmux", action: close).keyboardShortcut(.defaultAction)
        }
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
    private lazy var window: NSWindow = {
        let view = WelcomeView(model: model) { [weak self] in self?.window.close() }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "tabmux"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()

    init(model: WelcomeModel) {
        self.model = model
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
