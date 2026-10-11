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

    #expect(ClaudeQuota.credential(from: credential, now: now)
        == .token("token", expiresAt: Date(timeIntervalSince1970: 1_790_000_060)))
    #expect(ClaudeQuota.credential(from: credential, now: now.addingTimeInterval(61)) == .expired)
    #expect(ClaudeQuota.credential(from: Data("not json".utf8), now: now) == .unrecognized)
    #expect(ClaudeQuota.credential(from: Data(#"{"other":{}}"#.utf8), now: now) == .unrecognized)
}

@Test func openCodeGoUsageMapsAllThreeWindows() throws {
    let json = #"{"usage":{"rolling":{"status":"ok","percent":0,"resetsAt":"2026-09-30T04:58:37.582Z"},"weekly":{"status":"ok","percent":12.5,"resetsAt":"2026-10-05T00:00:00.000Z"},"monthly":{"status":"ok","percent":25,"resetsAt":"2026-10-03T06:50:27.000Z"}}}"#

    let windows = try OpenCodeGoQuota.windows(from: Data(json.utf8))

    #expect(windows == [
        QuotaWindow(kind: .fiveHour, remainingPercent: 100, resetsAt: Date(timeIntervalSince1970: 1_790_744_317.582), hasStarted: false),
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

@Test func menuBarLeavesOutHiddenProvidersUnlessThatHidesThemAll() {
    let all = [Provider.claude, .openCodeGo, .codex].map { ProviderStatus(provider: $0) }
    func shown(_ hidden: [String]) -> [Provider] {
        menuBarProviders(all, hiding: hidden).map(\.provider)
    }

    #expect(shown(["codex"]) == [.claude, .openCodeGo])
    #expect(shown(["codex", "opencode", "gemini"]) == [.claude])
    #expect(shown([]) == [.claude, .openCodeGo, .codex])
    // An empty status item couldn't be clicked to open the menu, so hiding everything shows everything.
    #expect(shown(["codex", "claude", "opencode"]) == [.claude, .openCodeGo, .codex])
}

@Test func quotaResultsUpdateAProviderStatus() {
    let windows = [QuotaWindow(kind: .fiveHour, remainingPercent: 40, resetsAt: nil)]
    let loaded = ProviderStatus(provider: .claude, windows: windows)

    let now = Date(timeIntervalSince1970: 1_790_000_000)
    func apply(_ result: QuotaFetchResult, to status: ProviderStatus?) -> ProviderStatus? {
        ProviderStatus.applying(result, to: status, for: .claude, at: now)
    }

    #expect(apply(.rateLimited("slow down"), to: loaded) == loaded)
    #expect(apply(.rateLimited("slow down"), to: nil) == ProviderStatus(provider: .claude, failureMessage: "slow down"))
    #expect(apply(.failure("down"), to: loaded) == ProviderStatus(provider: .claude, windows: windows, failureMessage: "down"))
    #expect(apply(.windows([]), to: ProviderStatus(provider: .claude, failureMessage: "down"))
        == ProviderStatus(provider: .claude, windows: [], updatedAt: now))
    #expect(apply(.notConfigured, to: loaded) == nil)
}

