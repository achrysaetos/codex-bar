import AppKit

/// One provider in the menu-bar image: a name and 5-hour countdown over a thick 5-hour bar and
/// a thin bar for the tightest longer window, each with its percentage beside it. A tick on the thin bar
/// marks an even pace: the share of that window still to come.
struct StatusCell: Equatable {
    let name: String
    let countdown: String?
    let fiveHourLeft: Int?
    let longTermLeft: Int?
    let longTermPace: Double?
    let isDimmed: Bool
}

@MainActor
enum StatusBarImage {
    private static let height: CGFloat = 22
    private static let gap: CGFloat = 9
    private static let minimumBarWidth: CGFloat = 34
    private static let nameFont = NSFont.systemFont(ofSize: 7, weight: .semibold)
    private static let countdownFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium)
    private static let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .medium)

    /// Drawn on demand, so label colors follow the menu bar's current appearance.
    static func image(for cells: [StatusCell]) -> NSImage {
        // Every provider shares one bar length, wide enough for the longest name and countdown.
        let barWidth = cells.map(headerWidth).reduce(minimumBarWidth, max)
        let cellWidth = barWidth + 3 + textWidth("100", percentFont)
        let count = CGFloat(cells.count)
        let size = NSSize(width: cellWidth * count + gap * max(0, count - 1), height: height)
        return NSImage(size: size, flipped: false) { _ in
            for (index, cell) in cells.enumerated() {
                draw(cell, at: CGFloat(index) * (cellWidth + gap), barWidth: barWidth)
            }
            return true
        }
    }

    private static func headerWidth(_ cell: StatusCell) -> CGFloat {
        textWidth(cell.name + " ", nameFont)
            + textWidth(cell.countdown ?? "", countdownFont)
    }

    private static func draw(_ cell: StatusCell, at x: CGFloat, barWidth: CGFloat) {
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        if cell.isDimmed { context?.setAlpha(0.45) }

        let label = NSColor.labelColor
        drawText(cell.name, nameFont, label.withAlphaComponent(0.65), x, 12)
        let countdownX = x + textWidth(cell.name + " ", nameFont)
        if let countdown = cell.countdown {
            drawText(countdown, countdownFont, label, countdownX, 11.5)
        }

        drawBar(x: x, y: 7.75, width: barWidth, height: 3, percent: cell.fiveHourLeft)
        drawBar(x: x, y: 2.25, width: barWidth, height: 2, percent: cell.longTermLeft)
        if let pace = cell.longTermPace {
            // It overhangs the thin bar so it stays visible over the fill; fill past it is spare quota.
            label.setFill()
            CGRect(x: x + (barWidth - 1) * pace, y: 0.75, width: 1, height: 5).fill()
        }
        // The number column sits right of the bars, clear of the header, so both numbers fit stacked.
        let numberX = x + barWidth + 3
        drawText(cell.fiveHourLeft.map(String.init) ?? "—", percentFont, label, numberX, 5)
        drawText(cell.longTermLeft.map(String.init) ?? "—", percentFont, label, numberX, -1)

        context?.restoreGState()
    }

    private static func drawBar(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, percent: Int?) {
        let radius = height / 2
        NSColor.labelColor.withAlphaComponent(0.15).setFill()
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius).fill()
        guard let percent else { return }
        fillColor(percent).setFill()
        let fill = max(height, width * CGFloat(percent) / 100)
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: fill, height: height), xRadius: radius, yRadius: radius).fill()
    }

    /// Normal fills stay soft so the solid text leads; warning colors stay full strength to stand out.
    private static func fillColor(_ percent: Int) -> NSColor {
        if percent < 15 { return .systemRed }
        if percent < 30 { return .systemYellow }
        return NSColor.labelColor.withAlphaComponent(0.6)
    }

    private static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func drawText(_ text: String, _ font: NSFont, _ color: NSColor, _ x: CGFloat, _ y: CGFloat) {
        (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: color])
    }
}
