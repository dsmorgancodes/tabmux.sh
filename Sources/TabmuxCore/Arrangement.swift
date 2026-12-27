import CoreGraphics

/// How tabmux keeps a desktop filled.
public enum Layout: String, CaseIterable, Sendable {
    /// Windows stay where you put them.
    case off
    /// Every window gets an equal share.
    case even
    /// The first window gets half; the others are stacked in the other half.
    case halfAndStack
}

/// Windows in side-by-side columns that exactly fill an area. Windows in a column are stacked.
public struct Arrangement: Equatable, Sendable {
    public let columns: [[CGWindowID]]
    /// Each column's share of the width. They add up to 1.
    public private(set) var widths: [CGFloat]
    private static let narrowest: CGFloat = 0.1

    public init(columns: [[CGWindowID]]) {
        self.columns = columns
        widths = columns.map { _ in 1 / CGFloat(columns.count) }
    }

    /// `ids` are in slot order. `maxColumns` is how many fit side by side.
    public init(_ layout: Layout, ids: [CGWindowID], maxColumns: Int) {
        guard layout == .even else {
            self.init(columns: ids.count < 2 ? ids.map { [$0] } : [[ids[0]], Array(ids.dropFirst())])
            return
        }
        var count = ids.count
        if count > maxColumns { count = min(maxColumns, Int(Double(count).squareRoot().rounded(.up))) }
        // The first columns get the smaller share of windows, so window 1 is never the squeezed one.
        var rest = ids[...]
        self.init(columns: (0..<count).map { index in
            let size = rest.count / (count - index)
            defer { rest = rest.dropFirst(size) }
            return Array(rest.prefix(size))
        })
    }

    public var ids: [CGWindowID] { columns.flatMap { $0 } }

    /// Changes the width of a window's column; the others share the difference.
    /// Returns false when there is no room.
    public mutating func resize(_ id: CGWindowID, by change: CGFloat) -> Bool {
        guard columns.count > 1, let index = columns.firstIndex(where: { $0.contains(id) }) else { return false }
        let old = widths[index]
        let new = old + change
        var changed = widths.map { $0 * (1 - new) / (1 - old) }
        changed[index] = new
        guard changed.allSatisfy({ $0 >= Self.narrowest - 0.001 }) else { return false }
        widths = changed
        return true
    }

    /// Takes the widths from an arrangement with the same number of columns.
    mutating func copyWidths(from other: Arrangement) {
        if other.columns.count == columns.count { widths = other.widths }
    }

    /// `mirrored` puts the first column on the right.
    public func frames(in area: CGRect, mirrored: Bool = false) -> [(id: CGWindowID, frame: CGRect)] {
        var share: CGFloat = 0
        return zip(columns, widths).flatMap { column, width in
            let left = (area.minX + area.width * share).rounded()
            share += width
            let right = (area.minX + area.width * share).rounded()
            return column.enumerated().map { row, id in
                let top = (area.minY + area.height * CGFloat(row) / CGFloat(column.count)).rounded()
                let bottom = (area.minY + area.height * CGFloat(row + 1) / CGFloat(column.count)).rounded()
                let x = mirrored ? area.minX + area.maxX - right : left
                return (id, CGRect(x: x, y: top, width: right - left, height: bottom - top))
            }
        }
    }
}

/// Builds arrangements, remembering the widths you set for each group of windows.
public struct Arranger {
    private var kept: [Set<CGWindowID>: Arrangement] = [:]
    private var latest: Set<CGWindowID> = []

    public init() {}

    public mutating func arrange(_ layout: Layout, ids: [CGWindowID], maxColumns: Int) -> Arrangement {
        var result = Arrangement(layout, ids: ids, maxColumns: maxColumns)
        let group = Set(ids)
        // Switching native tab swaps one window for another, which should not reset the widths.
        let isTabSwap = latest.count == group.count && latest.subtracting(group).count == 1
        if let same = kept[group] ?? (isTabSwap ? kept[latest] : nil) { result.copyWidths(from: same) }
        keep(result)
        return result
    }

    public mutating func keep(_ arrangement: Arrangement) {
        latest = Set(arrangement.ids)
        kept[latest] = arrangement
    }

    public mutating func forgetWidths() {
        kept = [:]
    }

    public mutating func forgetClosed(existing: Set<CGWindowID>) {
        kept = kept.filter { $0.key.isSubset(of: existing) }
    }
}