@Test func claudeReaderReadsTheKeychainOnlyWhenTheLoginExpiresOrIsRejected() async {
    let keychainReads = Counter()
    let responses = ResponseQueue([.windows([]), .windows([]), .failure("rejected"), .windows([]), .windows([])])
    let expiresAt = Date(timeIntervalSince1970: 1_790_000_600)
    let login = Data(#"{"claudeAiOauth":{"accessToken":"token","expiresAt":1790000600000}}"#.utf8)
    let reader = ClaudeQuotaReader(
        readKeychain: { keychainReads.increment(); return .found(login) },
        requestUsage: { _ in responses.next() },
        renewLogin: {}
    )
    let now = Date(timeIntervalSince1970: 1_790_000_000)

    _ = await reader.fetch(now: now)
    _ = await reader.fetch(now: now.addingTimeInterval(60))
    #expect(keychainReads.value == 1)

    #expect(await reader.fetch(now: now.addingTimeInterval(120)) == .failure("rejected"))
    _ = await reader.fetch(now: now.addingTimeInterval(180))
    #expect(keychainReads.value == 2)

    // The expired login is read, then read again after asking Claude Code to renew it.
    _ = await reader.fetch(now: expiresAt)
    #expect(keychainReads.value == 4)
}

@Test func claudeReaderReportsAMissingLoginAsNotConfigured() async {
    let reader = ClaudeQuotaReader(readKeychain: { .missing }, requestUsage: { _ in .windows([]) })

    #expect(await reader.fetch(now: Date()) == .notConfigured)
}

@Test func claudeReaderAsksClaudeCodeToRenewAnExpiredLogin() async {
    let keychain = RenewableKeychain(renews: true)
    let reader = ClaudeQuotaReader(
        readKeychain: { keychain.read() },
        requestUsage: { _ in .windows([]) },
        renewLogin: { keychain.renew() }
    )

    #expect(await reader.fetch(now: RenewableKeychain.now) == .windows([]))
    #expect(keychain.renewals == 1)
}

@Test func claudeReaderRetriesAFailedRenewalOnceThenWaitsForASignIn() async {
    let keychain = RenewableKeychain(renews: false)
    let reader = ClaudeQuotaReader(
        readKeychain: { keychain.read() },
        requestUsage: { _ in .windows([]) },
        renewLogin: { keychain.renew() }
    )
    let now = RenewableKeychain.now

    guard case .failure = await reader.fetch(now: now) else {
        Issue.record("an unrenewed login should report a failure")
        return
    }
    _ = await reader.fetch(now: now.addingTimeInterval(120))
    _ = await reader.fetch(now: now.addingTimeInterval(240))
    // One try when the expiry is seen, one retry on the next poll, then nothing until a sign-in.
    #expect(keychain.renewals == 2)

    // Signing in from a terminal brings a valid login back, and the next expiry gets its own attempts.
    keychain.signIn(until: now.addingTimeInterval(3600))
    #expect(await reader.fetch(now: now.addingTimeInterval(360)) == .windows([]))
    keychain.renewsFromNowOn()
    keychain.signIn(until: now.addingTimeInterval(-60))
    #expect(await reader.fetch(now: now.addingTimeInterval(3700)) == .windows([]))
    #expect(keychain.renewals == 3)
}

/// A keychain whose login starts expired and turns valid when renewed, if renewing works.
private final class RenewableKeychain: @unchecked Sendable {
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    private let lock = NSLock()
    private var renews: Bool
    private var expiresAt = RenewableKeychain.now.addingTimeInterval(-60)
    private var count = 0

    init(renews: Bool) {
        self.renews = renews
    }

    var renewals: Int { lock.withLock { count } }

    func read() -> ClaudeQuota.KeychainRead {
        let millis = Int(lock.withLock { expiresAt }.timeIntervalSince1970 * 1000)
        return .found(Data(#"{"claudeAiOauth":{"accessToken":"token","expiresAt":\#(millis)}}"#.utf8))
    }

    func renew() {
        lock.withLock {
            count += 1
            if renews { expiresAt = RenewableKeychain.now.addingTimeInterval(7200) }
        }
    }

    func signIn(until date: Date) {
        lock.withLock { expiresAt = date }
    }

    func renewsFromNowOn() {
        lock.withLock { renews = true }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }

    func increment() {
        lock.withLock { count += 1 }
    }
}

private final class ResponseQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [QuotaFetchResult]

    init(_ responses: [QuotaFetchResult]) {
        self.responses = responses
    }

    func next() -> QuotaFetchResult {
        lock.withLock { responses.removeFirst() }
    }
}

@Test func windowsStartOnlyOnceTheProviderReportsAnyUsage() throws {
    let claude = try ClaudeQuota.windows(from: Data(#"{"five_hour":{"utilization":0,"resets_at":null},"seven_day":{"utilization":0.4,"resets_at":null}}"#.utf8))
    let openCode = try OpenCodeGoQuota.windows(from: Data(#"{"usage":{"rolling":{"percent":0},"weekly":{"percent":0.4}}}"#.utf8))
    let codex = RateLimitSnapshot(primary: RateLimitWindow(usedPercent: 0), secondary: RateLimitWindow(usedPercent: 1)).quotaWindows

    #expect(claude.map(\.hasStarted) == [false, true])
    #expect(claude.map(\.remainingPercent) == [100, 100])
    #expect(openCode.map(\.hasStarted) == [false, true])
    #expect(codex.map(\.hasStarted) == [false, true])
}
