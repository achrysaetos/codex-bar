import AppKit

/// One provider in the menu-bar image: a name and 5-hour countdown over a thick 5-hour bar,
/// a thin bar for the tightest longer window, and the 5-hour percentage beside them.
struct StatusCell: Equatable {
    let name: String
    let countdown: String?
    let fiveHourLeft: Int?
    let longTermLeft: Int?
    let hasSpareWeeklyQuota: Bool
    let isDimmed: Bool
}

@MainActor
enum StatusBarImage {
    private static let height: CGFloat = 22
    private static let gap: CGFloat = 9
    private static let minimumBarWidth: CGFloat = 34
    private static let nameFont = NSFont.systemFont(ofSize: 8, weight: .semibold)
    private static let countdownFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium)
    private static let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .medium)

    /// Drawn on demand, so label colors follow the menu bar's current appearance.
    static func image(for cells: [StatusCell]) -> NSImage {
        let widths = cells.map(cellWidth)
        let size = NSSize(width: widths.reduce(0, +) + gap * CGFloat(max(0, cells.count - 1)), height: height)
        return NSImage(size: size, flipped: false) { _ in
            var x: CGFloat = 0
            for (cell, width) in zip(cells, widths) {
                draw(cell, at: x)
                x += width + gap
            }
            return true
        }
    }

    private static func cellWidth(_ cell: StatusCell) -> CGFloat {
        barWidth(cell) + 3 + textWidth("100", percentFont)
    }

    private static func barWidth(_ cell: StatusCell) -> CGFloat {
        max(minimumBarWidth, headerWidth(cell))
    }

    private static func headerWidth(_ cell: StatusCell) -> CGFloat {
        textWidth(cell.name + " ", nameFont)
            + textWidth(cell.countdown ?? "", countdownFont)
            + (cell.hasSpareWeeklyQuota ? 7 : 0)
    }

    private static func draw(_ cell: StatusCell, at x: CGFloat) {
        let context = NSGraphicsContext.current?.cgContext
        context?.saveGState()
        if cell.isDimmed { context?.setAlpha(0.45) }

        let label = NSColor.labelColor
        drawText(cell.name, nameFont, label.withAlphaComponent(0.65), x, 12)
        let countdownX = x + textWidth(cell.name + " ", nameFont)
        if let countdown = cell.countdown {
            drawText(countdown, countdownFont, label, countdownX, 11.5)
        }
        if cell.hasSpareWeeklyQuota {
            drawText("•", countdownFont, label, countdownX + textWidth(cell.countdown ?? "", countdownFont) + 1.5, 11.5)
        }

        let width = barWidth(cell)
        drawBar(x: x, y: 5, width: width, height: 5, percent: cell.fiveHourLeft)
        drawBar(x: x, y: 1.5, width: width, height: 2, percent: cell.longTermLeft)
        drawText(cell.fiveHourLeft.map(String.init) ?? "—", percentFont, label, x + width + 3, 1.5)

        context?.restoreGState()
    }

    private static func drawBar(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, percent: Int?) {
        let radius = height / 2
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius).fill()
        guard let percent else { return }
        fillColor(percent).setFill()
        let fill = max(height, width * CGFloat(percent) / 100)
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: fill, height: height), xRadius: radius, yRadius: radius).fill()
    }

    private static func fillColor(_ percent: Int) -> NSColor {
        if percent < 15 { return .systemRed }
        if percent < 30 { return .systemYellow }
        return .labelColor
    }

    private static func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func drawText(_ text: String, _ font: NSFont, _ color: NSColor, _ x: CGFloat, _ y: CGFloat) {
        (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: color])
    }
}
