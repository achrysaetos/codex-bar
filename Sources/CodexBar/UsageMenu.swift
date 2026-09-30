import AppKit

@MainActor
final class UsageMenu: NSObject {
    private let resetTimeFormatter = ResetTimeFormatter()
    private let refreshAction: @MainActor () -> Void
    private let quitAction: @MainActor () -> Void
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let refreshItem: NSMenuItem
    private let quitItem: NSMenuItem
    private var renderedSeparatorLayout: [Bool] = []

    init(
        refreshAction: @escaping @MainActor () -> Void,
        quitAction: @escaping @MainActor () -> Void
    ) {
        self.refreshAction = refreshAction
        self.quitAction = quitAction
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refreshItem = NSMenuItem(title: "Refresh Now", action: nil, keyEquivalent: "r")
        quitItem = NSMenuItem(title: "Quit Codex Bar", action: nil, keyEquivalent: "q")
        super.init()

        menu.autoenablesItems = false
        refreshItem.action = #selector(refresh)
        refreshItem.target = self
        quitItem.action = #selector(quit)
        quitItem.target = self
        statusItem.menu = menu
    }

    func render(
        providers: [ProviderStatus],
        tokenUsage: TokenUsageSnapshot?,
        isRefreshing: Bool
    ) {
        let now = Date()
        let providers = providers.map { $0.current(at: now) }
        statusItem.button?.title = Self.statusTitle(
            providers: providers,
            formatter: resetTimeFormatter,
            now: now
        )

        let entries: [String?] = providers.flatMap { status in
            sectionTitles(for: status, tokenUsage: tokenUsage).map(Optional.some) + [nil]
        }
        let separatorLayout = entries.map { $0 == nil }
        if separatorLayout == renderedSeparatorLayout {
            for (item, title) in zip(menu.items, entries) {
                if let title { item.title = title }
            }
        } else {
            menu.removeAllItems()
            for entry in entries {
                menu.addItem(entry.map(Self.informationalItem) ?? .separator())
            }
            menu.addItem(refreshItem)
            menu.addItem(quitItem)
            renderedSeparatorLayout = separatorLayout
        }
        refreshItem.title = Self.refreshTitle(
            tokenUsage: tokenUsage,
            formatter: resetTimeFormatter,
            accountDataIsStale: providers.first { $0.provider == .codex }?.failureMessage != nil,
            isRefreshing: isRefreshing
        )
        refreshItem.isEnabled = !isRefreshing

        let accessibilityDescription = Self.spokenStatus(
            providers: providers,
            tokenUsage: tokenUsage,
            formatter: resetTimeFormatter,
            now: now
        )
        statusItem.button?.setAccessibilityLabel(accessibilityDescription)
        statusItem.button?.toolTip = accessibilityDescription
    }

    static func statusTitle(
        providers: [ProviderStatus],
        formatter: ResetTimeFormatter,
        now: Date
    ) -> String {
        func segment(_ window: QuotaWindow) -> String? {
            guard let remainingPercent = window.remainingPercent else { return nil }
            guard let countdown = formatter.countdownString(resetsAt: window.resetsAt, now: now) else {
                return "\(remainingPercent)%"
            }
            return "\(remainingPercent)% (\(countdown))"
        }

        let providers = providers.map { $0.current(at: now) }
        let segments: [String]
        if providers.count == 1 {
            segments = (providers[0].windows ?? []).compactMap(segment)
        } else {
            segments = providers.compactMap { status in
                let tightest = status.windows?
                    .filter { $0.remainingPercent != nil }
                    .min { $0.remainingPercent! < $1.remainingPercent! }
                if let tightest = tightest.flatMap(segment) {
                    return "\(status.provider.shortName) \(tightest)"
                }
                return status.windows == nil && status.failureMessage != nil
                    ? "\(status.provider.shortName) unavailable"
                    : nil
            }
        }

        guard segments.isEmpty else {
            let isStale = providers.contains { $0.isStale }
            return segments.joined(separator: " · ") + (isStale ? " · stale" : "")
        }
        let codex = providers.first { $0.provider == .codex }
        if codex?.failureMessage != nil { return "Codex unavailable" }
        if codex?.windows != nil { return "Codex no quota" }
        return "Codex …"
    }

