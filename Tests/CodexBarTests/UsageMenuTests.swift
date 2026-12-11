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

    #expect(title([codex, claude, openCodeGo]) == "Cdx 62·86% (0h 27m) | Cld 80·20% (2h 0m) | Opc 100·88·75%")
}

@Test @MainActor func statusTitleMarksStaleDataAndNamesUnavailableProviders() {
    let codex = ProviderStatus(
        provider: .codex,
        windows: [window(.fiveHour, 62, resetsIn: 1_620)],
        failureMessage: "The Codex usage request timed out."
    )
    let claude = ProviderStatus(provider: .claude, windows: nil, failureMessage: "Claude sign-in expired.")

    #expect(title([codex, claude]) == "Cdx 62% (0h 27m) | Cld unavailable | stale")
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

    #expect(title([codex, claude]) == "Cdx 62% (0h 27m) | Cld 100·50%* | stale")
}

@Test @MainActor func statusTitleNamesAProviderThatFailedBeforeLoading() {
    let codex = ProviderStatus(provider: .codex, failureMessage: "The Codex CLI is unavailable.")
    let claude = ProviderStatus(provider: .claude, windows: [window(.fiveHour, 80, resetsIn: 7_200)])

    #expect(title([codex, claude]) == "Cdx unavailable | Cld 80% (2h 0m)")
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
        "OpenCode\t5-hour\t100% left",
        "\tWeekly\t61% left\t0d 11h",
        "\tMonthly\t75% left\t17d 0h",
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

@Test func aPassedResetShowsAFreshWindowUntilTheNextRead() {
    let passed = now.addingTimeInterval(-60)

    for kind in [QuotaWindow.Kind.fiveHour, .weekly, .monthly] {
        #expect(QuotaWindow(kind: kind, remainingPercent: 20, resetsAt: passed).current(at: now)
            == QuotaWindow(kind: kind, remainingPercent: 100, resetsAt: nil))
    }
}

@Test func anUnpassedResetKeepsTheProvidersTimeEvenAtFullQuota() {
    let providerReset = now.addingTimeInterval(4 * 3_600 + 58 * 60)
    let window = QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: providerReset)

    #expect(window.current(at: now) == window)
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

    #expect(title([codex, claude(updatedSecondsAgo: 14 * 60)]) == "Cdx 62% (0h 27m) | Cld 80% (2h 0m)")
    #expect(title([codex, claude(updatedSecondsAgo: 16 * 60)]) == "Cdx 62% (0h 27m) | Cld 80% (2h 0m) | stale")
}

@Test func anUnstartedFiveHourWindowHoldsAtFiveHoursBetweenReads() {
    let slidingReset = now.addingTimeInterval(5 * 3_600 - 90)

    #expect(QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: slidingReset, hasStarted: false)
        .current(at: now).resetsAt == now.addingTimeInterval(5 * 3_600))
    #expect(QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: slidingReset, hasStarted: true)
        .current(at: now).resetsAt == slidingReset)
    #expect(QuotaWindow(kind: .weekly, remainingPercent: 100, resetsAt: slidingReset, hasStarted: false)
        .current(at: now).resetsAt == slidingReset)
}

@Test @MainActor func titleStarsAProviderWithSpareWeeklyQuota() {
    func star(weeklyLeft: Int, resetsIn seconds: TimeInterval) -> String {
        title([ProviderStatus(provider: .codex, windows: [
            window(.fiveHour, 50, resetsIn: 3_600),
            window(.weekly, weeklyLeft, resetsIn: seconds),
        ])])
    }

    #expect(star(weeklyLeft: 89, resetsIn: 17 * 3_600) == "50·89% (1h 0m)*")
    #expect(star(weeklyLeft: 70, resetsIn: 2 * 86_400 + 3 * 3_600) == "50·70% (1h 0m)*")
    #expect(star(weeklyLeft: 83, resetsIn: 5 * 86_400 + 18 * 3_600) == "50·83% (1h 0m)")
    #expect(star(weeklyLeft: 60, resetsIn: 2 * 86_400) == "50·60% (1h 0m)")
    #expect(star(weeklyLeft: 0, resetsIn: 17 * 3_600) == "50·0% (1h 0m)")
}

