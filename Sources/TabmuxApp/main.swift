import AppKit
import Sparkle
import TabmuxCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = Controller()
    private let settings = SettingsModel()
    private lazy var settingsWindow = SettingsWindow(model: settings)
    private let welcome = WelcomeModel()
    private lazy var welcomeWindow = WelcomeWindow(model: welcome)
    private lazy var updater = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self
    )
    private let update = NSMenuItem(
        title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: ""
    )
    private lazy var tap = KeyTap(shortcuts: settings.shortcuts) { [weak self] action in
        guard let self, !self.paused else { return }
        self.controller.perform(action)
        if case .toggleLayout(let layout) = action { self.settings.toggle(layout) }
    }
    private var item: NSStatusItem?
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
    private var paused = false
    private var running = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        status.isEnabled = false
        pause.target = self
        let open = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        open.target = self
        menu.addItem(status)
        menu.addItem(pause)
        menu.addItem(open)
        update.target = updater
        menu.addItem(update)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit tabmux", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "tabmux"
        item.menu = menu
        self.item = item
        NSApp.mainMenu = windowMenu()

        settings.onChange = { [weak self] in self?.tap.use($0) }
        settings.onLayout = { [weak self] in self?.applyLayout($0) }
        settings.onRecording = { [weak self] recording in
            guard let self else { return }
            controller.endSwitching()
            tap.record(recording ? { [weak self] in self?.settings.record($0) } : nil)
        }

        tick()
        if !running { welcomeWindow.show() }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        let isAllowed = running || AXIsProcessTrusted()
        if welcome.hasPermission != isAllowed { welcome.hasPermission = isAllowed }
        if !running, isAllowed, welcome.license != nil, tap.start() {
            running = true
            applyLayout(settings.layout)
        }
        status.title = welcome.license == nil ? "Locked: open Settings to unlock"
            : !running ? "Waiting for Accessibility permission" : paused ? "Paused" : "Running"
        pause.isEnabled = running
        if settings.hasPermission != running { settings.hasPermission = running }
        if running, !paused { controller.tick() }
    }

    /// Opening tabmux again while it runs shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    /// The "Unlock" link on tabmux.sh after paying.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard welcome.license == nil, let key = urls.lazy.compactMap(License.key).first else { return }
        welcome.unlock(with: key)
        tick()
        welcomeWindow.show()
    }

    /// Never seen, but it makes Command-W, copy and paste work in tabmux's windows.
    private func windowMenu() -> NSMenu {
        let items = NSMenu()
        items.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        items.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        items.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        items.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        items.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let holder = NSMenuItem()
        holder.submenu = items
        let main = NSMenu()
        main.addItem(holder)
        return main
    }

    private func applyLayout(_ layout: Layout) {
        // Without permission, or while paused, the choice is saved and used later.
        controller.isActive = running && !paused
        controller.firstOnRight = settings.firstOnRight
        controller.setLayout(running && !paused ? layout : .off)
    }

    @objc private func showSettings() {
        if running { settingsWindow.show() } else { welcomeWindow.show() }
    }

    @objc private func togglePause() {
        paused.toggle()
        pause.title = paused ? "Resume" : "Pause"
        controller.endSwitching()
        tap.setEnabled(!paused)
        applyLayout(settings.layout)
        tick()
    }
}

/// tabmux has no Dock icon, so an update found in the background is shown in the menu bar.
extension AppDelegate: SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ found: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(
        _ handled: Bool, forUpdate found: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !handled else { return }
        item?.button?.title = "tabmux •"
        update.title = "Update to \(found.displayVersionString)…"
    }

    func standardUserDriverWillFinishUpdateSession() {
        item?.button?.title = "tabmux"
        update.title = "Check for Updates…"
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
