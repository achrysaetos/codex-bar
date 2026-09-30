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

    var quotaWindows: [QuotaWindow] {
        [(primary, "Primary"), (secondary, "Secondary")].compactMap { window, fallbackName in
            window.map {
                QuotaWindow(
                    name: $0.displayName(fallback: fallbackName),
                    remainingPercent: $0.remainingPercent,
                    resetsAt: $0.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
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

struct ResetTimeFormatter: Sendable {
    private let locale: Locale
    private let timeZone: TimeZone

    init(locale: Locale = .current, timeZone: TimeZone = .current) {
        self.locale = locale
        self.timeZone = timeZone
    }

    func string(_ date: Date) -> String {
        string(date, dateStyle: .medium)
    }

    func timeString(_ date: Date) -> String {
        string(date, dateStyle: .none)
    }

    func countdownString(resetsAt: Date?, now: Date = Date()) -> String? {
        guard let resetsAt else { return nil }

        let remainingSeconds = max(0, resetsAt.timeIntervalSince(now))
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

    private func string(_ date: Date, dateStyle: DateFormatter.Style) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = dateStyle
        formatter.timeStyle = .short
        return formatter
            .string(from: date)
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}
