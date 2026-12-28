import CoreGraphics

/// A monitor and the desktop it is showing, measured down from the top of the main screen.
public struct Screen: Equatable, Sendable {
    public let id: CGDirectDisplayID
    /// Names the desktop. Stays the same after a restart.
    public let desktop: String
    public let whole: CGRect
    /// The part windows can use.
    public let area: CGRect

    public init(id: CGDirectDisplayID, desktop: String, whole: CGRect, area: CGRect) {
        self.id = id
        self.desktop = desktop
        self.whole = whole
        self.area = area
    }

    /// Four across only works on a very wide screen.
    public var maxColumns: Int { area.width >= 2560 ? 4 : 3 }
}

public extension [Screen] {
    /// The screen showing most of a window.
    func holding(_ frame: CGRect) -> Screen? {
        func shared(_ screen: Screen) -> CGFloat {
            let overlap = screen.whole.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        return self.max { shared($0) < shared($1) }.flatMap { shared($0) > 0 ? $0 : nil }
    }
}

/// The layout for each desktop. Desktops you have not set use the one for every desktop.
public struct LayoutChoices: Equatable, Sendable {
    public private(set) var everywhere: Layout
    public private(set) var byDesktop: [String: Layout]

    public init(everywhere: Layout = .off, byDesktop: [String: Layout] = [:]) {
        self.everywhere = everywhere
        self.byDesktop = byDesktop
    }

    public subscript(_ desktop: String) -> Layout { byDesktop[desktop] ?? everywhere }

    /// Turns a layout on for one desktop, or off when it is already on.
    public mutating func toggle(_ layout: Layout, on desktop: String) {
        byDesktop[desktop] = self[desktop] == layout ? .off : layout
    }

    public mutating func setEverywhere(_ layout: Layout) {
        self = LayoutChoices(everywhere: layout)
    }
}
