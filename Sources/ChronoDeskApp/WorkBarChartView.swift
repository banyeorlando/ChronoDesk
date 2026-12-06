import AppKit
import ChronoDeskCore

@MainActor
final class WorkBarChartView: WorkDayChartView {
    var averageDuration: TimeInterval? {
        didSet { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private var plot: NSRect {
        NSRect(x: 46, y: 36, width: max(0, bounds.width - 64), height: max(0, bounds.height - 68))
    }

    override func dayFrame(at index: Int) -> NSRect {
        let slot = plot.width / CGFloat(stats.count)
        return NSRect(x: plot.minX + CGFloat(index) * slot, y: plot.minY, width: slot, height: plot.height)
    }
    override func dayIndex(at point: NSPoint) -> Int? {
        guard !stats.isEmpty, plot.width > 0, plot.contains(point) else { return nil }
        return min(stats.count - 1, Int((point.x - plot.minX) / plot.width * CGFloat(stats.count)))
    }
    override func accessibilityLabel() -> String? { "工时走势" }
    override func accessibilityValue() -> Any? {
        if stats.isEmpty { return "暂无可显示数据" }
        return averageDuration.map { "周期日均 \(DurationText.string($0))" }
    }

    private func drawLabel(_ text: String, at point: NSPoint, color: NSColor? = nil,
                           alignedRight: Bool = false, centered: Bool = false, background: Bool = false) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: color ?? AppPalette.muted,
        ]
        let string = text as NSString
        let size = string.size(withAttributes: attributes)
        let x = point.x - (alignedRight ? size.width : (centered ? size.width / 2 : 0))
        if background {
            AppPalette.content.setFill()
            NSBezierPath(roundedRect: NSRect(x: x - 3, y: point.y - 1, width: size.width + 6, height: size.height + 2),
                         xRadius: 3, yRadius: 3).fill()
        }
        string.draw(at: NSPoint(x: x, y: point.y), withAttributes: attributes)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !stats.isEmpty, plot.width > 0, plot.height > 0 else {
            drawLabel("暂无可显示数据", at: NSPoint(x: bounds.midX, y: bounds.midY), centered: true)
            return
        }
        let maximumHours = max((stats.map(\.workDuration).max() ?? 0) / 3600, (averageDuration ?? 0) / 3600, 8)
        let tickHours = max(1, ceil(maximumHours / 4))
        let maximum = tickHours * 4 * 3600
        let slot = plot.width / CGFloat(stats.count)
        let barWidth = min(34, slot * 0.62)

        if let day = stats.first(where: { $0.date == selectedDate }) {
            let date = day.date.suffix(5).replacingOccurrences(of: "-", with: "/")
            drawLabel("\(date) · \(dayValue(day))", at: NSPoint(x: plot.minX, y: 8), color: AppPalette.text)
        }
        for tick in 0...4 {
            let y = plot.maxY - CGFloat(tick) * plot.height / 4
            AppPalette.line.withAlphaComponent(tick == 0 ? 1 : 0.65).setStroke()
            let line = NSBezierPath()
            line.move(to: NSPoint(x: plot.minX, y: y))
            line.line(to: NSPoint(x: plot.maxX, y: y))
            line.stroke()
            drawLabel("\(Int(Double(tick) * tickHours))h", at: NSPoint(x: plot.minX - 8, y: y - 6), alignedRight: true)
        }

        for (index, day) in stats.enumerated() {
            let height = plot.height * CGFloat(day.workDuration / maximum)
            let rect = NSRect(
                x: plot.minX + CGFloat(index) * slot + (slot - barWidth) / 2,
                y: plot.maxY - height, width: barWidth, height: height
            )
            if day.date == selectedDate {
                AppPalette.selection.setFill()
                NSBezierPath(roundedRect: dayFrame(at: index), xRadius: 5, yRadius: 5).fill()
            }
            if height > 0 {
                AppPalette.accent.withAlphaComponent(day.date == selectedDate ? 1 : 0.6).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            }
        }

        let labelStep = max(1, Int(ceil(46 / slot)))
        for index in stats.indices where index % labelStep == 0 || index == stats.count - 1 {
            // Leave room for the final date when a regular tick would sit beside it.
            if index != stats.count - 1 && stats.count - 1 - index < labelStep { continue }
            let date = String(stats[index].date.suffix(5)).replacingOccurrences(of: "-", with: "/")
            drawLabel(date, at: NSPoint(x: plot.minX + (CGFloat(index) + 0.5) * slot, y: plot.maxY + 9), centered: true)
        }

        if let averageDuration, averageDuration > 0 {
            let y = plot.maxY - plot.height * CGFloat(averageDuration / maximum)
            let line = NSBezierPath()
            line.setLineDash([6, 4], count: 2, phase: 0)
            line.move(to: NSPoint(x: plot.minX, y: y))
            line.line(to: NSPoint(x: plot.maxX, y: y))
            AppPalette.muted.setStroke()
            line.lineWidth = 1
            line.stroke()
            drawLabel("日均 \(DurationText.string(averageDuration))", at: NSPoint(x: plot.maxX - 4, y: max(plot.minY, y - 16)),
                      alignedRight: true, background: true)
        }
    }
}
