import Foundation
import Testing
@testable import CodexBar

@Test func claudeUsageMapsUtilizationToRemainingWindows() throws {
    let json = #"{"five_hour":{"utilization":23.6,"resets_at":"2026-09-30T04:00:00.123456+00:00"},"seven_day":{"utilization":104.0,"resets_at":null},"seven_day_opus":{"utilization":10,"resets_at":null}}"#

    let windows = try ClaudeQuota.windows(from: Data(json.utf8))

    #expect(windows.map(\.kind) == [.fiveHour, .weekly])
    #expect(windows.map(\.remainingPercent) == [76, 0])
    let fiveHourReset = try #require(windows[0].resetsAt)
    #expect(abs(fiveHourReset.timeIntervalSince1970 - 1_790_740_800.123456) < 0.001)
    #expect(windows[1].resetsAt == nil)
}

@Test func claudeUsageAcceptsWholeSecondResetTimes() throws {
    let json = #"{"five_hour":{"utilization":40,"resets_at":"2026-01-19T22:15:00Z"}}"#

    let windows = try ClaudeQuota.windows(from: Data(json.utf8))

    #expect(windows.first?.resetsAt == Date(timeIntervalSince1970: 1_768_860_900))
}

@Test func claudeCredentialDistinguishesExpiredFromUnrecognized() {
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let credential = Data(#"{"claudeAiOauth":{"accessToken":"token","refreshToken":"r","expiresAt":1790000060000,"scopes":["user:inference"]}}"#.utf8)

    #expect(ClaudeQuota.credential(from: credential, now: now) == .token("token"))
    #expect(ClaudeQuota.credential(from: credential, now: now.addingTimeInterval(61)) == .expired)
    #expect(ClaudeQuota.credential(from: Data("not json".utf8), now: now) == .unrecognized)
    #expect(ClaudeQuota.credential(from: Data(#"{"other":{}}"#.utf8), now: now) == .unrecognized)
}

@Test func openCodeGoUsageMapsAllThreeWindows() throws {
    let json = #"{"usage":{"rolling":{"status":"ok","percent":0,"resetsAt":"2026-09-30T04:58:37.582Z"},"weekly":{"status":"ok","percent":12.5,"resetsAt":"2026-10-05T00:00:00.000Z"},"monthly":{"status":"ok","percent":25,"resetsAt":"2026-10-03T06:50:27.000Z"}}}"#

    let windows = try OpenCodeGoQuota.windows(from: Data(json.utf8))

    #expect(windows == [
        QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: Date(timeIntervalSince1970: 1_790_744_317.582)),
        QuotaWindow(kind: .weekly, remainingPercent: 88, resetsAt: Date(timeIntervalSince1970: 1_791_158_400)),
        QuotaWindow(kind: .monthly, remainingPercent: 75, resetsAt: Date(timeIntervalSince1970: 1_791_010_227)),
    ])
}

@Test func openCodeGoKeyComesOnlyFromTheGoEntry() {
    let auth = Data(#"{"opencode":{"type":"api","key":"zen-key"},"opencode-go":{"type":"api","key":"go-key"}}"#.utf8)

    #expect(OpenCodeGoQuota.apiKey(fromAuth: auth) == "go-key")
    #expect(OpenCodeGoQuota.apiKey(fromAuth: Data(#"{"opencode":{"type":"api","key":"zen-key"}}"#.utf8)) == nil)
}

@Test func openCodeGoIsNotConfiguredWithoutAnAuthFile() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(await OpenCodeGoQuota.fetch(environment: ["XDG_DATA_HOME": directory.path]) == .notConfigured)
}

@Test func openCodeGoWindowWithoutPercentIsUnavailableNotFatal() throws {
    let json = #"{"usage":{"rolling":{"status":"limited","resetsAt":"2026-09-30T04:58:37.582Z"},"weekly":{"status":"ok","percent":10}}}"#

    let windows = try OpenCodeGoQuota.windows(from: Data(json.utf8))

    #expect(windows.map(\.remainingPercent) == [nil, 90])
}

@Test func processRunnerGivesUpAfterItsDeadline() async {
    let clock = ContinuousClock()
    let startedAt = clock.now

    let result = await runProcess(URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], timeout: 0.2)

    #expect(result?.status != 0)
    #expect(startedAt.duration(to: clock.now) < .seconds(2))
}

@Test func providerOrderPutsNamedProvidersFirstAndKeepsTheRestInDefaultOrder() {
    let defaults = [Provider.codex, .claude, .openCodeGo].map { ProviderStatus(provider: $0) }
    func order(_ ids: [String]) -> [Provider] {
        sortedProviders(defaults, by: ids).map(\.provider)
    }

    #expect(order(["opencode", "claude", "codex"]) == [.openCodeGo, .claude, .codex])
    #expect(order(["claude"]) == [.claude, .codex, .openCodeGo])
    #expect(order(["gemini", "opencode"]) == [.openCodeGo, .codex, .claude])
    #expect(order([]) == [.codex, .claude, .openCodeGo])
}

@Test func quotaResultsUpdateAProviderStatus() {
    let windows = [QuotaWindow(kind: .fiveHour, remainingPercent: 40, resetsAt: nil)]
    let loaded = ProviderStatus(provider: .claude, windows: windows)

    #expect(ProviderStatus.applying(.rateLimited("slow down"), to: loaded, for: .claude) == loaded)
    #expect(ProviderStatus.applying(.rateLimited("slow down"), to: nil, for: .claude)
        == ProviderStatus(provider: .claude, failureMessage: "slow down"))
    #expect(ProviderStatus.applying(.failure("down"), to: loaded, for: .claude)
        == ProviderStatus(provider: .claude, windows: windows, failureMessage: "down"))
    #expect(ProviderStatus.applying(.windows([]), to: ProviderStatus(provider: .claude, failureMessage: "down"), for: .claude)
        == ProviderStatus(provider: .claude, windows: []))
    #expect(ProviderStatus.applying(.notConfigured, to: loaded, for: .claude) == nil)
}
