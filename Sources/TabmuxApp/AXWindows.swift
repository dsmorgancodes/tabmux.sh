import AppKit
import ApplicationServices
import TabmuxCore

// Private, but the only way to match an Accessibility window to its window number.
// Amethyst, yabai and AeroSpace rely on it too.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Reads and controls other apps' windows. Needs Accessibility permission.
///
/// Changes to windows are sent from a queue for each app, so a slow app holds up neither
/// tabmux nor the other apps.
final class AXWindows {
    private struct Entry {
        let element: AXUIElement
        let pid: pid_t
        let isResizable: Bool
    }

    /// Called on the main thread when a window opens, closes, hides or gains focus.
    var onChange: () -> Void = {}

    /// Every standard window found so far.
    private var known: [CGWindowID: Entry] = [:]
    /// Windows on screen that Accessibility does not call standard, and since when. New windows can be late.
    private var unconfirmed: [CGWindowID: Date] = [:]
    private static let patience: TimeInterval = 5
    /// Apps too busy to answer. Each wait is longer, because asking holds up tabmux.
    private var slow: [pid_t: (retry: Date, wait: TimeInterval)] = [:]

    private var observers: [pid_t: AXObserver] = [:]
    private var queues: [pid_t: DispatchQueue] = [:]
    private let lock = NSLock()
    /// Where each window should go next. A newer place replaces one not yet carried out.
    private var targets: [CGWindowID: (frame: CGRect, area: CGRect)] = [:]

    /// Keeps real windows and drops palettes, popovers and other helpers.
    func standard(among windows: [Window], existing: Set<CGWindowID>) -> [Window] {
        let shown = Set(windows.map(\.id))
        known = known.filter { existing.contains($0.key) }
        // macOS calls a minimized window a dialog, so ask again each time one comes back.
        unconfirmed = unconfirmed.filter { shown.contains($0.key) }

        let now = Date()
        let unknown = windows.filter { window in
            known[window.id] == nil
                && now.timeIntervalSince(unconfirmed[window.id] ?? now) < Self.patience
                && now >= (slow[window.pid]?.retry ?? now)
        }
        for pid in Set(unknown.map(\.pid)) where pid != getpid() {
            guard learnWindows(of: pid) else {
                let wait = min((slow[pid]?.wait ?? 0.5) * 2, 8)
                slow[pid] = (Date().addingTimeInterval(wait), wait)
                continue
            }
            slow[pid] = nil
            for window in unknown where window.pid == pid && known[window.id] == nil && unconfirmed[window.id] == nil {
                unconfirmed[window.id] = now
            }
        }
        return windows.filter { known[$0.id] != nil }
    }

