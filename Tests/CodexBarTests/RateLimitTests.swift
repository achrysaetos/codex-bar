import Foundation
import Testing
@testable import CodexBar

@Test func remainingPercentIsClamped() {
    #expect(RateLimitWindow(usedPercent: 87).remainingPercent == 13)
    #expect(RateLimitWindow(usedPercent: -5).remainingPercent == 100)
    #expect(RateLimitWindow(usedPercent: 120).remainingPercent == 0)
    #expect(RateLimitWindow().remainingPercent == nil)
}

@Test func knownWindowDurationsGetFriendlyNames() {
    #expect(RateLimitWindow(windowDurationMins: 300).kind(fallback: .primary) == .fiveHour)
    #expect(RateLimitWindow(windowDurationMins: 10_080).kind(fallback: .secondary) == .weekly)
    #expect(RateLimitWindow(windowDurationMins: 60).kind(fallback: .primary) == .primary)
}

@Test func sparseUpdatePreservesUnavailableMetadata() {
    let original = RateLimitSnapshot(
        limitId: "codex",
        primary: RateLimitWindow(usedPercent: 80, windowDurationMins: 300, resetsAt: 1_800_000_000),
        secondary: RateLimitWindow(usedPercent: 60, windowDurationMins: 10_080, resetsAt: 1_900_000_000)
    )
    let update = RateLimitSnapshot(primary: RateLimitWindow(usedPercent: 85))

    let merged = original.merging(update)

    #expect(merged.limitId == "codex")
    #expect(merged.primary == RateLimitWindow(
        usedPercent: 85,
        windowDurationMins: 300,
        resetsAt: 1_800_000_000
    ))
    #expect(merged.secondary == original.secondary)
}

@Test func updateTimeFormattingCanBeMadeDeterministic() {
    let formatter = ResetTimeFormatter(
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone(secondsFromGMT: 0)!
    )

    #expect(formatter.timeString(Date(timeIntervalSince1970: 1_704_164_640)) == "3:04 AM")
}

@Test func countdownsAlwaysShowBothUnitsOfTheWindowsPair() {
    let formatter = ResetTimeFormatter()
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    func countdown(_ seconds: TimeInterval?, _ units: CountdownUnits) -> String? {
        formatter.countdownString(resetsAt: seconds.map { now.addingTimeInterval($0) }, units: units, now: now)
    }

    #expect(countdown(15_900, .hoursMinutes) == "4h 25m")
    #expect(countdown(14_400, .hoursMinutes) == "4h 0m")
    #expect(countdown(2_520, .hoursMinutes) == "0h 42m")
    #expect(countdown(0, .hoursMinutes) == "0h 0m")
    #expect(countdown(-1, .hoursMinutes) == "0h 0m")
    #expect(countdown(nil, .hoursMinutes) == nil)
    #expect(countdown(511_200, .daysHours) == "5d 22h")
    #expect(countdown(86_400, .daysHours) == "1d 0h")
    #expect(countdown(39_600, .daysHours) == "0d 11h")
    #expect(countdown(1_468_800, .weeksDays) == "2w 3d")
    #expect(countdown(604_800, .weeksDays) == "1w 0d")
    #expect(countdown(273_600, .weeksDays) == "0w 3d")
}
