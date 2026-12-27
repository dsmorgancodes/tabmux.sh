import CoreGraphics

/// An ordinary app window that is currently on screen.
public struct Window: Equatable, Sendable {
    public let id: CGWindowID
    public let pid: pid_t
    public let app: String
    public let frame: CGRect

    public init(id: CGWindowID, pid: pid_t, app: String, frame: CGRect) {
        self.id = id
        self.pid = pid
        self.app = app
        self.frame = frame
    }

    /// Returns nil for entries that are not ordinary windows, such as the menu bar and the Dock.
    public init?(info: [String: Any]) {
        guard info[kCGWindowLayer as String] as? Int == 0,
              let id = info[kCGWindowNumber as String] as? CGWindowID,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
        else { return nil }
        self.id = id
        self.pid = pid
        self.app = info[kCGWindowOwnerName as String] as? String ?? "unknown"
        self.frame = frame
    }

    /// On-screen windows, front to back. Needs no macOS permissions.
    public static func onScreen() -> [Window] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap(Window.init(info:))
    }

    /// Every window that exists, including minimised ones and those on other desktops.
    public static func existingIDs() -> Set<CGWindowID> {
        let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(list.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
    }
}
