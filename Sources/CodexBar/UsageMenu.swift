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
    private let lastUpdatedItem = UsageMenu.informationalItem()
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
        menu.addItem(.separator())
        menu.addItem(lastUpdatedItem)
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
        todayTokens: Int64?,
        lastUpdated: Date?,
        failureMessage: String?,
        isRefreshing: Bool
    ) {
        let primary = snapshot?.primary
        let secondary = snapshot?.secondary
        let primaryRemaining = primary?.remainingPercent
        let secondaryRemaining = secondary?.remainingPercent
        let isStale = failureMessage != nil && (snapshot != nil || todayTokens != nil)

        statusItem.button?.title = statusTitle(
            primaryRemaining: primaryRemaining,
            secondaryRemaining: secondaryRemaining,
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
        tokensTodayItem.title = tokensTodayTitle(
            todayTokens,
            isLoading: failureMessage == nil && (isRefreshing || snapshot == nil)
        )
        lastUpdatedItem.title = lastUpdatedTitle(lastUpdated, isStale: isStale)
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
            todayTokens: todayTokens,
            hasSnapshot: snapshot != nil,
            failureMessage: failureMessage,
            isStale: isStale
        )
        statusItem.button?.setAccessibilityLabel(accessibilityDescription)
        statusItem.button?.toolTip = accessibilityDescription
    }

    private func statusTitle(
        primaryRemaining: Int?,
        secondaryRemaining: Int?,
        hasSnapshot: Bool,
        hasFailure: Bool,
        isStale: Bool
    ) -> String {
        let staleSuffix = isStale ? " · stale" : ""
        switch (primaryRemaining, secondaryRemaining) {
        case let (.some(primaryPercent), .some(secondaryPercent)):
            return "5h \(primaryPercent)% · W \(secondaryPercent)%\(staleSuffix)"
        case let (.some(primaryPercent), nil):
            return "5h \(primaryPercent)%\(staleSuffix)"
        case let (nil, .some(secondaryPercent)):
            return "W \(secondaryPercent)%\(staleSuffix)"
        case (nil, nil) where hasFailure:
            return "Codex unavailable"
        case (nil, nil) where hasSnapshot:
            return "Codex no quota"
        case (nil, nil):
            return "Codex …"
        }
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

    private func lastUpdatedTitle(_ lastUpdated: Date?, isStale: Bool) -> String {
        guard let lastUpdated else { return "Last updated: Never" }
        let timestamp = resetTimeFormatter.string(
            epochSeconds: Int64(lastUpdated.timeIntervalSince1970)
        )
        return "Last updated: \(timestamp)\(isStale ? " (stale)" : "")"
    }

    private func tokensTodayTitle(_ todayTokens: Int64?, isLoading: Bool) -> String {
        guard let todayTokens else {
            return "Tokens today: \(isLoading ? "Loading…" : "Unavailable")"
        }
        let formattedTokens = NumberFormatter.localizedString(
            from: NSNumber(value: todayTokens),
            number: .decimal
        )
        return "Tokens today: \(formattedTokens)"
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
        todayTokens: Int64?,
        hasSnapshot: Bool,
        failureMessage: String?,
        isStale: Bool
    ) -> String {
        var parts = ["Codex usage"]
        if let primaryRemaining {
            parts.append("\(primaryRemaining) percent remaining in the five-hour window")
        }
        if let secondaryRemaining {
            parts.append("\(secondaryRemaining) percent remaining in the weekly window")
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
