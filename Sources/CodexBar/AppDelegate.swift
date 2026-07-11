import AppKit
import CodexBarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let initializeRequestId = 0
    private static let reconnectDelays: [TimeInterval] = [2, 5, 15, 30, 60]

    private var usageMenu: UsageMenu!

    private var connection: AppServerConnection?
    private var connectionId = UUID()
    private var isInitialized = false
    private var nextRequestId = 1
    private var pendingRateLimitRequestId: Int?
    private var snapshot: RateLimitSnapshot?
    private var lastUpdated: Date?
    private var failureMessage: String?
    private var isRefreshing = false
    private var reconnectAttempt = 0

    private var initializationTimeoutTimer: Timer?
    private var readTimeoutTimer: Timer?
    private var reconnectTimer: Timer?
    private var notificationRefreshTimer: Timer?
    private var pollTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        usageMenu = UsageMenu(
            refreshAction: { [weak self] in self?.refreshNow() },
            quitAction: { NSApplication.shared.terminate(nil) }
        )
        render()
        startConnection()
        pollTimer = Timer.scheduledTimer(
            timeInterval: 300,
            target: self,
            selector: #selector(pollRateLimits),
            userInfo: nil,
            repeats: true
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        invalidateTimers()
        connection?.stopAndWait()
    }

    private func startConnection() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        initializationTimeoutTimer?.invalidate()
        readTimeoutTimer?.invalidate()
        notificationRefreshTimer?.invalidate()
        pendingRateLimitRequestId = nil
        isInitialized = false
        isRefreshing = snapshot != nil
        failureMessage = snapshot == nil ? nil : "Reconnecting to Codex…"
        render()

        connection?.stop()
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
            requestRateLimits()

        case let .rateLimitsResponse(id, newSnapshot):
            guard id == pendingRateLimitRequestId else { return }
            readTimeoutTimer?.invalidate()
            readTimeoutTimer = nil
            pendingRateLimitRequestId = nil
            snapshot = newSnapshot
            lastUpdated = Date()
            failureMessage = nil
            isRefreshing = false
            reconnectAttempt = 0
            render()

        case let .rateLimitsUpdated(update):
            guard update.limitId == nil || update.limitId == "codex" else { return }
            snapshot = snapshot?.merging(update) ?? update
            lastUpdated = Date()
            failureMessage = nil
            render()
            scheduleNotificationRefresh()

        case let .error(id, message):
            if id == Self.initializeRequestId {
                failAndReconnect("Codex rejected initialization: \(String(message.prefix(160)))")
                return
            }
            if id == pendingRateLimitRequestId {
                readTimeoutTimer?.invalidate()
                readTimeoutTimer = nil
                pendingRateLimitRequestId = nil
                isRefreshing = false
            }
            failureMessage = "Codex could not read usage: \(String(message.prefix(160)))"
            render()

        case .response, .ignored:
            break
        }
    }

    private func requestRateLimits() {
        guard isInitialized, pendingRateLimitRequestId == nil else { return }

        let requestId = nextRequestId
        nextRequestId += 1
        pendingRateLimitRequestId = requestId
        isRefreshing = true
        failureMessage = nil
        render()
        connection?.readRateLimits(id: requestId)

        readTimeoutTimer?.invalidate()
        readTimeoutTimer = Timer.scheduledTimer(
            timeInterval: 20,
            target: self,
            selector: #selector(rateLimitReadTimedOut),
            userInfo: nil,
            repeats: false
        )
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

    private func failAndReconnect(_ message: String) {
        guard reconnectTimer == nil else { return }

        initializationTimeoutTimer?.invalidate()
        readTimeoutTimer?.invalidate()
        notificationRefreshTimer?.invalidate()
        pendingRateLimitRequestId = nil
        isInitialized = false
        isRefreshing = false
        connection?.stop()

        let delayIndex = min(reconnectAttempt, Self.reconnectDelays.count - 1)
        let delay = Self.reconnectDelays[delayIndex]
        reconnectAttempt += 1
        failureMessage = "\(message) Reconnecting in \(Int(delay)) seconds."
        render()

        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(
            timeInterval: delay,
            target: self,
            selector: #selector(reconnect),
            userInfo: nil,
            repeats: false
        )
    }

    private func render() {
        usageMenu.render(
            snapshot: snapshot,
            lastUpdated: lastUpdated,
            failureMessage: failureMessage,
            isRefreshing: isRefreshing
        )
    }

    private func invalidateTimers() {
        initializationTimeoutTimer?.invalidate()
        readTimeoutTimer?.invalidate()
        reconnectTimer?.invalidate()
        notificationRefreshTimer?.invalidate()
        pollTimer?.invalidate()
    }

    private func log(_ details: String) {
        FileHandle.standardError.write(Data("Codex Bar: \(details)\n".utf8))
    }

    private func refreshNow() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        if isInitialized {
            requestRateLimits()
        } else {
            startConnection()
        }
    }

    @objc private func pollRateLimits() {
        requestRateLimits()
    }

    @objc private func refreshAfterNotification() {
        notificationRefreshTimer = nil
        requestRateLimits()
    }

    @objc private func reconnect() {
        reconnectTimer = nil
        startConnection()
    }

    @objc private func initializationTimedOut() {
        initializationTimeoutTimer = nil
        failAndReconnect("The Codex app-server did not initialize in time.")
    }

    @objc private func rateLimitReadTimedOut() {
        readTimeoutTimer = nil
        failAndReconnect("The Codex usage request timed out.")
    }
}
