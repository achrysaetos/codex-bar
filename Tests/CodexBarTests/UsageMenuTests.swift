import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

@Test @MainActor func statusTitleShowsBothCompactResetCountdowns() {
    #expect(UsageMenu.statusTitle(
        primaryRemaining: 13,
        secondaryRemaining: 30,
        primaryResetCountdown: "4h 25m",
        secondaryResetCountdown: "1d 7h",
        hasSnapshot: true,
        hasFailure: false,
        isStale: false
    ) == "13% (4h 25m) · 30% (1d 7h)")
}

@Test @MainActor func usageSummaryShowsCompactRollingTokenCounts() {
    let snapshot = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 123_400, week: 1_234_567, month: 3_260_000_000),
        source: .local,
        reportingDate: Date(),
        updatedAt: Date()
    )

    #expect(UsageMenu.usageSummaryTitle(
        tokenUsage: snapshot,
        locale: Locale(identifier: "en_US_POSIX"),
        isLoading: false
    ) == "Tokens: 123.4K (d) · 1.2M (w) · 3.3B (m)")
}

@Test @MainActor func compactTokenCountsPromoteAcrossRoundingBoundaries() {
    let snapshot = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 999_999, week: 999_999_999, month: 999),
        source: .local,
        reportingDate: Date(),
        updatedAt: Date()
    )

    #expect(UsageMenu.usageSummaryTitle(
        tokenUsage: snapshot,
        locale: Locale(identifier: "en_US_POSIX"),
        isLoading: false
    ) == "Tokens: 1.0M (d) · 1.0B (w) · 999 (m)")
}

@Test @MainActor func refreshTitleIncludesLastUpdatedTime() {
    let formatter = ResetTimeFormatter(
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone(secondsFromGMT: 0)!
    )
    let timestamp = Date(timeIntervalSince1970: 1_704_164_640)
    let local = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 1, week: 1, month: 1),
        source: .local,
        reportingDate: timestamp,
        updatedAt: timestamp
    )

    #expect(UsageMenu.refreshTitle(
        tokenUsage: local,
        formatter: formatter,
        accountDataIsStale: true,
        isRefreshing: false
    ) == "Refresh Now (last updated at 3:04 AM)")
}

@Test @MainActor func refreshTitleMarksStaleAccountTimestamp() {
    let formatter = ResetTimeFormatter(
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone(secondsFromGMT: 0)!
    )
    let timestamp = Date(timeIntervalSince1970: 1_704_164_640)
    let account = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 1, week: 1, month: 1),
        source: .account,
        reportingDate: timestamp,
        updatedAt: timestamp
    )

    #expect(UsageMenu.refreshTitle(
        tokenUsage: account,
        formatter: formatter,
        accountDataIsStale: true,
        isRefreshing: false
    ) == "Refresh Now (last updated at 3:04 AM, stale)")
}
