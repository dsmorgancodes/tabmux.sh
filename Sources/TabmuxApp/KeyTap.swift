import ApplicationServices
import Foundation
import TabmuxCore

/// Catches shortcuts before other apps see them. It runs on its own thread so that a slow
/// app can never hold up typing.
final class KeyTap {
    private let lock = NSLock()
    private var shortcuts: Shortcuts
    private var keys: Keys
    private var enabled = true
    private var recorder: ((Shortcut) -> Void)?
    private var port: CFMachPort?
    private static let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.flagsChanged.rawValue)
    private let onAction: (Action) -> Void

    /// `onAction` is called on the main thread.
    init(shortcuts: Shortcuts, onAction: @escaping (Action) -> Void) {
        self.shortcuts = shortcuts
        keys = Keys(shortcuts)
        self.onAction = onAction
    }

    /// Returns false when macOS refuses, which means Accessibility is not granted.
    func start() -> Bool {
        let callback: CGEventTapCallBack = { _, type, event, context in
            Unmanaged<KeyTap>.fromOpaque(context!).takeUnretainedValue().handle(type, event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: Self.mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        lock.withLock { self.port = port }
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        reset()
        return true
    }

    /// Lets go of the keyboard. The thread ends by itself once the port is gone.
    func stop() {
        let old = lock.withLock {
            defer { port = nil }
            return port
        }
        guard let old else { return }
        CGEvent.tapEnable(tap: old, enable: false)
        CFMachPortInvalidate(old)
    }

    /// Asks macOS for a second tap and drops it at once. Removing tabmux from the Accessibility
    /// list may not change what AXIsProcessTrusted says until tabmux restarts.
    static func isAllowed() -> Bool {
        let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil
        )
        guard let port else { return false }
        CFMachPortInvalidate(port)
        return true
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        reset()
    }

    func use(_ shortcuts: Shortcuts) {
        self.shortcuts = shortcuts
        reset()
    }

    /// Sends the next key press to `recorder`, on the main thread, instead of any app.
    /// Works while paused too. Pass nil to stop.
    func record(_ recorder: ((Shortcut) -> Void)?) {
        lock.withLock { self.recorder = recorder }
        reset()
    }

    private func reset() {
        let (port, recording) = lock.withLock {
            keys = Keys(shortcuts)
            return (self.port, recorder != nil)
        }
        if let port { CGEvent.tapEnable(tap: port, enable: enabled || recording) }
    }

    private func takeRecorder() -> ((Shortcut) -> Void)? {
        lock.withLock {
            defer { recorder = nil }
            return recorder
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout:
            // Without permission, turning it back on could hold up the keyboard.
            if AXIsProcessTrusted(), let port = lock.withLock({ port }) { CGEvent.tapEnable(tap: port, enable: true) }
            return pass
        case .flagsChanged:
            if let action = lock.withLock({ keys.flagsChanged(event.flags) }) { send(action) }
            return pass
        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if let recorder = takeRecorder() {
                let shortcut = Shortcut(code, Modifiers(event.flags))
                DispatchQueue.main.async { recorder(shortcut) }
                return nil
            }
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            switch lock.withLock({ keys.keyDown(code, flags: event.flags, isRepeat: isRepeat) }) {
            case .pass: return pass
            case .swallow: return nil
            case .perform(let action):
                send(action)
                return nil
            }
        default:
            return pass
        }
    }

    private func send(_ action: Action) {
        DispatchQueue.main.async { self.onAction(action) }
    }
}
