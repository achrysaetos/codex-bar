import Foundation

enum Provider: String, CaseIterable, Sendable {
    case codex = "Codex"
    case claude = "Claude"
    case openCodeGo = "OpenCode"

    var shortName: String {
        switch self {
        case .codex: "Cdx"
        case .claude: "Cld"
        case .openCodeGo: "Opc"
        }
    }

    /// Where `ccusage` reads this provider's local logs, so an unchanged fingerprint can skip the run.
    func logLocations(environment: [String: String], home: String) -> [URL] {
        func paths(_ bases: [String], _ suffixes: [String]) -> [URL] {
            bases.flatMap { base in suffixes.map { URL(fileURLWithPath: base).appendingPathComponent($0) } }
        }
        switch self {
        case .codex:
            return paths([environment["CODEX_HOME"] ?? "\(home)/.codex"], ["sessions", "archived_sessions"])
        case .claude:
            let bases = environment["CLAUDE_CONFIG_DIR"].map { $0.split(separator: ",").map(String.init) }
                ?? ["\(home)/.claude", "\(home)/.config/claude"]
            return paths(bases, ["projects"])
        case .openCodeGo:
            let base = environment["OPENCODE_DATA_DIR"] ?? "\(home)/.local/share/opencode"
            return paths([base], ["storage", "opencode.db", "opencode.db-wal"])
        }
    }

    /// Names the provider in the `providerOrder` setting and in its `ccusage` subcommand.
    var id: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .openCodeGo: "opencode"
        }
    }
}

struct QuotaWindow: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case fiveHour
        case weekly
        case monthly
        case primary
        case secondary

        var name: String {
            switch self {
            case .fiveHour: "5-hour"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            case .primary: "Primary"
            case .secondary: "Secondary"
            }
        }

        /// Codex reports an unrecognized first window as primary, which is its 5-hour slot.
        var isShortTerm: Bool {
            self == .fiveHour || self == .primary
        }

        var countdownUnits: CountdownUnits {
            switch self {
            case .fiveHour, .primary: .hoursMinutes
            case .weekly, .monthly, .secondary: .daysHours
            }
        }

        /// Monthly is taken as 30 days; OpenCode reports only when it resets, not how long it lasts.
        var length: TimeInterval? {
            switch self {
            case .weekly: 7 * 86_400
            case .monthly: 30 * 86_400
            case .fiveHour, .primary, .secondary: nil
            }
        }
    }

    let kind: Kind
    let remainingPercent: Int?
    let resetsAt: Date?
    /// False only when the provider reports exactly zero usage, never from a percentage that rounds to 100.
    var hasStarted = true

    /// A window whose reset time has passed has reset. Its next reset time comes from the next read.
    /// An unstarted 5-hour window holds at five hours: providers report it as sliding "five hours from now",
    /// which would otherwise tick down between reads and jump back on the next one.
    func current(at now: Date) -> QuotaWindow {
        if kind == .fiveHour, !hasStarted {
            return QuotaWindow(
                kind: kind,
                remainingPercent: remainingPercent,
                resetsAt: now.addingTimeInterval(5 * 60 * 60),
                hasStarted: false
            )
        }
        guard let resetsAt, resetsAt <= now else { return self }
        return QuotaWindow(kind: kind, remainingPercent: remainingPercent.map { _ in 100 }, resetsAt: nil)
    }
}

struct ProviderStatus: Equatable, Sendable {
    let provider: Provider
    var windows: [QuotaWindow]?
    var tokenUsage: TokenUsageSnapshot?
    var failureMessage: String?
    /// When the windows last loaded; nil for Codex, whose app-server pushes updates and reports its own failures.
    var updatedAt: Date?
    var isRefreshing = false

    func isStale(at now: Date) -> Bool {
        (failureMessage != nil && windows != nil) || updatedAt.map { now.timeIntervalSince($0) > 15 * 60 } == true
    }

    /// Returns nil when the provider has no saved login. A rate limit keeps earlier windows without an error,
    /// because the caller backs off and the numbers are only minutes old.
    static func applying(
        _ result: QuotaFetchResult,
        to status: ProviderStatus?,
        for provider: Provider,
        at now: Date
    ) -> ProviderStatus? {
        switch result {
        case .notConfigured:
            return nil
        case let .windows(windows):
            return ProviderStatus(provider: provider, windows: windows, updatedAt: now)
        case let .rateLimited(message) where status?.windows == nil,
             let .failure(message):
            var status = status ?? ProviderStatus(provider: provider)
            status.failureMessage = message
            return status
        case .rateLimited:
            return status
        }
    }

    func current(at now: Date) -> ProviderStatus {
        var status = self
        status.windows = windows?.map { $0.current(at: now) }
        return status
    }
}

