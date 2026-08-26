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

@Test @MainActor func updatedTimeAppearsOnItsOwnLine() {
    let formatter = ResetTimeFormatter(
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone(secondsFromGMT: 0)!
    )

    #expect(UsageMenu.updatedTitle(
        lastUpdated: Date(timeIntervalSince1970: 1_704_164_640),
        formatter: formatter,
        isStale: false
    ) == "Updated at 3:04 AM")
}
