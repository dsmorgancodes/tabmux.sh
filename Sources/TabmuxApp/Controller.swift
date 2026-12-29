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
    /// Read together with `windows`, so the two always match.
    private var screens: [Screen] = []
    /// Windows sliding past on their way to or from a hidden desktop, and since when.
    private var passing: [CGWindowID: Date] = [:]
    private var lastPassing = Date.distantPast
    /// Shortcuts pressed while a monitor changes desktop, kept until it has arrived.
    private var held: [Action] = []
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
    private var seen: [String: (goal: Goal, frames: [CGRect], since: Date)] = [:]
    /// The desktop each monitor showed at the last look.
    private var showing: [CGDirectDisplayID: String] = [:]
    private var lastApplied = Date.distantPast
    private var moved: [CGWindowID: Date] = [:]
    private var looks: [DispatchWorkItem] = []
    /// Windows on screen at the look before this one.
    private var shownBefore: Set<CGWindowID> = []
    private var isLookDue = false
    private static let resizeStep: CGFloat = 0.05

    /// False while paused or without permission.
    var isActive = false
    /// Which side window 1 takes in half and stack.
    var firstOnRight = true
    /// Called to turn a layout on or off for a desktop. The choice comes back through `setLayouts`.
    var onToggle: (Layout, String) -> Void = { _, _ in }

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
        // Accessibility may not know the windows of a desktop you have not visited yet, but they slide past too.
        let all = Window.onScreen().map { $0.on(spaces(of: $0.id)) }
        let listed = ax.standard(among: all, existing: existing)
        screens = connectedScreens()
        let now = Date()
        passing = Dictionary(
            all.filter(screens.isPassing).map { ($0.id, passing[$0.id] ?? now) }, uniquingKeysWith: { first, _ in first }
        )
        if isChangingDesktop { lastPassing = now }
        let shown = listed.filter { passing[$0.id] == nil }
        shownBefore = Set(windows.keys)
        windows = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        order.update(shown: shown, existing: existing)
        recent.removeAll { !existing.contains($0) }
        for desktop in arrangers.keys { arrangers[desktop]?.forgetClosed(existing: existing) }
        moved = moved.filter { existing.contains($0.key) }
        current = findCurrent(frontToBack: listed)
        if let current { markUsed(current) }
    }

    /// True while a monitor changes desktop. Its windows are not where they seem, and macOS still says the
    /// old desktop is showing. The limit is for a window that macOS always lists this way.
    private var isChangingDesktop: Bool {
        passing.values.contains { Date().timeIntervalSince($0) < 3 }
    }

    /// Also true for a moment afterwards, because macOS can be late to say which app is in use.
    private var isArriving: Bool { isChangingDesktop || Date().timeIntervalSince(lastPassing) < 0.15 }

    /// Runs regularly to keep up with windows opening, closing and moving.
    func tick() {
        guard isActive else { return }
        refresh()
        guard !isChangingDesktop else {
            seen = [:]
            lookAgain(in: 0.2)
            return
        }
        // Wait for the mouse, so a window is never pulled away while it is being dragged.
        if NSEvent.pressedMouseButtons == 0 { fill(waitUntilSettled: true) }
    }

    private func lookAgain(in delay: TimeInterval) {
        guard !isLookDue else { return }
        isLookDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.isLookDue = false
            self?.tick()
        }
    }

    /// Desktops whose layout stays the same are left as they are.
    func setLayouts(_ new: LayoutChoices) {
        let old = layouts
        layouts = new
        arrangers = arrangers.filter { old[$0.key] == new[$0.key] }
        reached = reached.filter { old[$0.key] == new[$0.key] }
        guard isActive else { return }
        refresh()
        // Otherwise the next look arranges them, once the desktop has arrived.
        if !isChangingDesktop { fill(waitUntilSettled: false) }
    }

    func perform(_ action: Action) {
        let isListOpen = selected != nil
        switch action {
        case .switcherStep, .switcherCommit, .switcherCancel: if !isListOpen { refresh() }
        default: refresh()
        }
        guard held.isEmpty, isListOpen || !isArriving else {
            held.append(action)
            if held.count == 1 { releaseHeld(by: Date().addingTimeInterval(1.5)) }
            return
        }
        carryOut(action)
    }

    /// Carries out shortcuts pressed during a desktop change, on the desktop that arrives.
    private func releaseHeld(by limit: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.refresh()
            if self.isActive, self.isArriving, Date() < limit { return self.releaseHeld(by: limit) }
            let actions = self.held
            self.held = []
            guard self.isActive else { return }
            for action in actions {
                self.refresh()
                self.carryOut(action)
            }
        }
    }

    /// Expects `refresh` to have just run.
    private func carryOut(_ action: Action) {
        switch action {
        case .focusSlot(let slot):
            endSwitching()
            if let id = order.window(inSlot: slot) { focus(id) }
        case .moveToSlot(let slot):
            endSwitching()
            moveCurrent { order.move($0, toSlot: slot) }
        case .makeFirst:
            endSwitching()
            moveCurrent { order.swapWithFirst($0, among: swappable(with: $0)) }
        case .split(let count):
            endSwitching()
            split(count)
        case .resize(let direction):
            endSwitching()
            resize(by: CGFloat(direction) * Self.resizeStep)
        case .toggleLayout(let layout):
            endSwitching()
            onToggle(layout, currentDesktop)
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
    private func findCurrent(frontToBack listed: [Window]) -> CGWindowID? {
        if let switched, windows[switched.id] != nil, Date().timeIntervalSince(switched.at) < 0.3 { return switched.id }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        // Nothing is in use yet while the app's front window slides in. Its others are not in use either.
        return listed.first { $0.pid == pid }.flatMap { windows[$0.id]?.id }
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
    private var currentDesktop: String { currentScreen?.desktop ?? "" }

    /// The screen with the window in use, or the one with the menu bar in use when it is empty.
    private var currentScreen: Screen? {
        current.flatMap { windows[$0] }.flatMap { screens.holding($0) }
            ?? screens.first { $0.id == NSScreen.main?.displayID }
    }

    /// Windows on the same screen that the layout also arranges.
    private func swappable(with id: CGWindowID) -> [CGWindowID] {
        guard let screen = windows[id].flatMap({ screens.holding($0) }) else { return order.visible }
        if layouts[screen.desktop] == .off { return order.visible(on: screen, of: screens) }
        return arrangeable(on: screen)
    }

    private func arrangeable(on screen: Screen) -> [CGWindowID] {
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
        if isFirst { titles = [:] }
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
        guard let screen = currentScreen else { return }
        let ids = cycle.next(count, order: arrangeable(on: screen), focused: current)
        guard let first = ids.first, !ids.contains(where: ax.isFullScreen) else { return }
        apply(Arrangement(columns: ids.map { [$0] }), on: screen)
        ids.forEach(ax.raise)
        focus(first)
    }

    /// Arranges each screen whose windows have changed, if its desktop has a layout.
    private func fill(waitUntilSettled: Bool) {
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
            let ids = arrangeable(on: screen)
            let goal = Goal(layout: layout, firstOnRight: firstOnRight, ids: ids, area: screen.area)
            guard goal != reached[desktop]?.goal else { continue }
            if waitUntilSettled, !isOpenOrClose(goal, on: desktop) {
                // Mid-way through changing desktop, macOS can report a mix of both, and windows still move.
                let frames = ids.compactMap { windows[$0]?.frame }
                if seen[desktop]?.goal != goal || seen[desktop]?.frames != frames { seen[desktop] = (goal, frames, Date()) }
                let steady = seen[desktop].map { Date().timeIntervalSince($0.since) } ?? 0
                guard steady >= 0.2 else {
                    lookAgain(in: 0.205 - steady)
                    continue
                }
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
        return opened.isDisjoint(with: before.existing) && opened.isDisjoint(with: shownBefore) && closed.isDisjoint(with: existing)
    }

    private func resize(by change: CGFloat) {
        guard let id = current, let window = windows[id], ax.isResizable(id), !ax.isFullScreen(id),
              let screen = screens.holding(window) else { return }
        let frame = window.frame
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
