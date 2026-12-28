import AppKit
import TabmuxCore

// Private, but the only way to tell desktops apart. These only read.
@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ connection: Int32) -> Unmanaged<CFArray>?

/// Every monitor, with the desktop it is showing now.
func connectedScreens() -> [Screen] {
    guard let primary = NSScreen.screens.first else { return [] }
    // AppKit measures up from the bottom of the main screen; Accessibility measures down from the top.
    func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
    let desktops = shownDesktops()
    return NSScreen.screens.compactMap { screen in
        guard let id = screen.displayID else { return nil }
        let monitor = CGDisplayCreateUUIDFromDisplayID(id).map {
            CFUUIDCreateString(nil, $0.takeRetainedValue()) as String
        } ?? String(id)
        // One desktop across every monitor is listed as "Main". Each monitor is still arranged by itself.
        let desktop = desktops[monitor] ?? "\(desktops["Main"] ?? "")/\(monitor)"
        return Screen(id: id, desktop: desktop, whole: flipped(screen.frame), area: flipped(screen.visibleFrame))
    }
}

/// The desktop each monitor is showing. Empty if macOS stops saying, which leaves one per monitor.
private func shownDesktops() -> [String: String] {
    let list = CGSCopyManagedDisplaySpaces(CGSMainConnectionID())?.takeRetainedValue() as? [[String: Any]] ?? []
    return list.reduce(into: [:]) { all, entry in
        guard let monitor = entry["Display Identifier"] as? String, let shown = entry["Current Space"] as? [String: Any],
              let name = shown["uuid"] as? String, !name.isEmpty else { return }
        all[monitor] = name
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
