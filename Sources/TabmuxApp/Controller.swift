import AppKit
import TabmuxCore

/// Carries out the shortcuts.
final class Controller {
    private let ax = AXWindows()
    private let panel = SwitcherPanel()
    private var order = WindowOrder()
    private var cycle = SplitCycle()
    private var windows: [CGWindowID: Window] = [:]
    private var existing: Set<CGWindowID> = []
    /// The window in use.
    private var current: CGWindowID?
    /// The window tabmux last switched to. macOS takes a moment to report it as in use.
    private var switched: (id: CGWindowID, at: Date)?
    /// Most recently used first.
    private var recent: [CGWindowID] = []
    private var selected: CGWindowID?
    /// Read once each time the list opens, so a slow app cannot hold up every Tab.
    private var titles: [CGWindowID: String] = [:]
    private var pendingShow: DispatchWorkItem?

    /// What a screen should be showing. A change means its windows need arranging again.
    private struct Goal: Equatable {
        let layout: Layout
        let firstOnRight: Bool
        let ids: [CGWindowID]
        let area: CGRect
    }

    private var layouts = LayoutChoices()
    /// Each desktop is arranged by itself, so nothing here is shared between them.
    private var arrangers: [String: Arranger] = [:]
    /// The last arrangement on each desktop, from a layout or a split.
    private var arrangements: [String: Arrangement] = [:]
    private var reached: [String: (goal: Goal, existing: Set<CGWindowID>)] = [:]
    private var seen: [String: (goal: Goal, since: Date)] = [:]
    /// The desktop each monitor showed at the last look.
    private var showing: [CGDirectDisplayID: String] = [:]
    private var lastApplied = Date.distantPast
    private var moved: [CGWindowID: Date] = [:]
    private var looks: [DispatchWorkItem] = []
    private static let resizeStep: CGFloat = 0.05

    /// False while paused or without permission.
    var isActive = false
    /// Which side window 1 takes in half and stack.
    var firstOnRight = true

