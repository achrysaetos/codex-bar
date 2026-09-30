import Foundation
import Testing
@testable import CodexBar

private let now = Date(timeIntervalSince1970: 1_700_000_000)
private let posix = Locale(identifier: "en_US_POSIX")

private func window(_ kind: QuotaWindow.Kind, _ remaining: Int?, resetsIn seconds: TimeInterval? = nil) -> QuotaWindow {
    QuotaWindow(kind: kind, remainingPercent: remaining, resetsAt: seconds.map { now.addingTimeInterval($0) })
}

@MainActor private func title(_ providers: [ProviderStatus]) -> String {
    UsageMenu.statusTitle(providers: providers, formatter: ResetTimeFormatter(), now: now)
}

@Test @MainActor func statusTitleShowsEveryWindowWhenCodexIsTheOnlyProvider() {
    let codex = ProviderStatus(provider: .codex, windows: [
        window(.fiveHour, 13, resetsIn: 15_900),
        window(.weekly, 30, resetsIn: 111_600),
    ])

    #expect(title([codex]) == "13·30% (4h 25m)")
}

@Test @MainActor func statusTitleShowsEachProvidersWindowsByName() {
    let codex = ProviderStatus(provider: .codex, windows: [
        window(.fiveHour, 62, resetsIn: 1_620),
        window(.weekly, 86, resetsIn: 511_200),
    ])
    let claude = ProviderStatus(provider: .claude, windows: [
        window(.fiveHour, 80, resetsIn: 7_200),
        window(.weekly, 20, resetsIn: 172_800),
    ])
    let openCodeGo = ProviderStatus(provider: .openCodeGo, windows: [
        window(.fiveHour, 100),
        window(.weekly, 88, resetsIn: 345_600),
        window(.monthly, 75, resetsIn: 259_200),
    ])

    #expect(title([codex, claude, openCodeGo]) == "Cdx 62·86% (27m) | Cld 80·20% (2h) | Opc 100·88·75% (5h)")
}

@Test @MainActor func statusTitleMarksStaleDataAndNamesUnavailableProviders() {
    let codex = ProviderStatus(
        provider: .codex,
        windows: [window(.fiveHour, 62, resetsIn: 1_620)],
        failureMessage: "The Codex usage request timed out."
    )
    let claude = ProviderStatus(provider: .claude, windows: nil, failureMessage: "Claude sign-in expired.")

    #expect(title([codex, claude]) == "Cdx 62% (27m) | Cld unavailable | stale")
}

@Test @MainActor func statusTitleFallsBackWhenNoProviderHasQuota() {
    #expect(title([ProviderStatus(provider: .codex)]) == "Codex …")
    #expect(title([ProviderStatus(provider: .codex, failureMessage: "down")]) == "Codex unavailable")
    #expect(title([ProviderStatus(provider: .codex, windows: [])]) == "Codex no quota")
}

@Test @MainActor func usageSummaryShowsCompactRollingTokenCounts() {
    let snapshot = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 123_400, week: 1_234_567, month: 3_260_000_000),
        source: .local,
        reportingDate: Date(),
        updatedAt: Date()
    )

    #expect(UsageMenu.tokenSummary(
        tokenUsage: snapshot,
        locale: Locale(identifier: "en_US_POSIX"),
        isLoading: false
    ) == "123.4K (1d) · 1.2M (7d) · 3.3B (30d)")
}

@Test @MainActor func compactTokenCountsPromoteAcrossRoundingBoundaries() {
    let snapshot = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 999_999, week: 999_999_999, month: 999),
        source: .local,
        reportingDate: Date(),
        updatedAt: Date()
    )

    #expect(UsageMenu.tokenSummary(
        tokenUsage: snapshot,
        locale: Locale(identifier: "en_US_POSIX"),
        isLoading: false
    ) == "1.0M (1d) · 1.0B (7d) · 999 (30d)")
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
        windows: [window(.fiveHour, 20, resetsIn: -60), window(.weekly, 50, resetsIn: 3_600)],
        failureMessage: "Claude sign-in expired."
    )
    let codex = ProviderStatus(provider: .codex, windows: [window(.fiveHour, 62, resetsIn: 1_620)])

    #expect(title([codex, claude]) == "Cdx 62% (27m) | Cld 100·50% (5h) | stale")
}

@Test @MainActor func statusTitleNamesAProviderThatFailedBeforeLoading() {
    let codex = ProviderStatus(provider: .codex, failureMessage: "The Codex CLI is unavailable.")
    let claude = ProviderStatus(provider: .claude, windows: [window(.fiveHour, 80, resetsIn: 7_200)])

    #expect(title([codex, claude]) == "Cdx unavailable | Cld 80% (2h)")
}

