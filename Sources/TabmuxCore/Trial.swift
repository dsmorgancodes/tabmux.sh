import Foundation

/// A free trial with every feature.
public struct Trial: Codable, Equatable, Sendable {
    public static let days = 14
    private static let day: TimeInterval = 86_400

    public private(set) var started: Date
    /// The latest time tabmux has seen, so turning the clock back does not add days.
    public private(set) var latest: Date

    public init(started: Date) {
        self.started = started
        latest = started
    }

    public mutating func see(_ now: Date) {
        latest = max(latest, now)
    }

    /// Counts today, so it is 14 at the start, 1 on the last day and 0 when over.
    public func daysLeft(at now: Date) -> Int {
        let used = max(now, latest).timeIntervalSince(started)
        return min(Self.days, max(0, Int((Double(Self.days) - used / Self.day).rounded(.up))))
    }

    /// Of two saved copies, keeps the one that leaves less time.
    public func combined(with other: Trial) -> Trial {
        var result = Trial(started: min(started, other.started))
        result.latest = max(latest, other.latest)
        return result
    }
}
