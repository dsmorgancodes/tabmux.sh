import SwiftUI
import TabmuxCore

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var login: LoginItem

    var body: some View {
        Form {
            if !model.hasPermission {
                Section {
                    LabeledContent {
                        Button("Open System Settings", action: askForAccessibility)
                    } label: {
                        Text("tabmux needs permission")
                        Text("Turn on tabmux under Accessibility. Shortcuts can't work or be changed until then.")
                    }
                }
            }
            Section {
                Toggle("Open tabmux when I log in", isOn: Binding(get: { login.isOn }, set: login.set))
            }
            Section {
                Picker(selection: Binding(get: { model.layouts.everywhere }, set: model.setLayoutEverywhere)) {
                    Text("Off").tag(Layout.off)
                    Text("Evenly").tag(Layout.even)
                    Text("Half and stack").tag(Layout.halfAndStack)
                } label: {
                    Text("Keep every desktop filled")
                    Text(layoutDetail)
                }
                if model.layouts.everywhere == .halfAndStack || model.layouts.byDesktop.values.contains(.halfAndStack) {
                    Picker("Window 1 goes on the", selection: Binding(get: { model.firstOnRight }, set: model.setFirstOnRight)) {
                        Text("Left").tag(false)
                        Text("Right").tag(true)
                    }
                }
                row(.fillEvenly)
                row(.halfAndStack)
                row(.grow)
                row(.shrink)
            } header: {
                Text("Layout")
            } footer: {
                Text("These shortcuts change only the desktop you're on. The menu above sets every desktop.")
                    .foregroundStyle(.secondary)
            }
            Section("Windows") {
                row(.switchWindows)
                row(.goToSlot)
                row(.makeFirst)
                row(.moveToSlot)
            }
            Section {
                row(.splitTwo)
                row(.splitThree)
                row(.splitFour)
            } header: {
                Text("Split screen")
            } footer: {
                HStack {
                    Text("Press a split again to bring in the next group of windows.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore Defaults", action: model.restoreDefaults)
                        .disabled(model.shortcuts == .defaults)
                }
                .padding(.top, 6)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 640, maxWidth: 640, minHeight: 320, maxHeight: .infinity)
    }

    private var layoutDetail: String {
        switch model.layouts.everywhere {
        case .off: "Windows stay where you put them."
        case .even: "Every window gets an equal share."
        case .halfAndStack: "Window 1 gets half. The rest are stacked in the other half."
        }
    }

    private func row(_ command: Command) -> some View {
        let shortcut = model.shortcuts[command]
        return LabeledContent {
            HStack(spacing: 6) {
                Button { toggle(command) } label: { value(command, shortcut) }
                    .disabled(!model.hasPermission)
                    .accessibilityLabel("Change shortcut for \(command.title)")
                    .accessibilityValue(shortcut.map { keyCaps($0, for: command).joined(separator: " ") } ?? "Off")
                Button { model.turnOff(command) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .opacity(shortcut == nil ? 0 : 1)
                    .disabled(shortcut == nil)
                    .help("Turn off")
                    .accessibilityLabel("Turn off \(command.title)")
            }
        } label: {
            Text(command.title)
            if let detail = command.detail { Text(detail) }
            if let problem = model.problem, problem.command == command {
                Text(problem.text).foregroundStyle(.red)
            } else if let shortcut, let note = replaces(command, shortcut) {
                Text(note)
            }
        }
    }

    @ViewBuilder private func value(_ command: Command, _ shortcut: Shortcut?) -> some View {
        Group {
            if model.recording == command {
                Text(command.usesNumbers ? "Press keys + number" : "Press new keys")
                    .foregroundStyle(.tint)
            } else if let shortcut {
                Text(keyCaps(shortcut, for: command).joined(separator: " "))
            } else {
                Text("Off").foregroundStyle(.secondary)
            }
        }
        .frame(width: 140)
    }

    private func toggle(_ command: Command) {
        if model.recording == command { model.stopRecording() } else { model.startRecording(command) }
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private let login: LoginItem
    private lazy var window: NSWindow = {
        let content = NSHostingController(rootView: SettingsView(model: model, login: login))
        content.sizingOptions = [.minSize, .maxSize]
        let window = NSWindow(contentViewController: content)
        window.title = "tabmux Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        // Everything fits on most screens; on a small one the list scrolls.
        let room = (NSScreen.main?.visibleFrame.height ?? 800) - 60
        window.setContentSize(NSSize(width: 640, height: min(940, room)))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }()

    init(model: SettingsModel, login: LoginItem) {
        self.model = model
        self.login = login
    }

    func show() {
        login.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Recording takes every key, so it must end as soon as another window is in use.
    func windowDidResignKey(_ notification: Notification) {
        model.stopRecording()
    }

    func windowWillClose(_ notification: Notification) {
        model.stopRecording()
    }
}
