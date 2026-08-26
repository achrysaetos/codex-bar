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
    private let tokenUsageItem = UsageMenu.informationalItem()
    private let tokensUpdatedItem = UsageMenu.informationalItem()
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
        menu.addItem(tokenUsageItem)
        menu.addItem(tokensUpdatedItem)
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
        let todayTokens = tokenUsage?.totals.day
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
        tokenUsageItem.title = Self.usageSummaryTitle(
            tokenUsage: tokenUsage,
            isLoading: failureMessage == nil && (isRefreshing || snapshot == nil)
        )
        tokensUpdatedItem.title = Self.updatedTitle(
            tokenUsage: tokenUsage,
            formatter: resetTimeFormatter,
            accountDataIsStale: failureMessage != nil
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
            tokenUsage: tokenUsage,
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
        locale: Locale = .current,
        isLoading: Bool
    ) -> String {
        guard let tokenUsage else {
            return "Tokens: \(isLoading ? "Loading…" : "Unavailable")"
        }
        return "Tokens: \(compactTokenCount(tokenUsage.totals.day, locale: locale)) (d) · "
            + "\(compactTokenCount(tokenUsage.totals.week, locale: locale)) (w) · "
            + "\(compactTokenCount(tokenUsage.totals.month, locale: locale)) (m)"
    }

    static func updatedTitle(
        tokenUsage: TokenUsageSnapshot?,
        formatter: ResetTimeFormatter = ResetTimeFormatter(),
        accountDataIsStale: Bool
    ) -> String {
        let updatedTime = tokenUsage.map {
            formatter.timeString(epochSeconds: Int64($0.updatedAt.timeIntervalSince1970))
        } ?? "—"
        let isStale = accountDataIsStale && tokenUsage?.source == .account
        return "Updated at \(updatedTime)\(isStale ? " (stale)" : "")"
    }

    private static func compactTokenCount(_ tokens: Int64, locale: Locale) -> String {
        let divisor: Double
        let suffix: String
        switch tokens {
        case 1_000_000_000...:
            divisor = 1_000_000_000
            suffix = "B"
        case 1_000_000...:
            divisor = 1_000_000
            suffix = "M"
        case 1_000...:
            divisor = 1_000
            suffix = "K"
        default:
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .decimal
            return formatter.string(from: NSNumber(value: tokens)) ?? "\(tokens)"
        }
        let scaledTokens = Double(tokens) / divisor
        let roundedTokens = (scaledTokens * 10).rounded() / 10
        if roundedTokens >= 1_000, suffix == "K" {
            return String(format: "%.1fM", locale: locale, Double(tokens) / 1_000_000)
        }
        if roundedTokens >= 1_000, suffix == "M" {
            return String(format: "%.1fB", locale: locale, Double(tokens) / 1_000_000_000)
        }
        return String(format: "%.1f%@", locale: locale, scaledTokens, suffix)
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
        tokenUsage: TokenUsageSnapshot?,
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
        if let tokenUsage {
            let source = tokenUsage.source == .local ? "local" : "account"
            parts.append("\(tokenUsage.totals.day) \(source) tokens used today")
            parts.append("\(tokenUsage.totals.week) tokens used in the last 7 days")
            parts.append("\(tokenUsage.totals.month) tokens used in the last 30 days")
        } else if hasSnapshot {
            parts.append("today's token usage is unavailable")
        }
        if let lastUpdated = tokenUsage?.updatedAt {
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