    private func sectionTitles(
        for status: ProviderStatus,
        tokenUsage: TokenUsageSnapshot?
    ) -> [String] {
        var titles = [status.provider.rawValue]
        if let windows = status.windows {
            titles += windows.map(windowTitle)
        } else {
            titles.append(status.failureMessage == nil ? "Loading…" : "Unavailable")
        }
        if status.provider == .codex {
            titles.append(Self.usageSummaryTitle(
                tokenUsage: tokenUsage,
                isLoading: status.failureMessage == nil && (status.isRefreshing || status.windows == nil)
            ))
        }
        if let statusLine = Self.statusLine(for: status, tokenUsage: tokenUsage) {
            titles.append(statusLine)
        }
        return titles
    }

    private func windowTitle(_ window: QuotaWindow) -> String {
        guard let remainingPercent = window.remainingPercent else {
            return "\(window.name): Unavailable"
        }
        guard let resetsAt = window.resetsAt else {
            return "\(window.name): \(remainingPercent)% remaining"
        }
        let reset = resetTimeFormatter.string(resetsAt)
        return "\(window.name): \(remainingPercent)% remaining · resets \(reset)"
    }

    private static func statusLine(
        for status: ProviderStatus,
        tokenUsage: TokenUsageSnapshot?
    ) -> String? {
        if let failureMessage = status.failureMessage { return failureMessage }
        if status.isRefreshing {
            return status.windows == nil ? "Connecting to \(status.provider.rawValue)…" : "Refreshing…"
        }
        guard status.provider == .codex, let windows = status.windows else { return nil }
        if windows.isEmpty {
            return "No ChatGPT rate limits are available. Sign in with codex login or try again."
        }
        if windows.count < 2 || windows.contains(where: { $0.remainingPercent == nil }) {
            return "Some quota windows are unavailable."
        }
        if tokenUsage == nil { return "Today's token usage is unavailable." }
        return nil
    }

    static func usageSummaryTitle(
        tokenUsage: TokenUsageSnapshot?,
        locale: Locale = .current,
        isLoading: Bool
    ) -> String {
        guard let tokenUsage else {
            return "Tokens: \(isLoading ? "Loading…" : "Unavailable")"
        }
        return "Tokens: \(compactTokenCount(tokenUsage.totals.day, locale: locale)) (1d) · "
            + "\(compactTokenCount(tokenUsage.totals.week, locale: locale)) (7d) · "
            + "\(compactTokenCount(tokenUsage.totals.month, locale: locale)) (30d)"
    }

    static func refreshTitle(
        tokenUsage: TokenUsageSnapshot?,
        formatter: ResetTimeFormatter = ResetTimeFormatter(),
        accountDataIsStale: Bool,
        isRefreshing: Bool
    ) -> String {
        if isRefreshing { return "Refreshing…" }
        let updatedTime = tokenUsage.map {
            formatter.timeString($0.updatedAt)
        } ?? "—"
        let isStale = accountDataIsStale && tokenUsage?.source == .account
        return "Refresh Now (updated at \(updatedTime)\(isStale ? ", stale" : ""))"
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

    private static func spokenStatus(
        providers: [ProviderStatus],
        tokenUsage: TokenUsageSnapshot?,
        formatter: ResetTimeFormatter,
        now: Date
    ) -> String {
        var parts = ["Codex Bar usage"]
        for status in providers {
            let name = status.provider.rawValue
            for window in status.windows ?? [] {
                guard let remainingPercent = window.remainingPercent else { continue }
                var part = "\(name) \(remainingPercent) percent remaining in the \(window.name) window"
                if let countdown = formatter.countdownString(resetsAt: window.resetsAt, now: now) {
                    part += ", resets in \(countdown)"
                }
                parts.append(part)
            }
            if status.provider == .codex, let tokenUsage {
                let source = tokenUsage.source == .local ? "local" : "account"
                parts.append("\(tokenUsage.totals.day) \(source) Codex tokens used today")
                parts.append("\(tokenUsage.totals.week) tokens used in the last 7 days")
                parts.append("\(tokenUsage.totals.month) tokens used in the last 30 days")
            }
            if let failureMessage = status.failureMessage {
                parts.append(status.isStale ? "\(name) data is stale. \(failureMessage)" : failureMessage)
            } else if status.windows == nil {
                parts.append("\(name) loading")
            }
        }
        if let lastUpdated = tokenUsage?.updatedAt {
            parts.append("updated at \(formatter.timeString(lastUpdated))")
        }
        return parts.joined(separator: ", ")
    }

    private static func informationalItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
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
