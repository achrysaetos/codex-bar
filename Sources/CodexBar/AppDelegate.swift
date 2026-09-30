import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let initializeRequestId = 0
    private static let reconnectDelays: [TimeInterval] = [2, 5, 15, 30, 60]
    private static let quotaReaders: [(Provider, @Sendable () async -> QuotaFetchResult)] = [
        (.claude, { await ClaudeQuota.fetch() }),
        (.openCodeGo, { await OpenCodeGoQuota.fetch() }),
    ]

    private var usageMenu: UsageMenu!
    private let ccusageReader = CCUsageReader()

    private var connection: AppServerConnection?
    private var connectionId = UUID()
    private var isInitialized = false
    private var nextRequestId = 1
    private var pendingRateLimitRequestId: Int?
    private var pendingTokenUsageRequestId: Int?
    private var snapshot: RateLimitSnapshot?
    private var accountTokenUsage: TokenUsageSnapshot?
    private var localTokenUsage: TokenUsageSnapshot?
    private var failureMessage: String?
    private var isRefreshing = false
    private var isLocalUsageRefreshing = false
    private var reconnectAttempt = 0
    private var providerStatuses: [Provider: ProviderStatus] = [:]
    private var refreshingProviders: Set<Provider> = []

    private var initializationTimeoutTimer: Timer?
    private var readTimeoutTimer: Timer?
    private var reconnectTimer: Timer?
    private var notificationRefreshTimer: Timer?
    private var pollTimer: Timer?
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
        pollTimer = Timer.scheduledTimer(
            timeInterval: 300,
            target: self,
            selector: #selector(pollUsage),
            userInfo: nil,
            repeats: true
        )
        countdownTimer = Timer.scheduledTimer(
            timeInterval: 60,
            target: self,
            selector: #selector(updateCountdown),
            userInfo: nil,
            repeats: true
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        invalidateTimers()
        ccusageReader.cancelAndWait()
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
            initializationTimeoutTimer = Timer.scheduledTimer(
                timeInterval: 10,
                target: self,
                selector: #selector(initializationTimedOut),
                userInfo: nil,
                repeats: false
            )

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
        readTimeoutTimer = Timer.scheduledTimer(
            timeInterval: 20,
            target: self,
            selector: #selector(usageReadTimedOut),
            userInfo: nil,
            repeats: false
        )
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
        notificationRefreshTimer = Timer.scheduledTimer(
            timeInterval: 1,
            target: self,
            selector: #selector(refreshAfterNotification),
            userInfo: nil,
            repeats: false
        )
    }

    private func requestLocalTokenUsage() {
        guard !isLocalUsageRefreshing else { return }
        isLocalUsageRefreshing = true
        render()
        ccusageReader.read { [weak self] result in
            guard let self else { return }
            isLocalUsageRefreshing = false
            switch result {
            case let .success(measurement):
                let now = Date()
                localTokenUsage = TokenUsageSnapshot(
                    totals: measurement.totals,
                    source: .local,
                    reportingDate: measurement.reportingDate,
                    updatedAt: now
                )
            case let .failure(error):
                log("Local token usage unavailable: \(error)")
            }
            render()
        }
    }

    private func requestProviderQuotas() {
        for (provider, fetch) in Self.quotaReaders where !refreshingProviders.contains(provider) {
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
        case .notConfigured:
            providerStatuses[provider] = nil
        case let .windows(windows):
            providerStatuses[provider] = ProviderStatus(provider: provider, windows: windows)
        case let .failure(message):
            log("\(provider.rawValue) usage unavailable: \(message)")
            var status = providerStatuses[provider] ?? ProviderStatus(provider: provider)
            status.failureMessage = message
            providerStatuses[provider] = status
        }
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

        reconnectTimer = Timer.scheduledTimer(
            timeInterval: delay,
            target: self,
            selector: #selector(reconnect),
            userInfo: nil,
            repeats: false
        )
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

    private func render() {
        let tokenUsage = TokenUsageSnapshot.preferred(
            local: localTokenUsage,
            account: accountTokenUsage
        )
        let codex = ProviderStatus(
            provider: .codex,
            windows: snapshot?.quotaWindows,
            failureMessage: failureMessage,
            isRefreshing: isRefreshing || isLocalUsageRefreshing
        )
        let others = Self.quotaReaders.compactMap { provider, _ in
            providerStatuses[provider].map { status in
                var status = status
                status.isRefreshing = refreshingProviders.contains(provider)
                return status
            }
        }
        usageMenu.render(
            providers: [codex] + others,
            tokenUsage: tokenUsage,
            isRefreshing: codex.isRefreshing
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
        pollTimer?.invalidate()
        countdownTimer?.invalidate()
    }

    private func log(_ details: String) {
        FileHandle.standardError.write(Data("Codex Bar: \(details)\n".utf8))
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

    @objc private func pollUsage() {
        requestUsage()
        requestLocalTokenUsage()
        requestProviderQuotas()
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
