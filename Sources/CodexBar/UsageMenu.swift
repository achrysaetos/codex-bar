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
        hiddenInMenuBar: [String],
        isRefreshing: Bool
    ) {
        let now = Date()
        let providers = providers.map { $0.current(at: now) }
        let codexTokenUsage = providers.first { $0.provider == .codex }?.tokenUsage
        let menuBar = menuBarProviders(providers, hiding: hiddenInMenuBar)
        let title = Self.statusTitle(providers: menuBar, formatter: resetTimeFormatter, now: now)
        let cells = Self.statusCells(providers: menuBar, formatter: resetTimeFormatter, now: now)
        // The text title stays as the accessibility title and is shown until any provider has quota to draw.
        statusItem.button?.image = cells.isEmpty ? nil : StatusBarImage.image(for: cells)
        statusItem.button?.title = cells.isEmpty ? title : ""
        statusItem.button?.setAccessibilityTitle(title)

        let entries: [String?] = providers.flatMap { status in
            Self.sectionTitles(for: status, formatter: resetTimeFormatter, now: now).map(Optional.some) + [nil]
        }
        let separatorLayout = entries.map { $0 == nil }
        if separatorLayout != renderedSeparatorLayout {
            menu.removeAllItems()
            for entry in entries {
                menu.addItem(entry == nil ? .separator() : Self.informationalItem())
            }
            menu.addItem(refreshItem)
            menu.addItem(quitItem)
            renderedSeparatorLayout = separatorLayout
        }
        let paragraphStyle = Self.columnStyle(for: entries.compactMap { $0 })
        for (item, title) in zip(menu.items, entries) {
            guard let title else { continue }
            item.title = title
            item.attributedTitle = title.contains("\t")
                ? NSAttributedString(string: title, attributes: [
                    .font: Self.menuFont,
                    .paragraphStyle: paragraphStyle,
                ])
                : nil
        }
        refreshItem.title = Self.refreshTitle(
            tokenUsage: codexTokenUsage,
            formatter: resetTimeFormatter,
            accountDataIsStale: providers.first { $0.provider == .codex }?.failureMessage != nil,
            isRefreshing: isRefreshing
        )
        refreshItem.isEnabled = !isRefreshing

        let accessibilityDescription = Self.spokenStatus(
            providers: providers,
            updatedAt: codexTokenUsage?.updatedAt,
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
        // Every reader lists the 5-hour window first, so its reset is the countdown shown.
        func segment(_ windows: [QuotaWindow]) -> String? {
            guard let fiveHour = windows.first, windows.contains(where: { $0.remainingPercent != nil }) else {
                return nil
            }
            let percentages = windows.map { $0.remainingPercent.map(String.init) ?? "—" }.joined(separator: "·") + "%"
            let units = fiveHour.kind.countdownUnits
            let countdown = formatter.countdownString(resetsAt: fiveHour.resetsAt, units: units, now: now)
            let star = hasSpareQuota(windows, now: now) ? "*" : ""
            return (countdown.map { "\(percentages) (\($0))" } ?? percentages) + star
        }

        let providers = providers.map { $0.current(at: now) }
        let showsNames = providers.count > 1
        let segments = providers.compactMap { status -> String? in
            if let quota = status.windows.flatMap(segment) {
                return showsNames ? "\(status.provider.shortName) \(quota)" : quota
            }
            return showsNames && status.windows == nil && status.failureMessage != nil
                ? "\(status.provider.shortName) unavailable"
                : nil
        }

        guard segments.isEmpty else {
            let isStale = providers.contains { $0.isStale(at: now) }
            return segments.joined(separator: " | ") + (isStale ? " | stale" : "")
        }
        let codex = providers.first { $0.provider == .codex }
        if codex?.failureMessage != nil { return "Codex unavailable" }
        if codex?.windows != nil { return "Codex no quota" }
        return "Codex …"
    }

    /// One cell per provider with quota or a failure; providers still loading are left out.
    static func statusCells(
        providers: [ProviderStatus],
        formatter: ResetTimeFormatter,
        now: Date
    ) -> [StatusCell] {
        providers.map { $0.current(at: now) }.compactMap { status in
            let windows = status.windows ?? []
            guard !windows.isEmpty || status.failureMessage != nil else { return nil }
            // A plan can have no 5-hour window, so the thick bar stays empty rather than showing a longer one.
            // The thin bar shows the tightest longer window.
            let fiveHour = windows.first { $0.kind.isShortTerm }
            let longTerm = windows.filter { !$0.kind.isShortTerm && $0.remainingPercent != nil }
                .min { $0.remainingPercent ?? 0 < $1.remainingPercent ?? 0 }
            return StatusCell(
                name: status.provider.shortName.uppercased(),
                countdown: (fiveHour ?? longTerm).flatMap {
                    formatter.countdownString(resetsAt: $0.resetsAt, units: $0.kind.countdownUnits, now: now)
                },
                fiveHourLeft: fiveHour?.remainingPercent,
                longTermLeft: longTerm?.remainingPercent,
                longTermPace: longTerm.flatMap { window in
                    guard let resetsAt = window.resetsAt, let length = window.kind.length else { return nil }
                    return min(1, max(0, resetsAt.timeIntervalSince(now) / length))
                },
                isDimmed: status.windows == nil || status.isStale(at: now)
            )
        }
    }

    // More than 30% of a weekly or monthly window's quota per remaining whole day is more than you'd likely use.
    // Under a day before the reset, anything left would otherwise go unused.
    private static func hasSpareQuota(_ windows: [QuotaWindow], now: Date) -> Bool {
        windows.contains { window in
            guard
                window.kind == .weekly || window.kind == .monthly,
                let left = window.remainingPercent, left > 0,
                let resetsAt = window.resetsAt
            else { return false }
            let days = Int(resetsAt.timeIntervalSince(now) / 86_400)
            return days == 0 || Double(left) / Double(days) > 30
        }
    }

    /// Rows are tab-separated columns: provider (first row only), label, value, countdown.
    /// A row without tabs is a failure note.
    static func sectionTitles(
        for status: ProviderStatus,
        formatter: ResetTimeFormatter,
        now: Date,
        locale: Locale = .current
    ) -> [String] {
        let status = status.current(at: now)
        var rows: [[String]]
        if let windows = status.windows {
            rows = windows.map { window in
                let units = window.kind.countdownUnits
                return [
                    window.kind.name,
                    window.remainingPercent.map { "\($0)% left" } ?? "Unavailable",
                    formatter.countdownString(resetsAt: window.resetsAt, units: units, now: now) ?? "",
                ]
            }
        } else {
            rows = [[status.failureMessage == nil ? "Loading…" : "Unavailable"]]
        }
        rows.append([tokenSummary(
            tokenUsage: status.tokenUsage,
            locale: locale,
            isLoading: status.failureMessage == nil && (status.isRefreshing || status.windows == nil)
        )])

        var titles = rows.enumerated().map { index, row in
            let cells = [index == 0 ? status.provider.rawValue : ""] + row
            return Array(cells.reversed().drop { $0.isEmpty }.reversed()).joined(separator: "\t")
        }
        if let note = status.failureMessage ?? noQuotaNote(for: status) {
            titles.append(note)
        }
        return titles
    }

    private static func noQuotaNote(for status: ProviderStatus) -> String? {
        guard status.provider == .codex, status.windows?.isEmpty == true else { return nil }
        return "No ChatGPT rate limits are available. Sign in with codex login or try again."
    }

    static func tokenSummary(
        tokenUsage: TokenUsageSnapshot?,
        locale: Locale = .current,
        isLoading: Bool
    ) -> String {
        guard let tokenUsage else { return isLoading ? "Loading…" : "Unavailable" }
        return "\(compactTokenCount(tokenUsage.totals.day, locale: locale)) (1d) · "
            + "\(compactTokenCount(tokenUsage.totals.week, locale: locale)) (7d) · "
            + "\(compactTokenCount(tokenUsage.totals.month, locale: locale)) (30d)"
    }

    private static let menuFont = NSFont.menuFont(ofSize: 0)

    /// Places a tab stop after the widest cell of each column so every provider's rows line up.
    /// A row's last cell is skipped: nothing follows it, so a long token summary can't push the countdowns right.
    private static func columnStyle(for titles: [String]) -> NSParagraphStyle {
        var columnWidths: [CGFloat] = []
        for title in titles where title.contains("\t") {
            for (column, cell) in title.components(separatedBy: "\t").dropLast().enumerated() {
                let width = (cell as NSString).size(withAttributes: [.font: menuFont]).width
                if column == columnWidths.count {
                    columnWidths.append(width)
                } else {
                    columnWidths[column] = max(columnWidths[column], width)
                }
            }
        }
        var location: CGFloat = 0
        let style = NSMutableParagraphStyle()
        style.tabStops = columnWidths.map { width in
            location += width + 16
            return NSTextTab(textAlignment: .left, location: location)
        }
        return style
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
        updatedAt: Date?,
        formatter: ResetTimeFormatter,
        now: Date
    ) -> String {
        var parts = ["Codex Bar usage"]
        for status in providers {
            let name = status.provider.rawValue
            for window in status.windows ?? [] {
                guard let remainingPercent = window.remainingPercent else { continue }
                var part = "\(name) \(remainingPercent) percent remaining in the \(window.kind.name) window"
                let units = window.kind.countdownUnits
                if let countdown = formatter.countdownString(resetsAt: window.resetsAt, units: units, now: now) {
                    part += ", resets in \(countdown)"
                }
                parts.append(part)
            }
            if let tokenUsage = status.tokenUsage {
                let source = tokenUsage.source == .local ? "local" : "account"
                parts.append("\(tokenUsage.totals.day) \(source) \(name) tokens used today")
                parts.append("\(tokenUsage.totals.week) in the last 7 days")
                parts.append("\(tokenUsage.totals.month) in the last 30 days")
            }
            if let failureMessage = status.failureMessage {
                parts.append(status.isStale(at: now) ? "\(name) data is stale. \(failureMessage)" : failureMessage)
            } else if status.windows == nil {
                parts.append("\(name) loading")
            }
        }
        if let updatedAt {
            parts.append("updated at \(formatter.timeString(updatedAt))")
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
