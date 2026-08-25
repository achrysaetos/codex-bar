import AppKit
import CodexBarCore

@MainActor
final class UsageMenu: NSObject {
    private let resetTimeFormatter = ResetTimeFormatter()
    private let refreshAction: @MainActor () -> Void
    private let quitAction: @MainActor () -> Void
    private let statusItem: NSStatusItem
    private let primaryUsageItem = UsageMenu.informationalItem()
    private let primaryResetItem = UsageMenu.informationalItem()
    private let secondaryUsageItem = UsageMenu.informationalItem()
    private let secondaryResetItem = UsageMenu.informationalItem()
    private let tokensTodayItem = UsageMenu.informationalItem()
    private let connectionStatusItem = UsageMenu.informationalItem()
    private let refreshItem: NSMenuItem

    init(
        refreshAction: @escaping @MainActor () -> Void,
        quitAction: @escaping @MainActor () -> Void
    ) {
        self.refreshAction = refreshAction
        self.quitAction = quitAction
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refreshItem = NSMenuItem(title: "Refresh Now", action: nil, keyEquivalent: "r")
        super.init()

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(primaryUsageItem)
        menu.addItem(primaryResetItem)
        menu.addItem(.separator())
        menu.addItem(secondaryUsageItem)
        menu.addItem(secondaryResetItem)
        menu.addItem(.separator())
        menu.addItem(tokensTodayItem)
        menu.addItem(connectionStatusItem)
        menu.addItem(.separator())

        refreshItem.action = #selector(refresh)
        refreshItem.target = self
        menu.addItem(refreshItem)

        let quitItem = NSMenuItem(
            title: "Quit Codex Bar",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    func render(
        snapshot: RateLimitSnapshot?,
        tokenUsage: TokenUsageSnapshot?,
        lastUpdated: Date?,
        failureMessage: String?,
        isRefreshing: Bool
    ) {
        let primary = snapshot?.primary
        let secondary = snapshot?.secondary
        let primaryRemaining = primary?.remainingPercent
        let secondaryRemaining = secondary?.remainingPercent
        let primaryResetCountdown = resetTimeFormatter.countdownString(
            resetEpochSeconds: primary?.resetsAt
        )
        let secondaryResetCountdown = resetTimeFormatter.countdownString(
            resetEpochSeconds: secondary?.resetsAt
        )
        let todayTokens = tokenUsage?.tokens
        let isStale = failureMessage != nil && (snapshot != nil || todayTokens != nil)

        statusItem.button?.title = Self.statusTitle(
            primaryRemaining: primaryRemaining,
            secondaryRemaining: secondaryRemaining,
            primaryResetCountdown: primaryResetCountdown,
            secondaryResetCountdown: secondaryResetCountdown,
            hasSnapshot: snapshot != nil,
            hasFailure: failureMessage != nil,
            isStale: isStale
        )
        primaryUsageItem.title = usageTitle(
            for: primary,
            fallbackName: "Primary",
            fallbackValue: snapshot == nil ? "Loading…" : "Unavailable"
        )
        primaryResetItem.title = "Resets: \(resetTimeFormatter.string(epochSeconds: primary?.resetsAt))"
        secondaryUsageItem.title = usageTitle(
            for: secondary,
            fallbackName: "Secondary",
            fallbackValue: snapshot == nil ? "Loading…" : "Unavailable"
        )
        secondaryResetItem.title = "Resets: \(resetTimeFormatter.string(epochSeconds: secondary?.resetsAt))"
        tokensTodayItem.title = Self.usageSummaryTitle(
            tokenUsage: tokenUsage,
            lastUpdated: lastUpdated,
            isLoading: failureMessage == nil && (isRefreshing || snapshot == nil),
            isStale: isStale
        )
        renderConnectionStatus(
            snapshot: snapshot,
            primaryRemaining: primaryRemaining,
            secondaryRemaining: secondaryRemaining,
            todayTokens: todayTokens,
            failureMessage: failureMessage,
            isRefreshing: isRefreshing
        )

        refreshItem.title = isRefreshing ? "Refreshing…" : "Refresh Now"
        refreshItem.isEnabled = !isRefreshing
        let accessibilityDescription = spokenStatus(
            primaryRemaining: primaryRemaining,
            secondaryRemaining: secondaryRemaining,
            primaryResetCountdown: primaryResetCountdown,
            secondaryResetCountdown: secondaryResetCountdown,
            todayTokens: todayTokens,
            lastUpdated: lastUpdated,
            hasSnapshot: snapshot != nil,
            failureMessage: failureMessage,
            isStale: isStale
        )
        statusItem.button?.setAccessibilityLabel(accessibilityDescription)
        statusItem.button?.toolTip = accessibilityDescription
    }

    static func statusTitle(
        primaryRemaining: Int?,
        secondaryRemaining: Int?,
        primaryResetCountdown: String?,
        secondaryResetCountdown: String?,
        hasSnapshot: Bool,
        hasFailure: Bool,
        isStale: Bool
    ) -> String {
        let staleSuffix = isStale ? " · stale" : ""
        let primaryStatus = statusSegment(
            remainingPercent: primaryRemaining,
            resetCountdown: primaryResetCountdown
        )
        let secondaryStatus = statusSegment(
            remainingPercent: secondaryRemaining,
            resetCountdown: secondaryResetCountdown
        )
        switch (primaryStatus, secondaryStatus) {
        case let (.some(primaryStatus), .some(secondaryStatus)):
            return "\(primaryStatus) · \(secondaryStatus)\(staleSuffix)"
        case let (.some(primaryStatus), nil):
            return "\(primaryStatus)\(staleSuffix)"
        case let (nil, .some(secondaryStatus)):
            return "\(secondaryStatus)\(staleSuffix)"
        case (nil, nil) where hasFailure:
            return "Codex unavailable"
        case (nil, nil) where hasSnapshot:
            return "Codex no quota"
        case (nil, nil):
            return "Codex …"
        }
    }

    private static func statusSegment(
        remainingPercent: Int?,
        resetCountdown: String?
    ) -> String? {
        guard let remainingPercent else { return nil }
        guard let resetCountdown else { return "\(remainingPercent)%" }
        return "\(remainingPercent)% (\(resetCountdown))"
    }

    private func usageTitle(
        for window: RateLimitWindow?,
        fallbackName: String,
        fallbackValue: String
    ) -> String {
        let name = window?.displayName(fallback: fallbackName) ?? fallbackName
        guard let remainingPercent = window?.remainingPercent else {
            return "\(name): \(fallbackValue)"
        }
        return "\(name): \(remainingPercent)% remaining"
    }

    static func usageSummaryTitle(
        tokenUsage: TokenUsageSnapshot?,
        lastUpdated: Date?,
        isLoading: Bool,
        isStale: Bool
    ) -> String {
        let tokenCount = tokenUsage.map {
            NumberFormatter.localizedString(from: NSNumber(value: $0.tokens), number: .decimal)
        } ?? (isLoading ? "Loading…" : "Unavailable")
        let sourceLabel = tokenUsage?.source == .local ? " (local)" : ""
        let updatedTime = lastUpdated.map {
            ResetTimeFormatter().timeString(epochSeconds: Int64($0.timeIntervalSince1970))
        } ?? "—"
        return "Tokens\(sourceLabel): \(tokenCount) · Updated at \(updatedTime)\(isStale ? " (stale)" : "")"
    }

    private func renderConnectionStatus(
        snapshot: RateLimitSnapshot?,
        primaryRemaining: Int?,
        secondaryRemaining: Int?,
        todayTokens: Int64?,
        failureMessage: String?,
        isRefreshing: Bool
    ) {
        if let failureMessage {
            connectionStatusItem.title = failureMessage
            connectionStatusItem.isHidden = false
        } else if isRefreshing {
            connectionStatusItem.title = snapshot == nil ? "Connecting to Codex…" : "Refreshing…"
            connectionStatusItem.isHidden = false
        } else if snapshot?.primary == nil && snapshot?.secondary == nil {
            connectionStatusItem.title = "No ChatGPT rate limits are available. Sign in with codex login or try again."
            connectionStatusItem.isHidden = false
        } else if primaryRemaining == nil || secondaryRemaining == nil {
            connectionStatusItem.title = "Some quota windows are unavailable."
            connectionStatusItem.isHidden = false
        } else if todayTokens == nil {
            connectionStatusItem.title = "Today's token usage is unavailable."
            connectionStatusItem.isHidden = false
        } else {
            connectionStatusItem.isHidden = true
        }
    }

    private func spokenStatus(
        primaryRemaining: Int?,
        secondaryRemaining: Int?,
        primaryResetCountdown: String?,
        secondaryResetCountdown: String?,
        todayTokens: Int64?,
        lastUpdated: Date?,
        hasSnapshot: Bool,
        failureMessage: String?,
        isStale: Bool
    ) -> String {
        var parts = ["Codex usage"]
        if let primaryRemaining {
            parts.append("\(primaryRemaining) percent remaining in the five-hour window")
            if let primaryResetCountdown {
                parts.append("five-hour window resets in \(primaryResetCountdown)")
            }
        }
        if let secondaryRemaining {
            parts.append("\(secondaryRemaining) percent remaining in the weekly window")
            if let secondaryResetCountdown {
                parts.append("weekly window resets in \(secondaryResetCountdown)")
            }
        }
        if let todayTokens {
            let formattedTokens = NumberFormatter.localizedString(
                from: NSNumber(value: todayTokens),
                number: .decimal
            )
            parts.append("\(formattedTokens) tokens used today")
        } else if hasSnapshot {
            parts.append("today's token usage is unavailable")
        }
        if let lastUpdated {
            let updatedTime = resetTimeFormatter.timeString(
                epochSeconds: Int64(lastUpdated.timeIntervalSince1970)
            )
            parts.append("updated at \(updatedTime)")
        }
        if primaryRemaining == nil, secondaryRemaining == nil {
            if let failureMessage {
                parts.append(failureMessage)
            } else {
                parts.append(hasSnapshot ? "no ChatGPT rate limits are available" : "loading")
            }
        } else {
            if primaryRemaining == nil || secondaryRemaining == nil {
                parts.append("some quota windows are unavailable")
            }
            if isStale {
                parts.append("data is stale")
            }
        }
        return parts.joined(separator: ", ")
    }

    private static func informationalItem() -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func refresh() {
        refreshAction()
    }

    @objc private func quit() {
        quitAction()
    }
}