/// Providers named in `order` come first, in that order; the rest keep their default order.
func sortedProviders(_ statuses: [ProviderStatus], by order: [String]) -> [ProviderStatus] {
    func rank(_ status: ProviderStatus) -> Int {
        order.firstIndex(of: status.provider.id) ?? order.count
    }
    return statuses.enumerated()
        .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
        .map(\.element)
}

/// The menu-bar item leaves out hidden providers, but never all of them: an empty item couldn't be clicked.
func menuBarProviders(_ statuses: [ProviderStatus], hiding hidden: [String]) -> [ProviderStatus] {
    let shown = statuses.filter { !hidden.contains($0.provider.id) }
    return shown.isEmpty ? statuses : shown
}

enum QuotaFetchResult: Equatable, Sendable {
    case notConfigured
    case windows([QuotaWindow])
    case rateLimited(String)
    case failure(String)
}

/// Keeps the Claude Code login in memory, so the keychain is read only when the login expires or a request fails.
actor ClaudeQuotaReader {
    /// One retry on the next poll covers a network that's still down after wake; a login that fails twice
    /// is treated as dead, so it doesn't start Claude Code on every poll.
    static let renewalAttempts = 2

    private let readKeychain: @Sendable () async -> ClaudeQuota.KeychainRead
    private let requestUsage: @Sendable (String) async -> QuotaFetchResult
    private let renewLogin: @Sendable () async -> Void
    private var login: (token: String, expiresAt: Date?)?
    private var failedRenewals = 0

    init(
        readKeychain: @escaping @Sendable () async -> ClaudeQuota.KeychainRead = { await ClaudeQuota.readKeychain() },
        requestUsage: @escaping @Sendable (String) async -> QuotaFetchResult = { await ClaudeQuota.requestUsage(token: $0) },
        renewLogin: @escaping @Sendable () async -> Void = { await ClaudeQuota.renewLogin() }
    ) {
        self.readKeychain = readKeychain
        self.requestUsage = requestUsage
        self.renewLogin = renewLogin
    }

    func fetch(now: Date = Date()) async -> QuotaFetchResult {
        if login == nil || login?.expiresAt.map({ $0 <= now }) == true {
            login = nil
            if let problem = await loadLogin(now: now) { return problem }
        }
        guard let token = login?.token else { return .notConfigured }
        let result = await requestUsage(token)
        if case .failure = result {
            login = nil
        }
        return result
    }

    /// Claude Code renews an expired login itself and rewrites the keychain item; Codex Bar only ever reads it,
    /// because Claude Code rotates the refresh token and a second writer could sign it out.
    private func loadLogin(now: Date) async -> QuotaFetchResult? {
        var mayRenew = failedRenewals < Self.renewalAttempts
        while true {
            switch await readKeychain() {
            case .missing:
                return .notConfigured
            case .unreadable:
                return .failure("Codex Bar could not read the Claude Code login from the keychain.")
            case let .found(data):
                switch ClaudeQuota.credential(from: data, now: now) {
                case let .token(token, expiresAt):
                    login = (token, expiresAt)
                    failedRenewals = 0
                    return nil
                case .expired:
                    guard mayRenew else {
                        return .failure(failedRenewals < Self.renewalAttempts
                            ? "The saved Claude Code login expired and Codex Bar could not renew it yet. It will try again shortly."
                            : "The saved Claude Code login expired and could not be renewed. Run claude in a terminal to sign in again.")
                    }
                    mayRenew = false
                    failedRenewals += 1
                    await renewLogin()
                case .unrecognized:
                    return .failure("Codex Bar did not recognize the saved Claude Code login.")
                }
            }
        }
    }
}

enum ClaudeQuota {
    static func requestUsage(token: String) async -> QuotaFetchResult {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        return await fetchQuota(request, provider: .claude, parse: windows(from:))
    }

    enum Credential: Equatable {
        case token(String, expiresAt: Date?)
        case expired
        case unrecognized
    }

    static func credential(from data: Data, now: Date) -> Credential {
        struct Stored: Decodable {
            struct OAuth: Decodable {
                let accessToken: String
                let expiresAt: Double?
            }
            let claudeAiOauth: OAuth
        }
        guard let oauth = try? JSONDecoder().decode(Stored.self, from: data).claudeAiOauth else {
            return .unrecognized
        }
        let expiresAt = oauth.expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        if let expiresAt, expiresAt <= now {
            return .expired
        }
        return .token(oauth.accessToken, expiresAt: expiresAt)
    }

    static func windows(from data: Data) throws -> [QuotaWindow] {
        struct Limit: Decodable {
            let utilization: Double?
            let resets_at: String?
        }
        struct Usage: Decodable {
            let five_hour: Limit?
            let seven_day: Limit?
        }
        let usage = try JSONDecoder().decode(Usage.self, from: data)
        let limits: [(QuotaWindow.Kind, Limit?)] = [(.fiveHour, usage.five_hour), (.weekly, usage.seven_day)]
        return limits.compactMap { kind, limit in
            limit.map {
                QuotaWindow(
                    kind: kind,
                    remainingPercent: $0.utilization.map { remainingPercent(used: $0) },
                    resetsAt: $0.resets_at.flatMap(parseISO8601),
                    hasStarted: $0.utilization != 0
                )
            }
        }
    }

