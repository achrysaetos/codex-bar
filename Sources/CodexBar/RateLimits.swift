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

    func displayName(fallback: String) -> String {
        switch windowDurationMins {
        case 300:
            "5-hour"
        case 10_080:
            "Weekly"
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

struct ResetTimeFormatter: Sendable {
    private let locale: Locale
    private let timeZone: TimeZone

    init(locale: Locale = .current, timeZone: TimeZone = .current) {
        self.locale = locale
        self.timeZone = timeZone
    }

    func string(epochSeconds: Int64?) -> String {
        guard let epochSeconds else { return "Unknown" }
        return string(epochSeconds: epochSeconds, dateStyle: .medium)
    }

    func timeString(epochSeconds: Int64) -> String {
        string(epochSeconds: epochSeconds, dateStyle: .none)
    }

    func countdownString(resetEpochSeconds: Int64?, now: Date = Date()) -> String? {
        guard let resetEpochSeconds else { return nil }

        let remainingSeconds = max(
            0,
            TimeInterval(resetEpochSeconds) - now.timeIntervalSince1970
        )
        let remainingMinutes = Int(ceil(remainingSeconds / 60))
        let days = remainingMinutes / (24 * 60)
        let hours = (remainingMinutes % (24 * 60)) / 60
        let minutes = remainingMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    private func string(epochSeconds: Int64, dateStyle: DateFormatter.Style) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = dateStyle
        formatter.timeStyle = .short
        return formatter
            .string(from: Date(timeIntervalSince1970: TimeInterval(epochSeconds)))
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}
