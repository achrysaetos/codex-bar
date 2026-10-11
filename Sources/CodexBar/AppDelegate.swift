import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let initializeRequestId = 0
    private static let reconnectDelays: [TimeInterval] = [2, 5, 15, 30, 60]
    private static let claudeReader = ClaudeQuotaReader()
    private static let quotaReaders: [(Provider, @Sendable () async -> QuotaFetchResult)] = [
        (.claude, { await claudeReader.fetch() }),
        (.openCodeGo, { await OpenCodeGoQuota.fetch() }),
    ]

    private var usageMenu: UsageMenu!
    private static let providers: [Provider] = [.codex, .claude, .openCodeGo]
    private let ccusageReaders = Dictionary(uniqueKeysWithValues: providers.map {
        ($0, CCUsageReader(
            command: $0.id,
            logLocations: $0.logLocations(
                environment: ProcessInfo.processInfo.environment,
                home: NSHomeDirectory()
            )
        ))
    })

    private var connection: AppServerConnection?
    private var connectionId = UUID()
    private var isInitialized = false
    private var nextRequestId = 1
    private var pendingRateLimitRequestId: Int?
    private var pendingTokenUsageRequestId: Int?
    private var snapshot: RateLimitSnapshot?
    private var accountTokenUsage: TokenUsageSnapshot?
    private var localTokenUsage: [Provider: TokenUsageSnapshot] = [:]
    private var failureMessage: String?
    private var isRefreshing = false
    private var localUsageRefreshing: Set<Provider> = []
    private var reconnectAttempt = 0
    private var providerStatuses: [Provider: ProviderStatus] = [:]
    private var refreshingProviders: Set<Provider> = []
    private var rateLimitedUntil: [Provider: Date] = [:]

    private var initializationTimeoutTimer: Timer?
    private var readTimeoutTimer: Timer?
    private var reconnectTimer: Timer?
    private var notificationRefreshTimer: Timer?
    private var quotaPollTimer: Timer?
    private var tokenPollTimer: Timer?
    private var countdownTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        usageMenu = UsageMenu(
            refreshAction: { [weak self] in self?.refreshNow() },
            quitAction: { NSApplication.shared.terminate(nil) }
        )
        render()
        startConnection()
        requestLocalTokenUsage()
        requestProviderQuotas()
        // Quota checks are single small requests; ccusage re-reads local logs, so tokens poll less often.
        quotaPollTimer = scheduleTimer(120, #selector(pollQuotas), repeats: true)
        tokenPollTimer = scheduleTimer(300, #selector(pollTokenUsage), repeats: true)
        countdownTimer = scheduleTimer(60, #selector(updateCountdown), repeats: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        invalidateTimers()
        ccusageReaders.values.forEach { $0.cancel() }
        ccusageReaders.values.forEach { $0.cancelAndWait() }
        connection?.stopAndWait()
    }

    private func startConnection() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        stopConnection()
        isRefreshing = snapshot != nil || accountTokenUsage != nil
        failureMessage = isRefreshing ? "Reconnecting to Codex…" : nil
        render()

        let newConnectionId = UUID()
        connectionId = newConnectionId
        let newConnection = AppServerConnection { [weak self] event in
            guard let self else { return }
            self.receive(event, from: newConnectionId)
        }
        connection = newConnection
        newConnection.start()
    }

    private func receive(_ event: AppServerConnection.Event, from sourceConnectionId: UUID) {
        guard sourceConnectionId == connectionId else { return }

        switch event {
        case .started:
            connection?.sendInitialize(id: Self.initializeRequestId)
            initializationTimeoutTimer = scheduleTimer(10, #selector(initializationTimedOut))

        case let .message(message):
            receive(message)

        case let .failed(userMessage, details):
            log(details)
            failAndReconnect(userMessage)

        case let .exited(status, stderr):
            if !stderr.isEmpty { log(stderr) }
            let message = status == 127
                ? "The Codex CLI is unavailable. Install it or add codex to PATH."
                : "The Codex app-server exited unexpectedly."
            failAndReconnect(message)
        }
    }

    private func receive(_ message: AppServerMessage) {
        switch message {
        case .response(id: Self.initializeRequestId):
            initializationTimeoutTimer?.invalidate()
            initializationTimeoutTimer = nil
            isInitialized = true
            connection?.sendInitialized()
            requestUsage()

        case let .rateLimitsResponse(id, newSnapshot):
            guard id == pendingRateLimitRequestId else { return }
            pendingRateLimitRequestId = nil
            snapshot = newSnapshot
            reconnectAttempt = 0
            finishRefreshIfComplete()

        case let .tokenUsageResponse(id, dailyUsageBuckets):
            guard id == pendingTokenUsageRequestId else { return }
            pendingTokenUsageRequestId = nil
            if let dailyUsageBuckets {
                let now = Date()
                let tokensByDate = Dictionary(
                    dailyUsageBuckets.map { ($0.startDate, $0.tokens) },
                    uniquingKeysWith: { _, newest in newest }
                )
                if let totals = TokenUsageTotals.rolling(tokensByDate: tokensByDate, on: now) {
                    accountTokenUsage = TokenUsageSnapshot(
                        totals: totals,
                        source: .account,
                        reportingDate: now,
                        updatedAt: now
                    )
                }
            }
            reconnectAttempt = 0
            finishRefreshIfComplete()

        case let .rateLimitsUpdated(update):
            guard update.limitId == nil || update.limitId == "codex" else { return }
            snapshot = snapshot?.merging(update) ?? update
            failureMessage = nil
            render()
            scheduleNotificationRefresh()

        case let .error(id, message):
            if id == Self.initializeRequestId {
                failAndReconnect("Codex rejected initialization: \(String(message.prefix(160)))")
                return
            }
            if id == pendingRateLimitRequestId {
                pendingRateLimitRequestId = nil
            }
            if id == pendingTokenUsageRequestId {
                pendingTokenUsageRequestId = nil
            }
            failureMessage = "Codex could not read usage: \(String(message.prefix(160)))"
            finishRefreshIfComplete()

        case let .response(id):
            if id == pendingTokenUsageRequestId {
                pendingTokenUsageRequestId = nil
                finishRefreshIfComplete()
            } else if id == pendingRateLimitRequestId {
                pendingRateLimitRequestId = nil
                failureMessage = "Codex returned no rate-limit data."
                finishRefreshIfComplete()
            }

        case .ignored:
            break
        }
    }

    private func requestUsage() {
        guard
            isInitialized,
            pendingRateLimitRequestId == nil,
            pendingTokenUsageRequestId == nil
        else { return }

        let rateLimitRequestId = nextRequestId
        let tokenUsageRequestId = nextRequestId + 1
        nextRequestId += 2
        pendingRateLimitRequestId = rateLimitRequestId
        pendingTokenUsageRequestId = tokenUsageRequestId
        isRefreshing = true
        failureMessage = nil
        render()
        connection?.readRateLimits(id: rateLimitRequestId)
        connection?.readTokenUsage(id: tokenUsageRequestId)

        readTimeoutTimer?.invalidate()
        readTimeoutTimer = scheduleTimer(20, #selector(usageReadTimedOut))
    }

    private func finishRefreshIfComplete() {
        guard pendingRateLimitRequestId == nil, pendingTokenUsageRequestId == nil else {
            render()
            return
        }

        readTimeoutTimer?.invalidate()
        readTimeoutTimer = nil
        isRefreshing = false
        render()
    }

    private func scheduleNotificationRefresh() {
        notificationRefreshTimer?.invalidate()
        notificationRefreshTimer = scheduleTimer(1, #selector(refreshAfterNotification))
    }

    private func requestLocalTokenUsage() {
        for provider in Self.providers where !localUsageRefreshing.contains(provider) {
            localUsageRefreshing.insert(provider)
            ccusageReaders[provider]?.read { [weak self] result in
                guard let self else { return }
                localUsageRefreshing.remove(provider)
                switch result {
                case let .success(measurement):
                    localTokenUsage[provider] = TokenUsageSnapshot(
                        totals: measurement.totals,
                        source: .local,
                        reportingDate: measurement.reportingDate,
                        updatedAt: Date()
                    )
                case let .failure(error):
                    log("Local \(provider.rawValue) token usage unavailable: \(error)")
                }
                render()
            }
        }
        render()
    }

    private func requestProviderQuotas() {
        let now = Date()
        for (provider, fetch) in Self.quotaReaders
        where !refreshingProviders.contains(provider) && rateLimitedUntil[provider].map({ $0 <= now }) ?? true {
            refreshingProviders.insert(provider)
            Task { [weak self] in
                let result = await fetch()
                self?.receive(result, for: provider)
            }
        }
        render()
    }

    private func receive(_ result: QuotaFetchResult, for provider: Provider) {
        refreshingProviders.remove(provider)
        switch result {
        case let .rateLimited(message):
            rateLimitedUntil[provider] = Date().addingTimeInterval(300)
            log("\(provider.rawValue) usage unavailable: \(message)")
        case let .failure(message):
            log("\(provider.rawValue) usage unavailable: \(message)")
        case .notConfigured, .windows:
            break
        }
        providerStatuses[provider] = ProviderStatus.applying(
            result,
            to: providerStatuses[provider],
            for: provider,
            at: Date()
        )
        render()
    }

    private func failAndReconnect(_ message: String) {
        guard reconnectTimer == nil else { return }

        stopConnection()
        isRefreshing = false

        let delayIndex = min(reconnectAttempt, Self.reconnectDelays.count - 1)
        let delay = Self.reconnectDelays[delayIndex]
        reconnectAttempt += 1
        failureMessage = "\(message) Reconnecting in \(Int(delay)) seconds."
        render()

        reconnectTimer = scheduleTimer(delay, #selector(reconnect))
    }

    private func stopConnection() {
        initializationTimeoutTimer?.invalidate()
        readTimeoutTimer?.invalidate()
        notificationRefreshTimer?.invalidate()
        pendingRateLimitRequestId = nil
        pendingTokenUsageRequestId = nil
        isInitialized = false
        connection?.stop()
    }

    // `.common` includes the event-tracking mode, so timers keep firing while the menu is open.
    private func scheduleTimer(_ interval: TimeInterval, _ selector: Selector, repeats: Bool = false) -> Timer {
        let timer = Timer(timeInterval: interval, target: self, selector: selector, userInfo: nil, repeats: repeats)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func render() {
        let codex = ProviderStatus(
            provider: .codex,
            windows: snapshot?.quotaWindows,
            tokenUsage: TokenUsageSnapshot.preferred(
                local: localTokenUsage[.codex],
                account: accountTokenUsage
            ),
            failureMessage: failureMessage,
            isRefreshing: isRefreshing || localUsageRefreshing.contains(.codex)
        )
        let others = Self.quotaReaders.compactMap { provider, _ in
            providerStatuses[provider].map { status in
                var status = status
                status.tokenUsage = TokenUsageSnapshot.preferred(local: localTokenUsage[provider], account: nil)
                status.isRefreshing = refreshingProviders.contains(provider)
                    || localUsageRefreshing.contains(provider)
                return status
            }
        }
        let settings = UserDefaults(suiteName: "CodexBar")
        usageMenu.render(
            providers: sortedProviders(
                [codex] + others,
                by: settings?.stringArray(forKey: "providerOrder") ?? []
            ),
            hiddenInMenuBar: settings?.stringArray(forKey: "hiddenProviders") ?? [],
            isRefreshing: codex.isRefreshing || !refreshingProviders.isEmpty || !localUsageRefreshing.isEmpty
        )
    }

    @objc private func updateCountdown() {
        render()
    }

    private func invalidateTimers() {
        initializationTimeoutTimer?.invalidate()
        readTimeoutTimer?.invalidate()
        reconnectTimer?.invalidate()
        notificationRefreshTimer?.invalidate()
        quotaPollTimer?.invalidate()
        tokenPollTimer?.invalidate()
        countdownTimer?.invalidate()
    }

    private func refreshNow() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        requestLocalTokenUsage()
        requestProviderQuotas()
        if isInitialized {
            requestUsage()
        } else {
            startConnection()
        }
    }

    @objc private func pollQuotas() {
        requestUsage()
        requestProviderQuotas()
    }

    @objc private func pollTokenUsage() {
        requestLocalTokenUsage()
    }

    @objc private func refreshAfterNotification() {
        notificationRefreshTimer = nil
        requestUsage()
    }

    @objc private func reconnect() {
        reconnectTimer = nil
        startConnection()
    }

    @objc private func initializationTimedOut() {
        initializationTimeoutTimer = nil
        failAndReconnect("The Codex app-server did not initialize in time.")
    }

    @objc private func usageReadTimedOut() {
        readTimeoutTimer = nil
        failAndReconnect("The Codex usage request timed out.")
    }
}

func log(_ details: String) {
    FileHandle.standardError.write(Data("Codex Bar: \(details)\n".utf8))
}
