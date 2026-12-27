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
        let isStandard: Bool
        let isResizable: Bool
    }

    /// Called on the main thread when a window opens, closes, hides or gains focus.
    var onChange: () -> Void = {}

    private var known: [CGWindowID: Entry] = [:]
    /// Windows Accessibility has not reported, and since when. New windows can be late.
    private var missing: [CGWindowID: Date] = [:]
    private static let patience: TimeInterval = 5

    private var observers: [pid_t: AXObserver] = [:]
    private var queues: [pid_t: DispatchQueue] = [:]
    private let lock = NSLock()
    /// Where each window should go next. A newer place replaces one not yet carried out.
    private var targets: [CGWindowID: CGRect] = [:]

    /// Keeps real windows and drops palettes, popovers and other helpers.
    func standard(among windows: [Window], existing: Set<CGWindowID>) -> [Window] {
        known = known.filter { existing.contains($0.key) }
        missing = missing.filter { existing.contains($0.key) }

        let now = Date()
        let unknown = windows.filter { window in
            known[window.id] == nil && missing[window.id].map { now.timeIntervalSince($0) < Self.patience } ?? true
        }
        for pid in Set(unknown.map(\.pid)) where pid != getpid() {
            watch(pid)
            let elements: [AXUIElement] = attribute(kAXWindowsAttribute, of: app(pid)) ?? []
            for element in elements {
                guard let id = windowID(element), known[id] == nil else { continue }
                AXUIElementSetMessagingTimeout(element, 0.3)
                let subrole: String? = attribute(kAXSubroleAttribute, of: element)
                var resizable: DarwinBoolean = false
                AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &resizable)
                known[id] = Entry(
                    element: element, pid: pid,
                    isStandard: subrole == kAXStandardWindowSubrole, isResizable: resizable.boolValue
                )
                if let observer = observers[pid] { add(kAXUIElementDestroyedNotification, of: element, to: observer) }
            }
        }
        for window in unknown where known[window.id] == nil && missing[window.id] == nil { missing[window.id] = now }
        return windows.filter { known[$0.id]?.isStandard == true }
    }

    func forgetApp(_ pid: pid_t) {
        observers[pid] = nil
        queues[pid] = nil
    }

    func isResizable(_ id: CGWindowID) -> Bool {
        known[id]?.isResizable == true
    }

    func isFullScreen(_ id: CGWindowID) -> Bool {
        known[id].flatMap { attribute("AXFullScreen", of: $0.element) } ?? false
    }

    func title(_ id: CGWindowID) -> String {
        known[id].flatMap { attribute(kAXTitleAttribute, of: $0.element) } ?? ""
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

    func setFrame(_ frame: CGRect, of id: CGWindowID) {
        guard let entry = known[id] else { return }
        lock.withLock { targets[id] = frame }
        let app = app(entry.pid)
        queue(entry.pid).async { [self] in
            guard let frame = lock.withLock({ targets.removeValue(forKey: id) }) else { return }
            // Chrome and similar apps animate every step while this is on, which is very slow.
            let enhanced = "AXEnhancedUserInterface"
            let wasEnhanced: Bool = attribute(enhanced, of: app) ?? false
            if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced as CFString, kCFBooleanFalse) }
            place(entry.element, at: frame)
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
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
