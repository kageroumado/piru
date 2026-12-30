import UIKit

/// A substance's concentration curve for the report: the normalized PK
/// series, and the chart drawn from it with its hour grid and half-life label.
nonisolated enum PDFConcentrationChart {
    private typealias Layout = PDFReportStyle.Layout
    private typealias Fonts = PDFReportStyle.Fonts
    private typealias Colors = PDFReportStyle.Colors

    /// Pure PK curve sampling for a PDF chart: normalized `[0, 1]` values over
    /// `[0, totalMinutes]`, honoring extended-release ``DoseKinetics`` when
    /// provided and falling back to one-compartment default-ka otherwise.
    static func pkChartSeries(
        halfLifeMinutes: Double,
        kinetics: DoseKinetics? = nil,
        steps: Int = 200,
    ) -> (totalMinutes: Double, values: [Double])? {
        let resolved: DoseKinetics
        if let kinetics, kinetics.zeroOrder == nil {
            resolved = kinetics
        } else {
            let ke = PKModel.ke(fromHalfLifeMinutes: halfLifeMinutes)
            let ka = PKModel.defaultKa(ke: ke)
            resolved = .immediate(ke: ke, ka: ka)
        }
        let peakVal = resolved.peakConcentration
        guard peakVal > 0 else { return nil }
        let maxHorizon = max(50_000, resolved.tailMinutes(halfLives: 10))
        let totalMinutes = resolved.minutesUntilConcentration(0.05, maxMinutes: maxHorizon)
        guard totalMinutes > 0 else { return nil }
        var values: [Double] = []
        values.reserveCapacity(steps + 1)
        for i in 0 ... steps {
            let t = totalMinutes * Double(i) / Double(steps)
            values.append(min(1, max(0, resolved.concentration(at: t) / peakVal)))
        }
        return (totalMinutes, values)
    }

    static func draw(
        on cursor: inout PDFPage,
        substanceName: String,
        halfLifeMinutes: Double,
        kinetics: DoseKinetics? = nil,
    ) {
        let chartWidth = Layout.contentWidth
        let chartHeight: CGFloat = 80
        let totalHeight: CGFloat = chartHeight + 30 // title + chart + bottom margin
        cursor.ensureSpace(totalHeight)

        // Title
        let titleAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.text]
        substanceName.draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: titleAttr)

        // Half-life label
        let hlText = formatHalfLifeLabel(halfLifeMinutes)
        let hlAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]
        let hlSize = (hlText as NSString).size(withAttributes: hlAttr)
        hlText.draw(at: CGPoint(x: Layout.margin + chartWidth - hlSize.width, y: cursor.y + 2), withAttributes: hlAttr)
        cursor.y += 16

        let chartOriginX = Layout.margin
        let chartOriginY = cursor.y

        guard let series = pkChartSeries(halfLifeMinutes: halfLifeMinutes, kinetics: kinetics) else {
            cursor.y += chartHeight + 10
            return
        }
        let totalMinutes = series.totalMinutes

        // Grid background
        let gridRect = CGRect(x: chartOriginX, y: chartOriginY, width: chartWidth, height: chartHeight)
        Colors.zebraStripe.setFill()
        UIBezierPath(roundedRect: gridRect, cornerRadius: 3).fill()

        // Horizontal grid lines (25%, 50%, 75%, 100%)
        let gridPath = UIBezierPath()
        Colors.lightGray.setStroke()
        gridPath.lineWidth = 0.5
        for fraction in [0.25, 0.5, 0.75, 1.0] {
            let gy = chartOriginY + chartHeight - (CGFloat(fraction) * chartHeight)
            gridPath.move(to: CGPoint(x: chartOriginX, y: gy))
            gridPath.addLine(to: CGPoint(x: chartOriginX + chartWidth, y: gy))
        }
        gridPath.stroke()

        // Y-axis percentage labels
        let yLabelAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]
        for (fraction, label) in [(1.0, "100%"), (0.5, "50%")] as [(Double, String)] {
            let gy = chartOriginY + chartHeight - (CGFloat(fraction) * chartHeight)
            label.draw(at: CGPoint(x: chartOriginX + 2, y: gy), withAttributes: yLabelAttr)
        }

        // Vertical grid lines and hour labels
        let hourIntervalMinutes = bestHourInterval(totalMinutes: totalMinutes)
        var gridMinutes = hourIntervalMinutes
        while gridMinutes < totalMinutes {
            let gx = chartOriginX + CGFloat(gridMinutes / totalMinutes) * chartWidth
            let vLine = UIBezierPath()
            Colors.lightGray.setStroke()
            vLine.lineWidth = 0.5
            vLine.move(to: CGPoint(x: gx, y: chartOriginY))
            vLine.addLine(to: CGPoint(x: gx, y: chartOriginY + chartHeight))
            vLine.stroke()

            let hourLabel = formatTimeLabel(gridMinutes)
            let labelSize = (hourLabel as NSString).size(withAttributes: yLabelAttr)
            hourLabel.draw(
                at: CGPoint(x: gx - labelSize.width / 2, y: chartOriginY + chartHeight + 1),
                withAttributes: yLabelAttr,
            )
            gridMinutes += hourIntervalMinutes
        }

        // Draw PK curve
        let curvePath = UIBezierPath()
        let steps = max(1, series.values.count - 1)
        for (i, c) in series.values.enumerated() {
            let px = chartOriginX + CGFloat(Double(i) / Double(steps)) * chartWidth
            let py = chartOriginY + chartHeight - CGFloat(c) * chartHeight
            if i == 0 {
                curvePath.move(to: CGPoint(x: px, y: py))
            } else {
                curvePath.addLine(to: CGPoint(x: px, y: py))
            }
        }
        Colors.accent.setStroke()
        curvePath.lineWidth = 1.5
        curvePath.lineCapStyle = .round
        curvePath.lineJoinStyle = .round
        curvePath.stroke()

        // Filled area under curve
        let fillPath = UIBezierPath()
        fillPath.move(to: CGPoint(x: chartOriginX, y: chartOriginY + chartHeight))
        for (i, c) in series.values.enumerated() {
            let px = chartOriginX + CGFloat(Double(i) / Double(steps)) * chartWidth
            let py = chartOriginY + chartHeight - CGFloat(c) * chartHeight
            fillPath.addLine(to: CGPoint(x: px, y: py))
        }
        fillPath.addLine(to: CGPoint(x: chartOriginX + chartWidth, y: chartOriginY + chartHeight))
        fillPath.close()
        Colors.accentLight.setFill()
        fillPath.fill()

        // Border around chart
        let borderPath = UIBezierPath(roundedRect: gridRect, cornerRadius: 3)
        Colors.lightGray.setStroke()
        borderPath.lineWidth = 0.5
        borderPath.stroke()

        cursor.y += chartHeight + 18
    }

    /// Choose a sensible hour-grid interval based on the total time range.
    private static func bestHourInterval(totalMinutes: Double) -> Double {
        let totalHours = totalMinutes / 60
        if totalHours <= 6 { return 60 } // every 1h
        if totalHours <= 24 { return 120 } // every 2h
        if totalHours <= 48 { return 360 } // every 6h
        if totalHours <= 168 { return 1_440 } // every 24h
        return 2_880 // every 48h
    }

    /// Format a time in minutes as a concise label (e.g. "2h", "12h", "2d").
    private static func formatTimeLabel(_ minutes: Double) -> String {
        let hours = minutes / 60
        if hours < 24 {
            return hours.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(hours))h"
                : "\(oneDecimal(hours))h"
        }
        let days = hours / 24
        return days.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(days))d"
            : "\(oneDecimal(days))d"
    }

    /// Format half-life as a human-readable string.
    private static func formatHalfLifeLabel(_ minutes: Double) -> String {
        if minutes < 60 {
            return "t\u{00BD} = \(Int(minutes)) min"
        }
        let hours = minutes / 60
        if hours < 24 {
            return hours.truncatingRemainder(dividingBy: 1) == 0
                ? "t\u{00BD} = \(Int(hours))h"
                : "t\u{00BD} = \(oneDecimal(hours))h"
        }
        let days = hours / 24
        return days.truncatingRemainder(dividingBy: 1) == 0
            ? "t\u{00BD} = \(Int(days))d"
            : "t\u{00BD} = \(oneDecimal(days))d"
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(PDFReportStyle.locale))
    }
}
