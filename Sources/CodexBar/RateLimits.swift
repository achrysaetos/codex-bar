import Foundation

struct RateLimitWindow: Codable, Equatable, Sendable {
    let usedPercent: Int?
    let windowDurationMins: Int64?
    let resetsAt: Int64?

    init(
        usedPercent: Int? = nil,
        windowDurationMins: Int64? = nil,
        resetsAt: Int64? = nil
    ) {
        self.usedPercent = usedPercent
        self.windowDurationMins = windowDurationMins
        self.resetsAt = resetsAt
    }

    var remainingPercent: Int? {
        usedPercent.map { min(100, max(0, 100 - $0)) }
    }

    func kind(fallback: QuotaWindow.Kind) -> QuotaWindow.Kind {
        switch windowDurationMins {
        case 300:
            .fiveHour
        case 10_080:
            .weekly
        default:
            fallback
        }
    }

    func merging(_ update: RateLimitWindow) -> RateLimitWindow {
        RateLimitWindow(
            usedPercent: update.usedPercent ?? usedPercent,
            windowDurationMins: update.windowDurationMins ?? windowDurationMins,
            resetsAt: update.resetsAt ?? resetsAt
        )
    }
}

struct RateLimitSnapshot: Codable, Equatable, Sendable {
    let limitId: String?
    let primary: RateLimitWindow?
    let secondary: RateLimitWindow?

    init(
        limitId: String? = nil,
        primary: RateLimitWindow? = nil,
        secondary: RateLimitWindow? = nil
    ) {
        self.limitId = limitId
        self.primary = primary
        self.secondary = secondary
    }

    var quotaWindows: [QuotaWindow] {
        [(primary, QuotaWindow.Kind.primary), (secondary, .secondary)].compactMap { window, fallback in
            window.map {
                QuotaWindow(
                    kind: $0.kind(fallback: fallback),
                    remainingPercent: $0.remainingPercent,
                    resetsAt: $0.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                    hasStarted: $0.usedPercent != 0
                )
            }
        }
    }

    func merging(_ update: RateLimitSnapshot) -> RateLimitSnapshot {
        RateLimitSnapshot(
            limitId: update.limitId ?? limitId,
            primary: mergedWindow(primary, with: update.primary),
            secondary: mergedWindow(secondary, with: update.secondary)
        )
    }

    private func mergedWindow(
        _ current: RateLimitWindow?,
        with update: RateLimitWindow?
    ) -> RateLimitWindow? {
        guard let update else { return current }
        return current?.merging(update) ?? update
    }
}

enum CountdownUnits: Sendable {
    case hoursMinutes
    case daysHours
    case weeksDays
}

struct ResetTimeFormatter: Sendable {
    private let locale: Locale
    private let timeZone: TimeZone

    init(locale: Locale = .current, timeZone: TimeZone = .current) {
        self.locale = locale
        self.timeZone = timeZone
    }

    func timeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
            .string(from: date)
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// Uses the largest unit pair `units` allows, dropping to the next smaller pair when the larger unit is zero.
    func countdownString(resetsAt: Date?, units: CountdownUnits, now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }
        let minutes = Int(ceil(max(0, resetsAt.timeIntervalSince(now)) / 60))

        func pair(_ large: Int, _ largeUnit: String, _ small: Int, _ smallUnit: String) -> String {
            small > 0 ? "\(large)\(largeUnit) \(small)\(smallUnit)" : "\(large)\(largeUnit)"
        }
        if units == .weeksDays, minutes >= 7 * 24 * 60 {
            return pair(minutes / (7 * 24 * 60), "w", minutes % (7 * 24 * 60) / (24 * 60), "d")
        }
        if units != .hoursMinutes, minutes >= 24 * 60 {
            return pair(minutes / (24 * 60), "d", minutes % (24 * 60) / 60, "h")
        }
        if minutes >= 60 {
            return pair(minutes / 60, "h", minutes % 60, "m")
        }
        return "\(minutes)m"
    }
}
