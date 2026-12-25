import SwiftUI

/// Crisp vector citrus-slice icon for grapefruit CYP3A4-inhibition surfaces
/// (Quick Log toggle pill and Settings ▸ Your Body), replacing the placeholder
/// SF Symbol carrot. Renders with the current `foregroundStyle` so it matches
/// neighboring SF Symbols on iOS, macOS, and Android.
struct GrapefruitIcon: View {
    var body: some View {
        GrapefruitSliceShape()
            .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// Halved citrus cross-section: outer rind ring plus six evenly spaced radial
/// segment dividers meeting at a small center pith ring.
private nonisolated struct GrapefruitSliceShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outerRadius = max(0, side / 2 - 0.8)
        let innerRadius = outerRadius * 0.78
        let pithRadius = outerRadius * 0.16

        var path = Path()
        path.addEllipse(in: CGRect(
            x: center.x - outerRadius,
            y: center.y - outerRadius,
            width: outerRadius * 2,
            height: outerRadius * 2,
        ))
        path.addEllipse(in: CGRect(
            x: center.x - innerRadius,
            y: center.y - innerRadius,
            width: innerRadius * 2,
            height: innerRadius * 2,
        ))
        for index in 0 ..< 6 {
            let angle = (Double(index) / 6.0) * 2.0 * .pi - .pi / 2.0
            let dx = CGFloat(cos(angle))
            let dy = CGFloat(sin(angle))
            path.move(to: CGPoint(x: center.x + dx * pithRadius, y: center.y + dy * pithRadius))
            path.addLine(to: CGPoint(x: center.x + dx * innerRadius, y: center.y + dy * innerRadius))
        }
        return path
    }
}