@Test @MainActor func menuRowsPutTheProviderOnItsFirstRowAndAlignColumnsWithTabs() {
    let tokens = TokenUsageSnapshot(
        totals: TokenUsageTotals(day: 13_200_000, week: 36_000_000, month: 588_200_000),
        source: .local,
        reportingDate: now,
        updatedAt: now
    )
    let codex = ProviderStatus(
        provider: .codex,
        windows: [window(.fiveHour, 92, resetsIn: 15_300), window(.weekly, 85, resetsIn: 511_200)],
        tokenUsage: tokens,
        isRefreshing: true
    )
    let openCode = ProviderStatus(provider: .openCodeGo, windows: [
        window(.fiveHour, 100),
        window(.weekly, 61, resetsIn: 39_600),
        window(.monthly, 75, resetsIn: 1_468_800),
    ])
    let formatter = ResetTimeFormatter()

    #expect(UsageMenu.sectionTitles(for: codex, formatter: formatter, now: now, locale: posix) == [
        "Codex\t5-hour\t92% left\t4h 15m",
        "\tWeekly\t85% left\t5d 22h",
        "\t13.2M (1d) · 36.0M (7d) · 588.2M (30d)",
    ])
    #expect(UsageMenu.sectionTitles(for: openCode, formatter: formatter, now: now, locale: posix) == [
        "OpenCode\t5-hour\t100% left\t5h",
        "\tWeekly\t61% left\t11h",
        "\tMonthly\t75% left\t2w 3d",
        "\tUnavailable",
    ])
}

@Test @MainActor func menuShowsLoadingInPlaceAndOnlyAddsALineForAFailure() {
    let loading = ProviderStatus(provider: .codex)
    let failed = ProviderStatus(provider: .claude, failureMessage: "The saved Claude Code login expired.")
    let formatter = ResetTimeFormatter()

    #expect(UsageMenu.sectionTitles(for: loading, formatter: formatter, now: now, locale: posix) == [
        "Codex\tLoading…",
        "\tLoading…",
    ])
    #expect(UsageMenu.sectionTitles(for: failed, formatter: formatter, now: now, locale: posix) == [
        "Claude\tUnavailable",
        "\tUnavailable",
        "The saved Claude Code login expired.",
    ])
}

@Test func aPassedResetRollsForwardByTheWindowLengthWhenItIsKnown() {
    let passed = now.addingTimeInterval(-60)

    #expect(QuotaWindow(kind: .fiveHour, remainingPercent: 20, resetsAt: passed).current(at: now)
        == QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: now.addingTimeInterval(5 * 3_600)))
    #expect(QuotaWindow(kind: .weekly, remainingPercent: 20, resetsAt: passed).current(at: now)
        == QuotaWindow(kind: .weekly, remainingPercent: 100, resetsAt: passed.addingTimeInterval(7 * 86_400)))
    #expect(QuotaWindow(kind: .monthly, remainingPercent: 20, resetsAt: passed).current(at: now)
        == QuotaWindow(kind: .monthly, remainingPercent: 100, resetsAt: nil))
}

@Test func anUnstartedFiveHourWindowCountsDownTheFullFiveHours() {
    let serverReset = now.addingTimeInterval(4 * 3_600 + 58 * 60)

    #expect(QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: serverReset).current(at: now).resetsAt
        == now.addingTimeInterval(5 * 3_600))
    #expect(QuotaWindow(kind: .fiveHour, remainingPercent: 99, resetsAt: serverReset).current(at: now).resetsAt
        == serverReset)
    #expect(QuotaWindow(kind: .weekly, remainingPercent: 100, resetsAt: serverReset).current(at: now).resetsAt
        == serverReset)
}

@Test @MainActor func statusTitleMarksDataStaleOnceItIsFifteenMinutesOld() {
    let codex = ProviderStatus(provider: .codex, windows: [window(.fiveHour, 62, resetsIn: 1_620)])
    func claude(updatedSecondsAgo seconds: TimeInterval) -> ProviderStatus {
        ProviderStatus(
            provider: .claude,
            windows: [window(.fiveHour, 80, resetsIn: 7_200)],
            updatedAt: now.addingTimeInterval(-seconds)
        )
    }

    #expect(title([codex, claude(updatedSecondsAgo: 14 * 60)]) == "Cdx 62% (27m) | Cld 80% (2h)")
    #expect(title([codex, claude(updatedSecondsAgo: 16 * 60)]) == "Cdx 62% (27m) | Cld 80% (2h) | stale")
}