    /// `/usage` needs a valid login, so Claude Code renews an expired one first. It makes no model request,
    /// so it costs nothing and doesn't start a usage window.
    static func renewLogin() async {
        log("asking Claude Code to renew its expired login")
        let result = await runProcess(
            URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["claude", "-p", "/usage", "--no-session-persistence"],
            timeout: 60
        )
        log("claude exited with \(result.map { String($0.status) } ?? "no status")")
    }

    enum KeychainRead: Sendable {
        case missing
        case unreadable
        case found(Data)
    }

    static func readKeychain() async -> KeychainRead {
        log("reading the Claude Code login from the keychain")
        let result = await runProcess(
            URL(fileURLWithPath: "/usr/bin/security"),
            arguments: ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        )
        guard let result else { return .unreadable }
        switch result.status {
        case 0:
            return .found(result.output)
        case 44:
            return .missing
        default:
            return .unreadable
        }
    }
}

enum OpenCodeGoQuota {
    static func fetch(environment: [String: String] = ProcessInfo.processInfo.environment) async -> QuotaFetchResult {
        let dataHome = environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        let authURL = dataHome.appendingPathComponent("opencode/auth.json")
        guard
            let auth = try? Data(contentsOf: authURL),
            let key = apiKey(fromAuth: auth)
        else { return .notConfigured }

        var request = URLRequest(url: URL(string: "https://opencode.ai/zen/go/v1/usage")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return await fetchQuota(request, provider: .openCodeGo, parse: windows(from:))
    }

    static func apiKey(fromAuth data: Data) -> String? {
        struct Entry: Decodable {
            let key: String?
        }
        let entries = try? JSONDecoder().decode([String: Entry].self, from: data)
        return entries?["opencode-go"]?.key
    }

    static func windows(from data: Data) throws -> [QuotaWindow] {
        struct Limit: Decodable {
            let percent: Double?
            let resetsAt: String?
        }
        struct Usage: Decodable {
            let rolling: Limit?
            let weekly: Limit?
            let monthly: Limit?
        }
        struct Response: Decodable {
            let usage: Usage
        }
        let usage = try JSONDecoder().decode(Response.self, from: data).usage
        let limits: [(QuotaWindow.Kind, Limit?)] = [
            (.fiveHour, usage.rolling),
            (.weekly, usage.weekly),
            (.monthly, usage.monthly),
        ]
        return limits.compactMap { kind, limit in
            limit.map {
                QuotaWindow(
                    kind: kind,
                    remainingPercent: $0.percent.map { remainingPercent(used: $0) },
                    resetsAt: $0.resetsAt.flatMap(parseISO8601),
                    hasStarted: $0.percent != 0
                )
            }
        }
    }
}

func remainingPercent(used: Double) -> Int {
    min(100, max(0, Int((100 - used).rounded())))
}

func parseISO8601(_ string: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: string) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: string)
}

private func fetchQuota(
    _ request: URLRequest,
    provider: Provider,
    parse: (Data) throws -> [QuotaWindow]
) async -> QuotaFetchResult {
    var request = request
    request.timeoutInterval = 20
    let name = provider.rawValue
    let data: Data
    let response: URLResponse
    do {
        (data, response) = try await URLSession.shared.data(for: request)
    } catch {
        return .failure("Codex Bar could not reach \(name).")
    }
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200:
        guard let windows = try? parse(data), !windows.isEmpty else {
            return .failure("\(name) returned usage Codex Bar could not read.")
        }
        return .windows(windows)
    case 401, 403:
        return .failure("\(name) rejected the saved login. Sign in again.")
    case 429:
        return .rateLimited("\(name) is rate-limiting usage checks. Retrying in 5 minutes.")
    case let status:
        return .failure("\(name) usage check failed (HTTP \(status.map(String.init) ?? "unknown")).")
    }
}

/// Terminates the process after `timeout`, so an unanswered keychain prompt or a hung shell can't block forever.
func runProcessSync(
    _ executableURL: URL,
    arguments: [String],
    timeout: TimeInterval = 30
) -> (status: Int32, output: Data)? {
    let process = Process()
    let output = Pipe()
    process.executableURL = executableURL
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
        if process.isRunning { process.terminate() }
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, data)
}

func runProcess(
    _ executableURL: URL,
    arguments: [String],
    timeout: TimeInterval = 30
) async -> (status: Int32, output: Data)? {
    await Task.detached {
        runProcessSync(executableURL, arguments: arguments, timeout: timeout)
    }.value
}
