import Foundation
import Testing
@testable import CodexBarCore

@Test func remainingPercentIsClamped() {
    #expect(RateLimitWindow(usedPercent: 87).remainingPercent == 13)
    #expect(RateLimitWindow(usedPercent: -5).remainingPercent == 100)
    #expect(RateLimitWindow(usedPercent: 120).remainingPercent == 0)
    #expect(RateLimitWindow().remainingPercent == nil)
}

@Test func knownWindowDurationsGetFriendlyNames() {
    #expect(RateLimitWindow(windowDurationMins: 300).displayName(fallback: "Primary") == "5-hour")
    #expect(RateLimitWindow(windowDurationMins: 10_080).displayName(fallback: "Secondary") == "Weekly")
    #expect(RateLimitWindow(windowDurationMins: 60).displayName(fallback: "Primary") == "Primary")
}

@Test func codexBucketTakesPrecedenceOverLegacySnapshot() {
    let legacy = RateLimitSnapshot(primary: RateLimitWindow(usedPercent: 90))
    let codex = RateLimitSnapshot(limitId: "codex", primary: RateLimitWindow(usedPercent: 25))
    let response = RateLimitsReadResult(
        rateLimits: legacy,
        rateLimitsByLimitId: ["other": legacy, "codex": codex]
    )

    #expect(response.codexRateLimits == codex)
}

@Test func legacySnapshotIsUsedWhenCodexBucketIsMissing() {
    let legacy = RateLimitSnapshot(primary: RateLimitWindow(usedPercent: 42))
    let response = RateLimitsReadResult(rateLimits: legacy, rateLimitsByLimitId: ["other": .init()])

    #expect(response.codexRateLimits == legacy)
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

@Test func resetTimeFormattingCanBeMadeDeterministic() {
    let formatter = ResetTimeFormatter(
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone(secondsFromGMT: 0)!
    )

    #expect(formatter.string(epochSeconds: 1_704_164_640) == "Jan 2, 2024 at 3:04 AM")
    #expect(formatter.string(epochSeconds: nil) == "Unknown")
    #expect(formatter.timeString(epochSeconds: 1_704_164_640) == "3:04 AM")
}

@Test func resetCountdownUsesCompactUnitsForItsScale() {
    let formatter = ResetTimeFormatter()
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    #expect(formatter.countdownString(
        resetEpochSeconds: 1_700_115_140,
        now: now
    ) == "1d 7h")
    #expect(formatter.countdownString(
        resetEpochSeconds: 1_700_015_841,
        now: now
    ) == "4h 25m")
    #expect(formatter.countdownString(
        resetEpochSeconds: 1_700_002_520,
        now: now
    ) == "42m")
    #expect(formatter.countdownString(
        resetEpochSeconds: 1_700_014_400,
        now: now
    ) == "4h")
    #expect(formatter.countdownString(
        resetEpochSeconds: 1_700_086_400,
        now: now
    ) == "1d")
    #expect(formatter.countdownString(resetEpochSeconds: 1_700_000_000, now: now) == "0m")
    #expect(formatter.countdownString(resetEpochSeconds: 1_699_999_999, now: now) == "0m")
    #expect(formatter.countdownString(resetEpochSeconds: nil, now: now) == nil)
}
