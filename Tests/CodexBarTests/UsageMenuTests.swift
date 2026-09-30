import Foundation
import Testing
@testable import CodexBar

private let now = Date(timeIntervalSince1970: 1_700_000_000)

private func window(_ name: String, _ remaining: Int?, resetsIn seconds: TimeInterval? = nil) -> QuotaWindow {
    QuotaWindow(name: name, remainingPercent: remaining, resetsAt: seconds.map { now.addingTimeInterval($0) })
}

@MainActor private func title(_ providers: [ProviderStatus]) -> String {
    UsageMenu.statusTitle(providers: providers, formatter: ResetTimeFormatter(), now: now)
}

@Test @MainActor func statusTitleShowsFiveHourAndWeeklyWhenCodexIsTheOnlyProvider() {
    let codex = ProviderStatus(provider: .codex, windows: [
        window("5-hour", 13, resetsIn: 15_900),
        window("Weekly", 30, resetsIn: 111_600),
    ])

    #expect(title([codex]) == "Codex (13%, 30%, 4h 25m)")
}

@Test @MainActor func statusTitleShowsEachProvidersFiveHourAndWeeklyByName() {
    let codex = ProviderStatus(provider: .codex, windows: [
        window("5-hour", 62, resetsIn: 1_620),
        window("Weekly", 86, resetsIn: 511_200),
    ])
    let claude = ProviderStatus(provider: .claude, windows: [
        window("5-hour", 80, resetsIn: 7_200),
        window("Weekly", 20, resetsIn: 172_800),
    ])
    let openCodeGo = ProviderStatus(provider: .openCodeGo, windows: [
        window("5-hour", 100),
        window("Weekly", 88, resetsIn: 345_600),
        window("Monthly", 75, resetsIn: 259_200),
    ])

    #expect(title([codex, claude, openCodeGo]) == "Codex (62%, 86%, 27m) · Claude (80%, 20%, 2h) · OpenCode (100%, 88%, 75%)")
}

@Test @MainActor func statusTitleMarksStaleDataAndNamesUnavailableProviders() {
    let codex = ProviderStatus(
        provider: .codex,
        windows: [window("5-hour", 62, resetsIn: 1_620)],
        failureMessage: "The Codex usage request timed out."
    )
    let claude = ProviderStatus(provider: .claude, windows: nil, failureMessage: "Claude sign-in expired.")

    #expect(title([codex, claude]) == "Codex (62%, 27m) · Claude (unavailable) · stale")
}

@Test @MainActor func statusTitleFallsBackWhenNoProviderHasQuota() {
    #expect(title([ProviderStatus(provider: .codex)]) == "Codex …")
    #expect(title([ProviderStatus(provider: .codex, failureMessage: "down")]) == "Codex (unavailable)")
    #expect(title([ProviderStatus(provider: .codex, windows: [])]) == "Codex no quota")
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
    ) == "Tokens: 123.4K (1d) · 1.2M (7d) · 3.3B (30d)")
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
    ) == "Tokens: 1.0M (1d) · 1.0B (7d) · 999 (30d)")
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
    ) == "Refresh Now (updated at 3:04 AM)")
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
    ) == "Refresh Now (updated at 3:04 AM, stale)")
}

@Test @MainActor func statusTitleTreatsAPassedResetAsAFreshWindow() {
    let claude = ProviderStatus(
        provider: .claude,
        windows: [window("5-hour", 20, resetsIn: -60), window("Weekly", 50, resetsIn: 3_600)],
        failureMessage: "Claude sign-in expired."
    )
    let codex = ProviderStatus(provider: .codex, windows: [window("5-hour", 62, resetsIn: 1_620)])

    #expect(title([codex, claude]) == "Codex (62%, 27m) · Claude (100%, 50%) · stale")
}

@Test @MainActor func statusTitleNamesAProviderThatFailedBeforeLoading() {
    let codex = ProviderStatus(provider: .codex, failureMessage: "The Codex CLI is unavailable.")
    let claude = ProviderStatus(provider: .claude, windows: [window("5-hour", 80, resetsIn: 7_200)])

    #expect(title([codex, claude]) == "Codex (unavailable) · Claude (80%, 2h)")
}

@Test @MainActor func everyProviderSectionShowsItsOwnTokenCounts() {
    let tokens = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 45_232_499, week: 120_000_000, month: 2_500_000_000),
        source: .local,
        reportingDate: now,
        updatedAt: now
    )
    let claude = ProviderStatus(provider: .claude, windows: [window("5-hour", 80)], tokenUsage: tokens)
    let openCodeGo = ProviderStatus(provider: .openCodeGo, windows: [window("Monthly", 75)])

    let claudeTitles = UsageMenu.sectionTitles(for: claude, formatter: ResetTimeFormatter())
    let goTitles = UsageMenu.sectionTitles(for: openCodeGo, formatter: ResetTimeFormatter())

    #expect(claudeTitles.contains { $0.hasPrefix("Tokens: 45.2M (1d) · 120.0M (7d) · 2.5B (30d)") })
    #expect(goTitles.contains("Tokens: Unavailable"))
}