    /// Returns false when the app is too busy to answer, so that nothing is assumed about its windows.
    private func learnWindows(of pid: pid_t) -> Bool {
        let (elements, error): ([AXUIElement]?, AXError) = read(kAXWindowsAttribute, of: app(pid))
        guard error != .cannotComplete else { return false }
        watch(pid)
        var answered = true
        for element in elements ?? [] {
            guard let id = windowID(element), known[id] == nil else { continue }
            AXUIElementSetMessagingTimeout(element, 0.3)
            let (subrole, error): (String?, AXError) = read(kAXSubroleAttribute, of: element)
            guard error != .cannotComplete else { answered = false; continue }
            guard subrole == kAXStandardWindowSubrole else { continue }
            var resizable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &resizable) != .cannotComplete
            else { answered = false; continue }
            known[id] = Entry(element: element, pid: pid, isResizable: resizable.boolValue)
            if let observer = observers[pid] { add(kAXUIElementDestroyedNotification, of: element, to: observer) }
        }
        return answered
    }

    func forgetApp(_ pid: pid_t) {
        observers[pid] = nil
        queues[pid] = nil
        slow[pid] = nil
    }

    func isResizable(_ id: CGWindowID) -> Bool {
        known[id]?.isResizable == true
    }

    func isFullScreen(_ id: CGWindowID) -> Bool {
        known[id].flatMap { attribute("AXFullScreen", of: $0.element) } ?? false
    }

    /// After one window of an app fails to answer, the rest of that app's are skipped.
    func titles(of ids: [CGWindowID]) -> [CGWindowID: String] {
        var busy: Set<pid_t> = []
        return ids.reduce(into: [:]) { titles, id in
            guard let entry = known[id], !busy.contains(entry.pid) else { return }
            let (title, error): (String?, AXError) = read(kAXTitleAttribute, of: entry.element)
            if error == .cannotComplete { busy.insert(entry.pid) }
            titles[id] = title ?? ""
        }
    }

    func focus(_ id: CGWindowID) {
        guard let entry = known[id] else { return }
        let app = app(entry.pid)
        queue(entry.pid).async {
            AXUIElementSetAttributeValue(entry.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(entry.element, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }

    func raise(_ id: CGWindowID) {
        guard let entry = known[id] else { return }
        queue(entry.pid).async { AXUIElementPerformAction(entry.element, kAXRaiseAction as CFString) }
    }

    /// A window that cannot get as small as `frame` is kept inside `area`, off the next monitor.
    func setFrame(_ frame: CGRect, of id: CGWindowID, in area: CGRect) {
        guard let entry = known[id] else { return }
        lock.withLock { targets[id] = (frame, area) }
        let app = app(entry.pid)
        queue(entry.pid).async { [self] in
            guard let (frame, area) = lock.withLock({ targets.removeValue(forKey: id) }) else { return }
            // Chrome and similar apps animate every step while this is on, which is very slow.
            let enhanced = "AXEnhancedUserInterface"
            let wasEnhanced: Bool = attribute(enhanced, of: app) ?? false
            if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced as CFString, kCFBooleanFalse) }
            place(entry.element, at: frame)
            keep(entry.element, placedAt: frame, in: area)
            if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced as CFString, kCFBooleanTrue) }
        }
    }

    private func place(_ element: AXUIElement, at frame: CGRect) {
        var origin = frame.origin
        var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return }
        // Size is set twice because macOS limits it to what fits at the old position.
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, extent)
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, extent)
    }

    private func keep(_ element: AXUIElement, placedAt frame: CGRect, in area: CGRect) {
        func isTooBig(_ size: CGSize) -> Bool { size.width > frame.width + 1 || size.height > frame.height + 1 }
        guard let first = size(of: element), isTooBig(first) else { return }
        // Some apps resize a moment later.
        Thread.sleep(forTimeInterval: 0.05)
        guard let size = size(of: element), isTooBig(size) else { return }
        var origin = CGPoint(
            x: max(area.minX, min(frame.minX, area.maxX - size.width)),
            y: max(area.minY, min(frame.minY, area.maxY - size.height))
        )
        guard origin != frame.origin, let position = AXValueCreate(.cgPoint, &origin) else { return }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
        // It was only slow if it fits after all, so put it back where it belongs.
        Thread.sleep(forTimeInterval: 0.25)
        origin = frame.origin
        guard let last = self.size(of: element), !isTooBig(last), let wanted = AXValueCreate(.cgPoint, &origin) else { return }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, wanted)
    }

    private func size(of element: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        var size = CGSize.zero
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    private func watch(_ pid: pid_t) {
        guard observers[pid] == nil else { return }
        let callback: AXObserverCallback = { _, _, _, context in
            Unmanaged<AXWindows>.fromOpaque(context!).takeUnretainedValue().onChange()
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, callback, &created) == .success, let observer = created else { return }
        let app = app(pid)
        // An app that is still starting refuses; it is tried again with its next new window.
        guard add(kAXWindowCreatedNotification, of: app, to: observer) else { return }
        for name in [
            kAXFocusedWindowChangedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
            kAXApplicationHiddenNotification, kAXApplicationShownNotification,
        ] { add(name, of: app, to: observer) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        observers[pid] = observer
    }

    @discardableResult
    private func add(_ name: String, of element: AXUIElement, to observer: AXObserver) -> Bool {
        AXObserverAddNotification(observer, element, name as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success
    }

    private func queue(_ pid: pid_t) -> DispatchQueue {
        if let queue = queues[pid] { return queue }
        let queue = DispatchQueue(label: "sh.tabmux.app.\(pid)", qos: .userInteractive)
        queues[pid] = queue
        return queue
    }

    private func app(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.3)
        return element
    }

    private func windowID(_ element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(element, &id) == .success && id != 0 ? id : nil
    }

    private func attribute<T>(_ name: String, of element: AXUIElement) -> T? {
        read(name, of: element).0
    }

    /// The error is `.cannotComplete` when the app did not answer in time.
    private func read<T>(_ name: String, of element: AXUIElement) -> (T?, AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (error == .success ? value as? T : nil, error)
    }
}
