import CoreGraphics

/// Chooses which windows share the screen. Repeating a split brings in the next group.
public struct SplitCycle {
    private var last: (count: Int, page: Int, ids: [CGWindowID])?

    public init() {}

    public mutating func next(_ count: Int, order: [CGWindowID], focused: CGWindowID?) -> [CGWindowID] {
        guard count > 0, !order.isEmpty else { return [] }
        let pages = (order.count + count - 1) / count
        var page = 0
        if let focused, let last, last.count == count, last.ids.contains(focused) {
            page = (last.page + 1) % pages
        } else if let focused, let index = order.firstIndex(of: focused) {
            page = index / count
        }
        // A short last group is filled from the start of the order.
        let ids = (0..<min(count, order.count)).map { order[(page * count + $0) % order.count] }
        last = (count, page, ids)
        return ids
    }
}