    init() {
        ax.onChange = { [weak self] in self?.lookSoon() }
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if name == NSWorkspace.didTerminateApplicationNotification,
                   let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.ax.forgetApp(app.processIdentifier)
                }
                self?.lookSoon()
            }
        }
    }

    /// Something changed. macOS can take a moment to update its list of windows, so look a few times.
    private func lookSoon() {
        looks.forEach { $0.cancel() }
        looks = [0, 0.04, 0.1, 0.2, 0.35].map { delay in
            let look = DispatchWorkItem { [weak self] in self?.tick() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: look)
            return look
        }
    }

    /// Notices new, closed and focused windows.
    func refresh() {
        existing = Window.existingIDs()
        let shown = ax.standard(among: Window.onScreen(), existing: existing)
        windows = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        order.update(shown: shown, existing: existing)
        recent.removeAll { !existing.contains($0) }
        for desktop in arrangers.keys { arrangers[desktop]?.forgetClosed(existing: existing) }
        moved = moved.filter { existing.contains($0.key) }
        current = findCurrent(frontToBack: shown)
        if let current { markUsed(current) }
    }

    /// Runs regularly to keep up with windows opening, closing and moving.
    func tick() {
        guard isActive else { return }
        refresh()
        // Wait for the mouse, so a window is never pulled away while it is being dragged.
        if NSEvent.pressedMouseButtons == 0 { fill(waitUntilSettled: true) }
    }

    /// Desktops whose layout stays the same are left as they are.
    func setLayouts(_ new: LayoutChoices) {
        let old = layouts
        layouts = new
        arrangers = arrangers.filter { old[$0.key] == new[$0.key] }
        reached = reached.filter { old[$0.key] == new[$0.key] }
        guard isActive else { return }
        refresh()
        fill(waitUntilSettled: false)
    }

    func perform(_ action: Action) {
        switch action {
        case .focusSlot(let slot):
            endSwitching()
            refresh()
            if let id = order.window(inSlot: slot) { focus(id) }
        case .moveToSlot(let slot):
            endSwitching()
            refresh()
            moveCurrent { order.move($0, toSlot: slot) }
        case .makeFirst:
            endSwitching()
            refresh()
            moveCurrent { order.swapWithFirst($0, among: swappable(with: $0)) }
        case .split(let count):
            endSwitching()
            refresh()
            split(count)
        case .resize(let direction):
            endSwitching()
            refresh()
            resize(by: CGFloat(direction) * Self.resizeStep)
        case .toggleLayout:
            // The app delegate saves the choice for `currentDesktop`, then calls setLayouts.
            endSwitching()
            refresh()
        case .switcherStep(let step):
            self.step(step)
        case .switcherCommit:
            let id = selected
            endSwitching()
            if let id { focus(id) }
        case .switcherCancel:
            endSwitching()
        }
    }

    func endSwitching() {
        pendingShow?.cancel()
        pendingShow = nil
        selected = nil
        titles = [:]
        panel.hide()
    }

    /// The front window of the app in use. Read from the window list because some apps,
    /// Chrome-based ones especially, do not always tell Accessibility which window has focus.
    private func findCurrent(frontToBack shown: [Window]) -> CGWindowID? {
        if let switched, windows[switched.id] != nil, Date().timeIntervalSince(switched.at) < 0.3 { return switched.id }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return shown.first { $0.pid == pid }?.id
    }

    private func moveCurrent(_ move: (CGWindowID) -> Void) {
        guard let id = current else { return }
        move(id)
        if layouts[currentDesktop] == .off { flashOrder(selecting: id) } else { fill(waitUntilSettled: false) }
    }

    /// Without a layout nothing on screen moves, so show the new order for a moment.
    private func flashOrder(selecting id: CGWindowID) {
        selected = id
        showPanel()
        selected = nil
        let work = DispatchWorkItem { [weak self] in self?.panel.hide() }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    /// The desktop in use.
    var currentDesktop: String { currentScreen(of: connectedScreens())?.desktop ?? "" }

    /// The screen with the window in use, or the one with the menu bar in use when it is empty.
    private func currentScreen(of screens: [Screen]) -> Screen? {
        current.flatMap { windows[$0] }.flatMap { screens.holding($0.frame) }
            ?? screens.first { $0.id == NSScreen.main?.displayID }
    }

    /// Windows on the same screen that the layout also arranges.
    private func swappable(with id: CGWindowID) -> [CGWindowID] {
        let screens = connectedScreens()
        guard let frame = windows[id]?.frame, let screen = screens.holding(frame) else { return order.visible }
        if layouts[screen.desktop] == .off { return order.visible(on: screen, of: screens) }
        return arrangeable(on: screen, of: screens)
    }

    private func arrangeable(on screen: Screen, of screens: [Screen]) -> [CGWindowID] {
        order.visible(on: screen, of: screens).filter(ax.isResizable)
    }

    private func markUsed(_ id: CGWindowID) {
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
    }

    private func focus(_ id: CGWindowID) {
        guard windows[id] != nil else { return }
        ax.focus(id)
        switched = (id, Date())
        current = id
        markUsed(id)
    }

    /// The first Tab picks the previous window, so a quick tap flips between two.
    /// Each further Tab moves through the slots.
    private func step(_ step: Int) {
        let isFirst = selected == nil
        if isFirst {
            refresh()
            titles = [:]
        }
        let ids = order.visible
        guard !ids.isEmpty else { return }

        let from = selected ?? current
        if isFirst, step > 0, let previous = recent.first(where: { $0 != from && windows[$0] != nil }) {
            selected = previous
        } else if let from, let index = ids.firstIndex(of: from) {
            selected = ids[(index + step + ids.count) % ids.count]
        } else {
            selected = step > 0 ? ids.first : ids.last
        }

        // Also stops a list shown after renumbering from closing this one.
        pendingShow?.cancel()
        if isFirst {
            // A quick flip should not flash the list.
            let work = DispatchWorkItem { [weak self] in self?.showPanel() }
            pendingShow = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        let ids = order.visible
        guard let selected, let index = ids.firstIndex(of: selected) else { return }
        if titles.isEmpty { titles = ax.titles(of: ids) }
        let rows = ids.enumerated().map { offset, id in
            let title = titles[id] ?? ""
            let app = windows[id]?.app ?? ""
            return "\(offset + 1)   \(app)" + (title.isEmpty || title == app ? "" : "  –  \(title)")
        }
        panel.show(rows, selected: index)
    }

    private func split(_ count: Int) {
        let screens = connectedScreens()
        guard let screen = currentScreen(of: screens) else { return }
        let ids = cycle.next(count, order: arrangeable(on: screen, of: screens), focused: current)
        guard let first = ids.first, !ids.contains(where: ax.isFullScreen) else { return }
        apply(Arrangement(columns: ids.map { [$0] }), on: screen)
        ids.forEach(ax.raise)
        focus(first)
    }

    /// Arranges each screen whose windows have changed, if its desktop has a layout.
    private func fill(waitUntilSettled: Bool) {
        let screens = connectedScreens()
        for screen in screens {
            let desktop = screen.desktop
            if showing.updateValue(desktop, forKey: screen.id) != desktop {
                // Windows opened while this desktop was out of sight are not opening now.
                reached[desktop]?.existing = existing
                seen[desktop] = nil
            }
            let layout = layouts[desktop]
            guard layout != .off else {
                reached[desktop] = nil
                continue
            }
            let ids = arrangeable(on: screen, of: screens)
            let goal = Goal(layout: layout, firstOnRight: firstOnRight, ids: ids, area: screen.area)
            guard goal != reached[desktop]?.goal else { continue }
            if waitUntilSettled, !isOpenOrClose(goal, on: desktop) {
                // Mid-way through changing desktop, macOS can report a mix of both.
                if seen[desktop]?.goal != goal { seen[desktop] = (goal, Date()) }
                guard let since = seen[desktop]?.since, Date().timeIntervalSince(since) >= 0.2 else { continue }
            }
            reached[desktop] = (goal, existing)
            guard !ids.isEmpty, !ids.contains(where: ax.isFullScreen) else { continue }
            let arrangement = arrangers[desktop, default: Arranger()]
                .arrange(layout, ids: ids, maxColumns: screen.maxColumns)
            apply(arrangement, on: screen)
        }
    }

    /// True when windows were only opened or closed, which is safe to act on at once.
    private func isOpenOrClose(_ goal: Goal, on desktop: String) -> Bool {
        guard let before = reached[desktop], before.goal.area == goal.area else { return false }
        let opened = Set(goal.ids).subtracting(before.goal.ids)
        let closed = Set(before.goal.ids).subtracting(goal.ids)
        return opened.isDisjoint(with: before.existing) && closed.isDisjoint(with: existing)
    }

    private func resize(by change: CGFloat) {
        guard let id = current, let frame = windows[id]?.frame, ax.isResizable(id), !ax.isFullScreen(id) else { return }
        let screens = connectedScreens()
        guard let screen = screens.holding(frame) else { return }
        let hasLayout = layouts[screen.desktop] != .off
        if var arrangement = arrangements[screen.desktop], arrangement.columns.count > 1, arrangement.ids.contains(id),
           Set(arrangement.ids).isSubset(of: order.visible(on: screen, of: screens)),
           hasLayout || isInPlace(id, frame, arrangement, screen) {
            guard arrangement.resize(id, by: change) else { return }
            if hasLayout { arrangers[screen.desktop, default: Arranger()].keep(arrangement) }
            apply(arrangement, on: screen)
            return
        }
        // Not part of a split or layout, so change this window alone, from its middle.
        let area = screen.area
        let width = min(max(frame.width + area.width * change, area.width * 0.1), area.width)
        let left = min(max(frame.midX - width / 2, area.minX), area.maxX - width)
        ax.setFrame(CGRect(x: left.rounded(), y: frame.minY, width: width.rounded(), height: frame.height), of: id, in: area)
    }

    /// False once you have moved a window out of its split. Allows for apps that round their size.
    private func isInPlace(_ id: CGWindowID, _ frame: CGRect, _ arrangement: Arrangement, _ screen: Screen) -> Bool {
        // Windows may still be on their way there.
        if Date().timeIntervalSince(lastApplied) < 1 { return true }
        guard let expected = frames(arrangement, on: screen).first(where: { $0.id == id })?.frame else { return false }
        return abs(frame.minX - expected.minX) < 40 && abs(frame.width - expected.width) < 40
    }

    private func apply(_ arrangement: Arrangement, on screen: Screen) {
        arrangements[screen.desktop] = arrangement
        lastApplied = Date()
        for (id, frame) in frames(arrangement, on: screen) where windows[id]?.frame != frame || isMoving(id) {
            moved[id] = Date()
            ax.setFrame(frame, of: id, in: screen.area)
        }
    }

    /// True when a window was moved too recently for its reported place to be trusted.
    private func isMoving(_ id: CGWindowID) -> Bool {
        moved[id].map { Date().timeIntervalSince($0) < 1 } ?? false
    }

    private func frames(_ arrangement: Arrangement, on screen: Screen) -> [(id: CGWindowID, frame: CGRect)] {
        arrangement.frames(in: screen.area, mirrored: layouts[screen.desktop] == .halfAndStack && firstOnRight)
    }
}
