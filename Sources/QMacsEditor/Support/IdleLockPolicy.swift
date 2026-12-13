import Foundation

struct IdleLockPolicy {
    private(set) var lastActivity: Date

    init(now: Date = .now) { lastActivity = now }
    mutating func recordActivity(at date: Date = .now) { lastActivity = date }
    func shouldLock(at date: Date = .now, minutes: Double) -> Bool {
        date.timeIntervalSince(lastActivity) >= max(1, minutes) * 60
    }
}
