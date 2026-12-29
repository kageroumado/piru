import SwiftUI

/// The shapes the pictures are made of. Those with no position are drawn around
/// the origin and placed with ``turned(_:at:)``.
nonisolated extension Path {
    static func circle(x: CGFloat, y: CGFloat, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    static func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius, style: .continuous)
    }

    static func line(from start: CGPoint, to end: CGPoint) -> Path {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
    }

    /// Turned clockwise about the origin, then moved to `point`.
    func turned(_ degrees: Double, at point: CGPoint) -> Path {
        applying(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .applying(CGAffineTransform(translationX: point.x, y: point.y))
    }

    /// Half a capsule, standing on the origin with its round end up.
    static func capsuleEnd(width: CGFloat, length: CGFloat) -> Path {
        let half = width / 2
        let bend = half * 0.5523
        return Path { path in
            path.move(to: CGPoint(x: -half, y: 0))
            path.addLine(to: CGPoint(x: -half, y: half - length))
            path.addCurve(
                to: CGPoint(x: 0, y: -length),
                control1: CGPoint(x: -half, y: half - length - bend), control2: CGPoint(x: -bend, y: -length),
            )
            path.addCurve(
                to: CGPoint(x: half, y: half - length),
                control1: CGPoint(x: bend, y: -length), control2: CGPoint(x: half, y: half - length - bend),
            )
            path.addLine(to: CGPoint(x: half, y: 0))
            path.closeSubpath()
        }
    }

    static func softgel(width: CGFloat, height: CGFloat) -> Path {
        let w = width / 2, h = height / 2
        return Path { path in
            path.move(to: CGPoint(x: -w, y: 0))
            path.addCurve(to: CGPoint(x: 0, y: -h), control1: CGPoint(x: -w, y: -h * 0.8), control2: CGPoint(x: -w * 0.6, y: -h))
            path.addCurve(to: CGPoint(x: w, y: 0), control1: CGPoint(x: w * 0.6, y: -h), control2: CGPoint(x: w, y: -h * 0.8))
            path.addCurve(to: CGPoint(x: 0, y: h), control1: CGPoint(x: w, y: h * 0.8), control2: CGPoint(x: w * 0.6, y: h))
            path.addCurve(to: CGPoint(x: -w, y: 0), control1: CGPoint(x: -w * 0.6, y: h), control2: CGPoint(x: -w, y: h * 0.8))
            path.closeSubpath()
        }
    }

    /// A cup's body: a flat rim narrowing to a rounded foot.
    static func bowl(top: CGFloat, bottom: CGFloat, topHalf: CGFloat, bottomHalf: CGFloat, x: CGFloat) -> Path {
        let depth = bottom - top
        return Path { path in
            path.move(to: CGPoint(x: x - topHalf, y: top))
            path.addLine(to: CGPoint(x: x + topHalf, y: top))
            path.addCurve(
                to: CGPoint(x: x + bottomHalf * 0.6, y: bottom),
                control1: CGPoint(x: x + topHalf, y: top + depth * 0.62), control2: CGPoint(x: x + bottomHalf * 1.3, y: bottom),
            )
            path.addLine(to: CGPoint(x: x - bottomHalf * 0.6, y: bottom))
            path.addCurve(
                to: CGPoint(x: x - topHalf, y: top),
                control1: CGPoint(x: x - bottomHalf * 1.3, y: bottom), control2: CGPoint(x: x - topHalf, y: top + depth * 0.62),
            )
            path.closeSubpath()
        }
    }

    /// A stemmed glass's bowl.
    static func goblet(top: CGFloat, bottom: CGFloat, half: CGFloat, x: CGFloat) -> Path {
        let depth = bottom - top
        return Path { path in
            path.move(to: CGPoint(x: x - half * 0.86, y: top))
            path.addLine(to: CGPoint(x: x + half * 0.86, y: top))
            path.addCurve(
                to: CGPoint(x: x, y: bottom),
                control1: CGPoint(x: x + half * 1.22, y: top + depth * 0.6), control2: CGPoint(x: x + half * 0.72, y: bottom),
            )
            path.addCurve(
                to: CGPoint(x: x - half * 0.86, y: top),
                control1: CGPoint(x: x - half * 0.72, y: bottom), control2: CGPoint(x: x - half * 1.22, y: top + depth * 0.6),
            )
            path.closeSubpath()
        }
    }

    /// A straight neck widening into a rounded base.
    static func flask(top: CGFloat, bottom: CGFloat, neck: CGFloat, base: CGFloat, x: CGFloat) -> Path {
        let depth = bottom - top
        let corner = min(8, depth * 0.4)
        return Path { path in
            path.move(to: CGPoint(x: x - neck, y: top))
            path.addLine(to: CGPoint(x: x + neck, y: top))
            path.addLine(to: CGPoint(x: x + neck, y: top + depth * 0.36))
            path.addCurve(
                to: CGPoint(x: x + base, y: bottom - corner),
                control1: CGPoint(x: x + neck, y: top + depth * 0.56), control2: CGPoint(x: x + base, y: top + depth * 0.62),
            )
            path.addQuadCurve(to: CGPoint(x: x + base - corner, y: bottom), control: CGPoint(x: x + base, y: bottom))
            path.addLine(to: CGPoint(x: x - base + corner, y: bottom))
            path.addQuadCurve(to: CGPoint(x: x - base, y: bottom - corner), control: CGPoint(x: x - base, y: bottom))
            path.addCurve(
                to: CGPoint(x: x - neck, y: top + depth * 0.36),
                control1: CGPoint(x: x - base, y: top + depth * 0.62), control2: CGPoint(x: x - neck, y: top + depth * 0.56),
            )
            path.closeSubpath()
        }
    }

    static func steam(x: CGFloat, top: CGFloat, bottom: CGFloat) -> Path {
        let middle = (top + bottom) / 2
        return Path { path in
            path.move(to: CGPoint(x: x, y: bottom))
            path.addQuadCurve(to: CGPoint(x: x, y: middle), control: CGPoint(x: x - 7, y: (bottom + middle) / 2))
            path.addQuadCurve(to: CGPoint(x: x, y: top), control: CGPoint(x: x + 7, y: (top + middle) / 2))
        }
    }

    /// A pointed leaf growing up from the origin.
    static func leaf(length: CGFloat, width: CGFloat) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addCurve(to: CGPoint(x: 0, y: -length), control1: CGPoint(x: -width * 0.72, y: -length * 0.3), control2: CGPoint(x: -width * 0.5, y: -length * 0.75))
            path.addCurve(to: .zero, control1: CGPoint(x: width * 0.5, y: -length * 0.75), control2: CGPoint(x: width * 0.72, y: -length * 0.3))
            path.closeSubpath()
        }
    }

    static func leafVein(length: CGFloat) -> Path {
        line(from: CGPoint(x: 0, y: -length * 0.12), to: CGPoint(x: 0, y: -length))
    }

    /// Seven leaves fanned from the origin, the outer ones shorter.
    static func fan(length: CGFloat, width: CGFloat) -> Path {
        Path { path in
            for (angle, scale) in [(-100.0, 0.5), (100, 0.5), (-66, 0.78), (66, 0.78), (-33, 0.94), (33, 0.94), (0, 1)] {
                path.addPath(leaf(length: length * scale, width: width * scale).turned(angle, at: .zero))
            }
        }
    }

    /// A mushroom's cap: a dome with a soft underside.
    static func dome(x: CGFloat, top: CGFloat, bottom: CGFloat, half: CGFloat) -> Path {
        let depth = bottom - top
        return Path { path in
            path.move(to: CGPoint(x: x - half, y: bottom - depth * 0.18))
            path.addCurve(to: CGPoint(x: x, y: top), control1: CGPoint(x: x - half, y: top + depth * 0.25), control2: CGPoint(x: x - half * 0.6, y: top))
            path.addCurve(to: CGPoint(x: x + half, y: bottom - depth * 0.18), control1: CGPoint(x: x + half * 0.6, y: top), control2: CGPoint(x: x + half, y: top + depth * 0.25))
            path.addQuadCurve(to: CGPoint(x: x + half * 0.8, y: bottom), control: CGPoint(x: x + half, y: bottom))
            path.addQuadCurve(to: CGPoint(x: x - half * 0.8, y: bottom), control: CGPoint(x: x, y: bottom - depth * 0.16))
            path.addQuadCurve(to: CGPoint(x: x - half, y: bottom - depth * 0.18), control: CGPoint(x: x - half, y: bottom))
            path.closeSubpath()
        }
    }

    /// A puff with a flat underside, centered on `x`, `y`.
    static func cloud(x: CGFloat, y: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: x - 14, y: y + 11))
            path.addCurve(to: CGPoint(x: x - 11, y: y - 4), control1: CGPoint(x: x - 24, y: y + 11), control2: CGPoint(x: x - 22, y: y - 5))
            path.addCurve(to: CGPoint(x: x + 9, y: y - 6), control1: CGPoint(x: x - 9, y: y - 19), control2: CGPoint(x: x + 8, y: y - 19))
            path.addCurve(to: CGPoint(x: x + 13, y: y + 11), control1: CGPoint(x: x + 22, y: y - 8), control2: CGPoint(x: x + 24, y: y + 11))
            path.closeSubpath()
        }
    }

    /// A rolled cone lying along x around the origin: a narrow mouth on the
    /// left, a wide end twisted shut on the right.
    static func cone(length: CGFloat, mouth: CGFloat, tip: CGFloat) -> Path {
        let half = length / 2
        return Path { path in
            path.move(to: CGPoint(x: -half, y: -mouth / 2))
            path.addLine(to: CGPoint(x: half - 14, y: -tip / 2))
            path.addQuadCurve(to: CGPoint(x: half - 5, y: -2), control: CGPoint(x: half - 7, y: -tip / 2))
            path.addLine(to: CGPoint(x: half + 3, y: -3.4))
            path.addLine(to: CGPoint(x: half + 3, y: 3.4))
            path.addLine(to: CGPoint(x: half - 5, y: 2))
            path.addQuadCurve(to: CGPoint(x: half - 14, y: tip / 2), control: CGPoint(x: half - 7, y: tip / 2))
            path.addLine(to: CGPoint(x: -half, y: mouth / 2))
            path.closeSubpath()
        }
    }

    static func arrowhead(x: CGFloat, y: CGFloat, half: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: x - half, y: y - half))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + half, y: y - half))
        }
    }

    static let hose = Path { path in
        path.move(to: CGPoint(x: 47, y: 45))
        path.addCurve(to: CGPoint(x: 78, y: 56), control1: CGPoint(x: 58, y: 36), control2: CGPoint(x: 78, y: 38))
        path.addCurve(to: CGPoint(x: 71, y: 80), control1: CGPoint(x: 78, y: 68), control2: CGPoint(x: 78, y: 78))
    }

    static let bell = Path { path in
        path.move(to: CGPoint(x: 24, y: 70))
        path.addCurve(to: CGPoint(x: 31, y: 44), control1: CGPoint(x: 30, y: 63), control2: CGPoint(x: 31, y: 56))
        path.addCurve(to: CGPoint(x: 50, y: 20), control1: CGPoint(x: 31, y: 29), control2: CGPoint(x: 39, y: 20))
        path.addCurve(to: CGPoint(x: 69, y: 44), control1: CGPoint(x: 61, y: 20), control2: CGPoint(x: 69, y: 29))
        path.addCurve(to: CGPoint(x: 76, y: 70), control1: CGPoint(x: 69, y: 56), control2: CGPoint(x: 70, y: 63))
        path.addQuadCurve(to: CGPoint(x: 73, y: 75), control: CGPoint(x: 78, y: 75))
        path.addLine(to: CGPoint(x: 27, y: 75))
        path.addQuadCurve(to: CGPoint(x: 24, y: 70), control: CGPoint(x: 22, y: 75))
        path.closeSubpath()
    }
}
