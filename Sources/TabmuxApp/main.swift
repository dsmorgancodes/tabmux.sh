import AppKit
import Sparkle
import TabmuxCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = Controller()
    private let settings = SettingsModel()
    private let login = LoginItem()
    private lazy var settingsWindow = SettingsWindow(model: settings, login: login)
    private let welcome = WelcomeModel()
    private lazy var welcomeWindow = WelcomeWindow(model: welcome, settings: settings, login: login)
    private lazy var updater = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self
    )
    private let update = NSMenuItem(
        title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: ""
    )
    private lazy var tap = KeyTap(shortcuts: settings.shortcuts) { [weak self] action in
        guard let self, self.isOn else { return }
        self.controller.perform(action)
        if case .toggleLayout(let layout) = action { self.settings.toggle(layout, on: self.controller.currentDesktop) }
    }
    private var item: NSStatusItem?
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
    private let buy = NSMenuItem(title: "Buy or Unlock tabmux…", action: #selector(showWelcome), keyEquivalent: "")
    private var paused = false
    /// True once macOS has let tabmux see the keyboard.
    private var running = false
    /// True after permission was taken away, until it is given again.
    private var lostPermission = false
    private var looksSinceLost = 0
    private var lastProbe = Date()
    /// False once the trial ends, until tabmux is unlocked.
    private var unlocked = false
    private var isOn: Bool { running && unlocked && !paused }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        status.isEnabled = false
        pause.target = self
        buy.target = self
        let open = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        open.target = self
        menu.addItem(status)
        menu.addItem(pause)
        menu.addItem(open)
        update.target = updater
        menu.addItem(update)
        menu.addItem(buy)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit tabmux", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = menuBarIcon()
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "tabmux"
        item.menu = menu
        self.item = item
        NSApp.mainMenu = windowMenu()

        settings.onChange = { [weak self] in self?.tap.use($0) }
        settings.onLayout = { [weak self] in self?.applyLayouts() }
        settings.onRecording = { [weak self] recording in
            guard let self else { return }
            controller.endSwitching()
            tap.record(recording ? { [weak self] in self?.settings.record($0) } : nil)
        }

        tick()
        if !running || !unlocked { welcomeWindow.show() }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        if running, !isStillAllowed() { stopRunning() }
        let isAllowed = running || AXIsProcessTrusted() && (!lostPermission || KeyTap.isAllowed())
        if welcome.hasPermission != isAllowed { welcome.hasPermission = isAllowed }
        welcome.checkTrial()
        let wasUnlocked = unlocked
        unlocked = welcome.canUse
        if !running, isAllowed, unlocked, tap.start() {
            running = true
            lostPermission = false
            tap.setEnabled(isOn)
            applyLayouts()
        } else if running, unlocked != wasUnlocked {
            // The trial ended, or a key was entered after it did.
            controller.endSwitching()
            tap.setEnabled(isOn)
            applyLayouts()
            if !unlocked { welcomeWindow.show() }
        }
        if lostPermission, !running {
            // Once could be a hiccup, which is not worth interrupting you for.
            looksSinceLost += 1
            if looksSinceLost == 2 { welcomeWindow.show() }
        }
        status.title = statusText
        buy.isHidden = welcome.license != nil
        pause.isEnabled = running && unlocked
        if settings.hasPermission != running { settings.hasPermission = running }
        if isOn { controller.tick() }
    }

    private func isStillAllowed() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard Date().timeIntervalSince(lastProbe) > 5 else { return true }
        lastProbe = Date()
        return KeyTap.isAllowed()
    }

    /// Accessibility was turned off while tabmux was running.
    private func stopRunning() {
        tap.stop()
        running = false
        lostPermission = true
        looksSinceLost = 0
        controller.endSwitching()
        applyLayouts()
    }

    private var statusText: String {
        if !unlocked { return welcome.daysLeft == nil ? "Not started yet" : "Free trial ended" }
        if !running { return "Waiting for Accessibility permission" }
        let state = paused ? "Paused" : "Running"
        guard welcome.license == nil, let days = welcome.daysLeft else { return state }
        return "\(state), \(days == 1 ? "last day" : "\(days) days left") of trial"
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

    private func applyLayouts() {
        // Without permission, or while paused, the choice is saved and used later.
        controller.isActive = isOn
        controller.firstOnRight = settings.firstOnRight
        controller.setLayouts(isOn ? settings.layouts : LayoutChoices())
    }

    @objc private func showSettings() {
        if running, unlocked { settingsWindow.show() } else { showWelcome() }
    }

    @objc private func showWelcome() {
        welcomeWindow.show()
    }

    @objc private func togglePause() {
        paused.toggle()
        pause.title = paused ? "Resume" : "Pause"
        controller.endSwitching()
        tap.setEnabled(isOn)
        applyLayouts()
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
        item?.button?.title = "•"
        update.title = "Update to \(found.displayVersionString)…"
    }

    func standardUserDriverWillFinishUpdateSession() {
        item?.button?.title = ""
        update.title = "Check for Updates…"
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
