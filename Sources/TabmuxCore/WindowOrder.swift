import CoreGraphics

/// The order you put your windows in. Slot 1 is the first visible window.
public struct WindowOrder {
    private var all: [CGWindowID] = []
    private var shown: [Window] = []

    public init() {}

    /// Visible windows in slot order.
    public var visible: [CGWindowID] {
        let ids = Set(shown.map(\.id))
        return all.filter(ids.contains)
    }

    /// Visible windows on one screen, in slot order.
    public func visible(on screen: Screen, of screens: [Screen]) -> [CGWindowID] {
        let ids = Set(shown.filter { screens.holding($0) == screen }.map(\.id))
        return all.filter(ids.contains)
    }

    /// New windows go to the end. Hidden windows keep their place until they are closed.
    public mutating func update(shown now: [Window], existing: Set<CGWindowID>) {
        let nowIDs = Set(now.map(\.id))
        var vanished = shown.filter { !nowIDs.contains($0.id) }

        for window in now where !all.contains(window.id) {
            // Native tabs are separate windows, so switching tab swaps one window for
            // another in the same spot. Keep the pair together so the slot stays put.
            if let match = vanished.firstIndex(where: {
                $0.pid == window.pid && $0.frame == window.frame && $0.spaces == window.spaces
            }),
               let place = all.firstIndex(of: vanished[match].id) {
                all.insert(window.id, at: place + 1)
                vanished.remove(at: match)
            } else {
                all.append(window.id)
            }
        }
        all.removeAll { !existing.contains($0) && !nowIDs.contains($0) }
        shown = now
    }

    /// The window in a slot, counting from 1.
    public func window(inSlot slot: Int) -> CGWindowID? {
        let ids = visible
        return ids.indices.contains(slot - 1) ? ids[slot - 1] : nil
    }

    /// Swaps a window with the first of a group, leaving the rest where they are.
    public mutating func swapWithFirst(_ id: CGWindowID, among group: [CGWindowID]) {
        guard let first = visible.first(where: group.contains), let from = all.firstIndex(of: id),
              let to = all.firstIndex(of: first) else { return }
        all.swapAt(from, to)
    }

    /// Puts a visible window in a slot and shifts the others along.
    public mutating func move(_ id: CGWindowID, toSlot slot: Int) {
        guard visible.contains(id) else { return }
        let others = visible.filter { $0 != id }
        all.removeAll { $0 == id }
        let index = max(0, slot - 1)
        if index < others.count, let place = all.firstIndex(of: others[index]) {
            all.insert(id, at: place)
        } else if let last = others.last, let place = all.firstIndex(of: last) {
            all.insert(id, at: place + 1)
        } else {
            all.append(id)
        }
    }
}
