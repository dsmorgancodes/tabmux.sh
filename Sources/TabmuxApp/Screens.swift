import AppKit
import TabmuxCore

// Private, but the only way to tell desktops apart. These only read.
@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ connection: Int32) -> Unmanaged<CFArray>?
@_silgen_name("CGSCopySpacesForWindows")
private func CGSCopySpacesForWindows(_ connection: Int32, _ mask: Int32, _ windows: CFArray) -> Unmanaged<CFArray>?

/// The desktops a window is on. Empty if macOS stops saying.
func spaces(of window: CGWindowID) -> Set<Int> {
    let every: Int32 = 7
    let list = CGSCopySpacesForWindows(CGSMainConnectionID(), every, [window] as CFArray)?.takeRetainedValue()
    return Set(list as? [Int] ?? [])
}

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
        let desktop = desktops[monitor]?.name ?? "\(desktops["Main"]?.name ?? "")/\(monitor)"
        let spaces = (desktops[monitor] ?? desktops["Main"])?.spaces ?? []
        return Screen(id: id, desktop: desktop, spaces: spaces, whole: flipped(screen.frame), area: flipped(screen.visibleFrame))
    }
}

/// The desktop each monitor is showing. Empty if macOS stops saying, which leaves one per monitor.
private func shownDesktops() -> [String: (name: String?, spaces: Set<Int>)] {
    let list = CGSCopyManagedDisplaySpaces(CGSMainConnectionID())?.takeRetainedValue() as? [[String: Any]] ?? []
    return list.reduce(into: [:]) { all, entry in
        guard let monitor = entry["Display Identifier"] as? String, let shown = entry["Current Space"] as? [String: Any]
        else { return }
        // The first desktop on a Mac can have no name.
        let name = (shown["uuid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        // Two apps side by side in full screen have a number each, besides the one they share.
        let tiles = (shown["TileLayoutManager"] as? [String: Any])?["TileSpaces"] as? [[String: Any]] ?? []
        all[monitor] = (name, Set(([shown] + tiles).flatMap { [$0["ManagedSpaceID"], $0["id64"]] }.compactMap { $0 as? Int }))
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
