import CoreGraphics

/// An ordinary app window that is currently on screen.
public struct Window: Equatable, Sendable {
    public let id: CGWindowID
    public let pid: pid_t
    public let app: String
    /// Mid-way through changing desktop, this can be over the next monitor.
    public let frame: CGRect
    /// The desktops it is on, by macOS's number for each. Empty if macOS does not say.
    public private(set) var spaces: Set<Int> = []

    public init(id: CGWindowID, pid: pid_t, app: String, frame: CGRect, spaces: Set<Int> = []) {
        self.id = id
        self.pid = pid
        self.app = app
        self.frame = frame
        self.spaces = spaces
    }

    public func on(_ spaces: Set<Int>) -> Window {
        var window = self
        window.spaces = spaces
        return window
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