@Test @MainActor func titleStarsAProviderWithSpareMonthlyQuota() {
    func star(weeklyLeft: Int, monthlyLeft: Int, monthlyResetsIn seconds: TimeInterval) -> String {
        title([ProviderStatus(provider: .openCodeGo, windows: [
            window(.fiveHour, 50, resetsIn: 3_600),
            window(.weekly, weeklyLeft, resetsIn: 6 * 86_400),
            window(.monthly, monthlyLeft, resetsIn: seconds),
        ])])
    }

    // Spare monthly quota alone earns the mark, under the same rule as weekly.
    #expect(star(weeklyLeft: 90, monthlyLeft: 70, monthlyResetsIn: 2 * 86_400 + 3 * 3_600) == "50·90·70% (1h 0m)*")
    #expect(star(weeklyLeft: 90, monthlyLeft: 5, monthlyResetsIn: 17 * 3_600) == "50·90·5% (1h 0m)*")
    #expect(star(weeklyLeft: 90, monthlyLeft: 70, monthlyResetsIn: 10 * 86_400) == "50·90·70% (1h 0m)")
}

@Test @MainActor func statusCellsCarryEachProvidersBarsAndCountdown() {
    let claude = ProviderStatus(provider: .claude, windows: [
        window(.fiveHour, 78, resetsIn: 7_200),
        window(.weekly, 97, resetsIn: 6 * 86_400),
    ], updatedAt: now)
    let openCode = ProviderStatus(provider: .openCodeGo, windows: [
        QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: nil, hasStarted: false),
        window(.weekly, 100, resetsIn: 3 * 86_400 + 23 * 3_600),
        window(.monthly, 75, resetsIn: 3 * 86_400),
    ], updatedAt: now)
    let codex = ProviderStatus(provider: .codex, failureMessage: "The Codex CLI is unavailable.")

    let cells = UsageMenu.statusCells(providers: [claude, openCode, codex], formatter: ResetTimeFormatter(), now: now)

    #expect(cells == [
        // The pace is the share of the thin bar's window still to come: OpenCode's monthly, the tighter one.
        StatusCell(name: "CLD", countdown: "2h 0m", fiveHourLeft: 78, longTermLeft: 97, longTermPace: 6.0 / 7, isDimmed: false),
        StatusCell(name: "OPC", countdown: "5h 0m", fiveHourLeft: 100, longTermLeft: 75, longTermPace: 0.1, isDimmed: false),
        StatusCell(name: "CDX", countdown: nil, fiveHourLeft: nil, longTermLeft: nil, longTermPace: nil, isDimmed: true),
    ])
}

@Test @MainActor func statusCellsLeaveTheFiveHourBarEmptyWhenAPlanHasOnlyAWeeklyWindow() {
    let codex = ProviderStatus(provider: .codex, windows: [window(.weekly, 100, resetsIn: 6 * 86_400 + 23 * 3_600)])

    let cells = UsageMenu.statusCells(providers: [codex], formatter: ResetTimeFormatter(), now: now)

    #expect(cells == [
        StatusCell(name: "CDX", countdown: "6d 23h", fiveHourLeft: nil, longTermLeft: 100, longTermPace: 167.0 / 168, isDimmed: false),
    ])
}

@Test @MainActor func statusCellsDimStaleProvidersAndSkipLoadingOnes() {
    let stale = ProviderStatus(
        provider: .claude,
        windows: [window(.fiveHour, 40, resetsIn: 3_600)],
        updatedAt: now.addingTimeInterval(-16 * 60)
    )
    let loading = ProviderStatus(provider: .openCodeGo)

    let cells = UsageMenu.statusCells(providers: [stale, loading], formatter: ResetTimeFormatter(), now: now)

    #expect(cells.map(\.name) == ["CLD"])
    #expect(cells.first?.isDimmed == true)
}

@Test @MainActor func menuBarImageKeepsOneWidthWhateverTheCountdownSays() {
    func width(_ name: String, _ countdown: String?) -> CGFloat {
        StatusBarImage.image(for: [
            StatusCell(name: name, countdown: countdown, fiveHourLeft: 50, longTermLeft: 50, longTermPace: 0.5, isDimmed: false),
        ]).size.width
    }

    let widths = [width("CLD", "4h 59m"), width("CLD", "5h 0m"), width("CLD", nil), width("OPC", "0h 7m"), width("CDX", "3d 2h")]
    #expect(Set(widths).count == 1)
}
