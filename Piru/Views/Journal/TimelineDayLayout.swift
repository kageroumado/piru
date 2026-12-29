import SwiftUI

/// One day slice of the continuous strip, all in points. Within the slice —
/// as across the whole strip — larger y = earlier. `mapHeight` is the slice's
/// share of the global time map; `totalHeight` can exceed it when displaced
/// cards spill past the mapped span.
nonisolated struct TimelineDayLayout: Identifiable, Equatable, Codable, Sendable {
    let date: Date
    let isToday: Bool
    let style: Style
    /// The strip's newest slice: carries the axis arrowhead, the top fade,
    /// and (usually) the "Now" line.
    let showsLiveEdge: Bool
    /// Height of the empty run at the slice's top standing in for skipped
    /// whole days (``TimelineTimeMap/breakHeight``), or 0 when the strip
    /// continues straight from the newer slice.
    let breakAbove: CGFloat
    /// The next older slice starts after a break: the axis fades out toward
    /// this slice's bottom edge.
    let fadesAxisBelow: Bool
    let cardGroups: [CardGroup]
    let envelopes: [SessionEnvelope]
    let series: [CurveSeries]
    let doseDots: [DoseDot]
    let connectors: [Connector]
    let noteMarks: [NoteMark]
    /// Phase boundaries of the one dose that has the slice to itself, in the
    /// lane beside its curve. Empty whenever more than one dose is running:
    /// two curves make a lone glyph ambiguous about which drug it belongs to.
    let milestones: [Milestone]
    /// The plain word for what the one running dose is doing at `now`, for
    /// the gutter under the "Now" tag. `nil` on every slice but the one
    /// holding Now, and whenever the milestones are empty for the same reason.
    let wordState: WordState?
    /// Heart rate across the slice as (y, 0…1) points, y ascending. Empty
    /// unless the health overlay is on and the slice holds enough samples to
    /// read as a line.
    let heartRate: [CurvePoint]
    let hourTicks: [HourTick]
    /// Where the axis breaks, one mark per stretch of empty time drawn shorter
    /// than the uniform scale (``TimelineTimeMap/compressedRuns``).
    var compressionMarks: [CGFloat] = []
    let nowY: CGFloat?
    let mapHeight: CGFloat
    let totalHeight: CGFloat

    var id: Date {
        date
    }

    /// The display options the slice was laid out for.
    struct Style: Equatable, Codable {
        /// Off: no strip, ruler or curves — the bubbles stack as a list.
        let showsAxis: Bool
        let bubbleStyle: TimelineBubbleStyle
        /// Body-load mode: half-life PK decay instead of effect curves, and
        /// elimination percentages on the bubbles.
        let pkMode: Bool
    }

    static let cardSpacing: CGFloat = 4
    static let groupGap: CGFloat = 14
    static let envelopePad: CGFloat = 6
    static let envelopeFooterHeight: CGFloat = 22
    /// Base vertical resolution at zoom 1 — uniform across the whole strip.
    static let basePointsPerMinute: CGFloat = 1.4

    struct CardGroup: Identifiable, Equatable, Codable {
        /// ``DoseEntry/id`` of the group's first dose. Never a `PersistentIdentifier`:
        /// one decoded from the launch cache and a live one for the same row
        /// compare equal but hash differently, and SwiftUI's `ForEach` trapped on
        /// exactly that the first time a cached strip was rebuilt after a log.
        let id: UUID
        /// Newest first — matching the axis direction.
        let items: [CardItem]
        let representativeTime: Date
        /// Where ``representativeTime`` falls on the axis — the time capsule
        /// sits here, beside the dose dot, however far the card stack below is
        /// pushed down by the groups above it.
        var timeY: CGFloat = 0
        let sessionID: UUID?
        /// Each bubble's height, per the bubble style.
        let cardHeight: CGFloat
        /// Resolved top of the card stack (after collision push-down).
        var topY: CGFloat = 0
        var inSession = false
        /// Trailing (oldest) items the strip does not draw: their session
        /// envelope ran past the slice's mapped span, and they stand behind
        /// its "+n more" footer instead. Always 0 outside an envelope.
        var hiddenItemCount = 0
        /// `false` when the group's time capsule has no room in the gutter:
        /// it would overprint the "Now" tag, or sit too far from its dose once
        /// stacked under the capsules above it (``TimelineGutterLabels``).
        var showsTimeLabel = true
        /// Where the time capsule's center sits: ``timeY``, or a few points
        /// below it when the capsule is stacked under a newer one or the Now tag.
        var labelY: CGFloat = 0

        var height: CGFloat {
            CGFloat(items.count) * cardHeight
                + CGFloat(items.count - 1) * TimelineDayLayout.cardSpacing
        }

        /// The items the strip draws as bubbles.
        var visibleItems: ArraySlice<CardItem> {
            items.dropLast(hiddenItemCount)
        }

        /// The session this group's bubbles open, when the bubble is the
        /// only door to it: a session with a single dose in this slice draws
        /// no envelope, and the session's notes, check-ins and splitting
        /// would otherwise be unreachable from the strip. Inside an
        /// envelope the bubble opens its dose and the envelope the session.
        var sessionOpenedByBubble: UUID? {
            inSession ? nil : sessionID
        }

        var bottomY: CGFloat {
            topY + height
        }
    }

    /// One dose as the strip draws it — plain values, no `@Model` reference,
    /// so a whole layout can be encoded to the launch cache and decoded off
    /// the main actor.
    struct CardItem: Identifiable, Equatable, Codable, Sendable {
        /// ``DoseEntry/id`` — the row identity and what a tap pushes. Never
        /// a `PersistentIdentifier` (see ``CardGroup/id``).
        let id: UUID
        let timestamp: Date
        let endTime: Date?
        let amount: Double
        let unit: String
        /// Whether the dose has no amount — the bubble prints `?` for it.
        let isUnknownDose: Bool
        /// The level an unknown amount was given in words, printed in place of `?`.
        let relativeAmount: RelativeAmount?
        /// Whether the amount is an estimate, and how far off it may be — the
        /// bubble prints `~10` or `10 ± 1` for it.
        let isApproximate: Bool
        let amountDeviation: Double?
        let route: RouteOfAdministration
        /// The dose's title, resolved once here (a derive layer) through the shared
        /// ``DoseTitle/resolve(for:)`` — so the bubble shows the brand ("Medikinet")
        /// the entry was logged under, matching the session/journal rows, not the
        /// bare canonical substance.
        let displayName: String
        /// The logged substance name — what Substance Info opens.
        let substance: String
        let color: Color
        let remainingFraction: Double?
        /// The dose's acute-effect state while its effects are still running
        /// at build time — the bubble's phase progress reads from it. `nil`
        /// for ended doses and doses without duration data.
        let state: ActiveSubstanceState?
        /// Combination product name carried by the dose, if any.
        let combinationName: String?
        /// Brand/product name carried by the dose, if any.
        let productName: String?
        /// Individual ingredient bubbles folded inside this collapsed compound
        /// row. Empty for standalone doses.
        let compoundIngredients: [CardItem]

        var isCompound: Bool {
            !compoundIngredients.isEmpty
        }

        /// Number of underlying logged doses this bubble stands for.
        var doseCount: Int {
            isCompound ? compoundIngredients.count : 1
        }

        init(entry: DoseEntry, displayName: String, color: Color, remainingFraction: Double?, state: ActiveSubstanceState?) {
            id = entry.id
            timestamp = entry.timestamp
            endTime = entry.endTime
            amount = entry.amount
            unit = entry.unit
            isUnknownDose = entry.isUnknownDose
            relativeAmount = entry.relativeAmount
            isApproximate = entry.isApproximate
            amountDeviation = entry.amountDeviation
            route = entry.route
            self.displayName = displayName
            substance = entry.substance
            self.color = color
            self.remainingFraction = remainingFraction
            self.state = state
            combinationName = entry.combinationName
            productName = entry.productName
            compoundIngredients = []
        }

        /// Builds a single collapsible compound bubble standing in for
        /// `ingredients` logged together at `timestamp`.
        init(compoundID: UUID, name: String, timestamp: Date, ingredients: [CardItem]) {
            id = compoundID
            self.timestamp = timestamp
            endTime = nil
            amount = 0
            unit = ""
            isUnknownDose = false
            relativeAmount = nil
            isApproximate = false
            amountDeviation = nil
            route = ingredients.first?.route ?? .oral
            displayName = name
            substance = name
            color = ingredients.first?.color ?? .accentColor
            remainingFraction = nil
            state = nil
            combinationName = name
            productName = nil
            compoundIngredients = ingredients
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case timestamp
            case endTime
            case amount
            case unit
            case isUnknownDose
            case relativeAmount
            case isApproximate
            case amountDeviation
            case route
            case displayName
            case substance
            case color
            case remainingFraction
            case state
            case combinationName
            case productName
            case compoundIngredients
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            timestamp = try c.decode(Date.self, forKey: .timestamp)
            endTime = try c.decodeIfPresent(Date.self, forKey: .endTime)
            amount = try c.decode(Double.self, forKey: .amount)
            unit = try c.decode(String.self, forKey: .unit)
            isUnknownDose = try c.decodeIfPresent(Bool.self, forKey: .isUnknownDose) ?? false
            relativeAmount = try c.decodeIfPresent(RelativeAmount.self, forKey: .relativeAmount)
            isApproximate = try c.decodeIfPresent(Bool.self, forKey: .isApproximate) ?? false
            amountDeviation = try c.decodeIfPresent(Double.self, forKey: .amountDeviation)
            route = try c.decode(RouteOfAdministration.self, forKey: .route)
            displayName = try c.decode(String.self, forKey: .displayName)
            substance = try c.decode(String.self, forKey: .substance)
            color = try c.decode(P3Color.self, forKey: .color).color
            remainingFraction = try c.decodeIfPresent(Double.self, forKey: .remainingFraction)
            state = try c.decodeIfPresent(ActiveSubstanceState.self, forKey: .state)
            combinationName = try c.decodeIfPresent(String.self, forKey: .combinationName)
            productName = try c.decodeIfPresent(String.self, forKey: .productName)
            compoundIngredients = try c.decodeIfPresent([CardItem].self, forKey: .compoundIngredients) ?? []
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(timestamp, forKey: .timestamp)
            try c.encodeIfPresent(endTime, forKey: .endTime)
            try c.encode(amount, forKey: .amount)
            try c.encode(unit, forKey: .unit)
            try c.encode(isUnknownDose, forKey: .isUnknownDose)
            try c.encodeIfPresent(relativeAmount, forKey: .relativeAmount)
            try c.encode(isApproximate, forKey: .isApproximate)
            try c.encodeIfPresent(amountDeviation, forKey: .amountDeviation)
            try c.encode(route, forKey: .route)
            try c.encode(displayName, forKey: .displayName)
            try c.encode(substance, forKey: .substance)
            try c.encode(color.cacheTint(), forKey: .color)
            try c.encodeIfPresent(remainingFraction, forKey: .remainingFraction)
            try c.encodeIfPresent(state, forKey: .state)
            try c.encodeIfPresent(combinationName, forKey: .combinationName)
            try c.encodeIfPresent(productName, forKey: .productName)
            if !compoundIngredients.isEmpty {
                try c.encode(compoundIngredients, forKey: .compoundIngredients)
            }
        }
    }

    struct SessionEnvelope: Identifiable, Equatable, Codable {
        let id: UUID
        let yStart: CGFloat
        let yEnd: CGFloat
        /// Doses of the run drawn as a "+n more" footer instead of bubbles,
        /// because the bubbles would have run past the slice.
        let hiddenDoseCount: Int
    }

    /// One substance's effect curve as (y, 0…1) points, y ascending (newest
    /// first): the doses' strength on their substance's ladder in effect mode,
    /// the substance's all-time peak concentration in body-load mode. Each point carries the phase of the newest dose
    /// covering it, which the stroke draws as a color shift along the line;
    /// body-load curves model no phases and carry `nil`.
    struct CurveSeries: Equatable, Codable {
        let color: Color
        let points: [CurvePoint]
        /// The substance has no dose ladder, so the curve sits at a fixed
        /// neutral height rather than a read strength, and strokes dotted.
        let isUnscaled: Bool
        /// The substance's display name, written at the curve's peak under
        /// Differentiate Without Color so the curve is named by more than its hue.
        let label: String
        /// The curve's value a minute before the slice's bottom, in the older
        /// slice below it. `nil` when unknown.
        let valueBelow: Double?

        init(color: Color, points: [CurvePoint], isUnscaled: Bool = false, label: String = "", valueBelow: Double? = nil) {
            self.color = color
            self.points = points
            self.isUnscaled = isUnscaled
            self.label = label
            self.valueBelow = valueBelow
        }

        /// Where ``label`` is written: the highest crest of the curve in this
        /// slice, so a curve running across a day boundary, drawn in both
        /// slices and cut there, is named once rather than half on each side
        /// of the day line.
        ///
        /// The cut point is drawn by both slices, and the newer one owns it:
        /// there it is the bottom point, a crest when the curve falls away
        /// from it on both sides (``valueBelow`` is the older side). The older
        /// slice's top point, and any plateau running level into it, is never
        /// a crest, since the curve goes on above it. `nil` when the slice
        /// holds no crest of the curve.
        var labelPeak: CurvePoint? {
            guard points.count > 1 else { return nil }
            let last = points.count - 1
            // The run of points level with a cut at the top, which the newer
            // slice labels.
            var topRun = 0
            if points[0].v > 0 {
                while topRun <= last, points[topRun].v == points[0].v {
                    topRun += 1
                }
            }
            var peak: CurvePoint?
            for i in topRun ..< points.count {
                let point = points[i]
                guard point.v > 0, i == 0 || point.v >= points[i - 1].v else { continue }
                let older = i < last ? points[i + 1].v : valueBelow
                guard let older, point.v >= older else { continue }
                if point.v > peak?.v ?? 0 {
                    peak = point
                }
            }
            return peak
        }

        private enum CodingKeys: String, CodingKey { case color, points, isUnscaled, label, valueBelow }

        /// Points travel as one flat number array — `y` to a tenth of a point,
        /// `v` to four places, the phase as its case index (−1 for none) — a
        /// fifth of the keyed form's bytes: the curves are most of the strip's
        /// launch cache, and the layout does not resolve finer than that.
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            color = try c.decode(P3Color.self, forKey: .color).color
            let flat = try c.decode([Double].self, forKey: .points)
            var decoded: [CurvePoint] = []
            decoded.reserveCapacity(flat.count / 3)
            var i = 0
            while i + 2 < flat.count {
                let phaseIndex = Int(flat[i + 2])
                let phase = TimelineCurvePhase.allCases.indices.contains(phaseIndex) ? TimelineCurvePhase.allCases[phaseIndex] : nil
                decoded.append(CurvePoint(y: flat[i], v: flat[i + 1], phase: phase))
                i += 3
            }
            points = decoded
            isUnscaled = try c.decodeIfPresent(Bool.self, forKey: .isUnscaled) ?? false
            label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
            valueBelow = try c.decodeIfPresent(Double.self, forKey: .valueBelow)
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(color.cacheTint(), forKey: .color)
            var flat: [Double] = []
            flat.reserveCapacity(points.count * 3)
            for point in points {
                flat.append((Double(point.y) * 10).rounded() / 10)
                flat.append((point.v * 10_000).rounded() / 10_000)
                flat.append(Double(point.phase.flatMap { TimelineCurvePhase.allCases.firstIndex(of: $0) } ?? -1))
            }
            try c.encode(flat, forKey: .points)
            if isUnscaled { try c.encode(true, forKey: .isUnscaled) }
            if !label.isEmpty { try c.encode(label, forKey: .label) }
            if let valueBelow { try c.encode((valueBelow * 10_000).rounded() / 10_000, forKey: .valueBelow) }
        }
    }

    struct CurvePoint: Equatable, Codable {
        let y: CGFloat
        let v: Double
        var phase: TimelineCurvePhase?
    }

    struct DoseDot: Identifiable, Equatable, Codable {
        /// ``DoseEntry/id`` of the dose the dot marks.
        let id: UUID
        let y: CGFloat
        let color: Color
        /// Upper (later) end of a consumption window along the axis, or `nil`
        /// for a point-in-time dose. Smaller than `y` because larger `y` is earlier.
        let endY: CGFloat?

        init(id: UUID, y: CGFloat, color: Color, endY: CGFloat? = nil) {
            self.id = id
            self.y = y
            self.color = color
            self.endY = endY
        }

        private enum CodingKeys: String, CodingKey { case id, y, color, endY }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            y = try c.decode(CGFloat.self, forKey: .y)
            color = try c.decode(P3Color.self, forKey: .color).color
            endY = try c.decodeIfPresent(CGFloat.self, forKey: .endY)
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(y, forKey: .y)
            try c.encode(color.cacheTint(), forKey: .color)
            try c.encodeIfPresent(endY, forKey: .endY)
        }
    }

    /// A thin line from a dose's true position on the time axis to the
    /// vertical center of its card — the card can sit away from its moment
    /// when several land in one stretch, and with many entries in one hour
    /// the connectors are what say which dot belongs to which card.
    struct Connector: Equatable, Codable {
        let fromY: CGFloat
        let toY: CGFloat
        let color: Color

        init(fromY: CGFloat, toY: CGFloat, color: Color) {
            self.fromY = fromY
            self.toY = toY
            self.color = color
        }

        private enum CodingKeys: String, CodingKey { case fromY, toY, color }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            fromY = try c.decode(CGFloat.self, forKey: .fromY)
            toY = try c.decode(CGFloat.self, forKey: .toY)
            color = try c.decode(P3Color.self, forKey: .color).color
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(fromY, forKey: .fromY)
            try c.encode(toY, forKey: .toY)
            try c.encode(color.cacheTint(), forKey: .color)
        }
    }

    /// One session note at its own moment on the axis. It lives in the lane
    /// between the curves and the bubble column, never in the gutter, so it
    /// can't collide with a dose capsule.
    struct NoteMark: Identifiable, Equatable, Codable {
        let id: UUID
        let sessionID: UUID
        let kind: SessionNote.Kind
        let timestamp: Date
        /// First line of the note's text, empty when the note carries only
        /// structure (a rating, a mood).
        let text: String
        let y: CGFloat
        /// How much of the curve lane is taken by the widest curve at this y,
        /// `0…1`. The view turns it into the room left for the note's text.
        let curveFraction: Double
        /// A dose time capsule or the "Now" tag shares this note's height, so
        /// it starts further into the lane than an hour pill would need.
        let besideCapsule: Bool
    }

    struct HourTick: Identifiable, Equatable, Codable {
        /// The hour the tick marks; one tick per hour, so it is the identity.
        let id: Date
        let y: CGFloat
        /// The hour as the locale writes it on its own (``TimelineHourMark``),
        /// or `nil` when the gridline stands alone — its label would collide
        /// with the day tag, a dose capsule, the "Now" tag, or a neighboring
        /// hour label.
        let label: String?
    }

    /// Vertical adjustments applied to a day slice when one or more collapsed
    /// compound bubbles are expanded inline on the strip.
    struct ExpansionLayout: Equatable {
        struct Bounds: Equatable {
            let yStart: CGFloat
            let yEnd: CGFloat
        }

        let groupOffsets: [UUID: CGFloat]
        let groupExtras: [UUID: CGFloat]
        let envelopeBounds: [UUID: Bounds]
        let totalExtraHeight: CGFloat
        let deepestExpandedBottom: CGFloat

        static let none = ExpansionLayout(
            groupOffsets: [:],
            groupExtras: [:],
            envelopeBounds: [:],
            totalExtraHeight: 0,
            deepestExpandedBottom: 0,
        )

        /// Expanded slice height needed so every shifted bubble and envelope fits
        /// inside the bottom of the slice without overlapping the next day.
        func expandedTotalHeight(base: CGFloat, bottomMargin: CGFloat = 12) -> CGFloat {
            guard totalExtraHeight > 0 else { return base }
            return max(base, deepestExpandedBottom + bottomMargin)
        }
    }

    /// Computes vertical shifts for groups and session envelopes in `band`
    /// when `expandedIDs` contains one or more compound bubbles, keeping every
    /// expanded ingredient clear of neighboring bubbles and envelopes.
    func expansionLayout(
        expandedIDs: Set<UUID>,
        childCardHeight: CGFloat,
        inBand band: Range<CGFloat>? = nil,
    ) -> ExpansionLayout {
        guard !expandedIDs.isEmpty else { return .none }
        let orderedGroups = cardGroups.sorted { $0.topY < $1.topY }
        let inScope: [CardGroup] = if let band {
            orderedGroups.filter { $0.bottomY >= band.lowerBound && $0.topY < band.upperBound }
        } else {
            orderedGroups
        }
        guard !inScope.isEmpty else { return .none }

        var groupOffsets: [UUID: CGFloat] = [:]
        var groupExtras: [UUID: CGFloat] = [:]
        var extraByGroup: [(group: CardGroup, extra: CGFloat)] = []
        var cumulative: CGFloat = 0

        for group in inScope {
            groupOffsets[group.id] = cumulative
            let extra = group.visibleItems.reduce(CGFloat(0)) { sum, item in
                guard item.isCompound, expandedIDs.contains(item.id) else { return sum }
                return sum + CGFloat(item.compoundIngredients.count) * (childCardHeight + Self.cardSpacing)
            }
            if extra > 0 {
                groupExtras[group.id] = extra
                extraByGroup.append((group, extra))
                cumulative += extra
            }
        }
        guard cumulative > 0 else { return .none }

        var envelopeBounds: [UUID: ExpansionLayout.Bounds] = [:]
        for envelope in envelopes {
            let startShift = extraByGroup
                .filter { $0.group.bottomY <= envelope.yStart + 1 }
                .reduce(CGFloat(0)) { $0 + $1.extra }
            let insideExtra = extraByGroup
                .filter { $0.group.topY >= envelope.yStart - 1 && $0.group.bottomY <= envelope.yEnd + 1 }
                .reduce(CGFloat(0)) { $0 + $1.extra }
            envelopeBounds[envelope.id] = ExpansionLayout.Bounds(
                yStart: envelope.yStart + startShift,
                yEnd: envelope.yEnd + startShift + insideExtra,
            )
        }

        let deepestGroupBottom = inScope
            .filter { !$0.inSession }
            .map { $0.bottomY + (groupOffsets[$0.id] ?? 0) + (groupExtras[$0.id] ?? 0) }
            .max() ?? 0
        let deepestEnvelopeBottom = envelopeBounds.values.map(\.yEnd).max() ?? 0
        let deepestExpandedBottom = max(deepestGroupBottom, deepestEnvelopeBottom)

        return ExpansionLayout(
            groupOffsets: groupOffsets,
            groupExtras: groupExtras,
            envelopeBounds: envelopeBounds,
            totalExtraHeight: cumulative,
            deepestExpandedBottom: deepestExpandedBottom,
        )
    }
}

// MARK: - Opening position

/// Where a strip opens when the projected hours above "Now" would fill the
/// first screen: Now ``screenFraction`` of the way down, with the projection
/// above it and the latest doses below.
///
/// A `ScrollView` (the Timeline screen) gets the slice holding Now plus an
/// anchor: `scrollTo(_:anchor:)` lines the anchor's point in the slice up with
/// the same point of the screen, so the anchor that puts Now at the fraction
/// depends on the screen's height. A `List` (the Journal) scrolls only to a
/// row's top, center or bottom, and to no point offset, so there the slice
/// holding Now is drawn as two rows cut above Now (``split(_:viewportHeight:)``)
/// and the strip opens at the lower row's top, ``nowRowID``.
nonisolated struct TimelineOpeningTarget: Equatable {
    let id: Date
    let anchor: UnitPoint

    /// How far down the screen Now lands.
    static let screenFraction: CGFloat = 0.3
    /// Now closer than this to the strip's top already shows on the first
    /// screen, so the strip opens at its top.
    static let nowClearance: CGFloat = 160
    /// The lower row of a split slice.
    static let nowRowID = "timeline-now"

    /// The target for `days` (newest first) on a screen `viewportHeight`
    /// tall, or `nil` when the strip opens at its top: it has no Now, or Now
    /// is within ``nowClearance`` of the top.
    static func resolve(_ days: [TimelineDayLayout], viewportHeight: CGFloat) -> Self? {
        guard let (index, nowY) = now(in: days, viewportHeight: viewportHeight) else { return nil }
        // Slice top on screen: a·V − a·H. Now on screen: that + nowY = f·V.
        let sliceHeight = days[index].totalHeight
        let span = viewportHeight - sliceHeight
        let fraction = abs(span) < 1
            ? nowY / sliceHeight
            : min(max((screenFraction * viewportHeight - nowY) / span, 0), 1)
        return Self(id: days[index].id, anchor: UnitPoint(x: 0.5, y: fraction))
    }

    /// Where to cut the slice holding Now into two rows, in slice coordinates:
    /// ``screenFraction`` of a screen above Now, so opening at the lower row's
    /// top lands Now there. `nil` when the strip opens at its top.
    ///
    /// The cut moves up into the gap above a session envelope or a stack of bubbles it would run
    /// through: each row draws its own copy of what it cuts, and glass and material cut in two
    /// render as two halves that differ. It stays put when that gap is more than
    /// ``furthestCut`` of a screen above Now, which would open with Now off the screen.
    static func split(_ days: [TimelineDayLayout], viewportHeight: CGFloat) -> (id: Date, y: CGFloat)? {
        guard let (index, nowY) = now(in: days, viewportHeight: viewportHeight) else { return nil }
        let ideal = (nowY - screenFraction * viewportHeight).rounded()
        guard ideal > 0 else { return nil }
        let day = days[index]
        let clear = clearOfBubbles(ideal, in: day)
        if clear <= 0 {
            if nowY <= furthestCut * viewportHeight { return nil }
            let fallback = clearOfIndividualBubbles(ideal, in: day, nowY: nowY, viewportHeight: viewportHeight)
            return fallback > 0 ? (day.id, fallback) : nil
        }
        let y: CGFloat = if nowY - clear <= furthestCut * viewportHeight {
            clear
        } else {
            clearOfIndividualBubbles(ideal, in: day, nowY: nowY, viewportHeight: viewportHeight)
        }
        guard y > 0 else { return nil }
        return (day.id, y)
    }

    /// How far above Now a cut may move to clear the bubbles, as a fraction of the screen.
    static let furthestCut: CGFloat = 0.7
    /// Room kept between a cut and the bubbles beside it, for their shadows.
    private static let cutMargin: CGFloat = 8

    /// `y`, or the top of the nearest gap above it when it falls on an envelope or a stack of bubbles.
    private static func clearOfBubbles(_ y: CGFloat, in day: TimelineDayLayout) -> CGFloat {
        let spans = day.envelopes.map { ($0.yStart, $0.yEnd) } + day.cardGroups.map { ($0.topY, $0.bottomY) }
        var cut = y
        while let span = spans.first(where: { $0.0 - cutMargin < cut && cut < $0.1 + cutMargin }) {
            cut = (span.0 - cutMargin).rounded(.down)
        }
        return cut
    }

    /// When a tall session envelope reaches too far above Now to clear as a
    /// whole, move the cut into the inter-bubble gap above any individual
    /// bubble `y` would slice through so no glass card or timestamp is cut in
    /// half across the split seam.
    private static func clearOfIndividualBubbles(
        _ y: CGFloat,
        in day: TimelineDayLayout,
        nowY: CGFloat,
        viewportHeight: CGFloat,
    ) -> CGFloat {
        var spans: [(CGFloat, CGFloat)] = []
        for group in day.cardGroups {
            for idx in 0 ..< group.visibleItems.count {
                let top = group.topY + CGFloat(idx) * (group.cardHeight + TimelineDayLayout.cardSpacing)
                spans.append((top, top + group.cardHeight))
            }
        }
        var cut = y
        let halfGap = TimelineDayLayout.cardSpacing / 2
        while let span = spans.first(where: { cut > $0.0 && cut < $0.1 }) {
            let above = (span.0 - halfGap).rounded(.down)
            if above > 0, nowY - above <= furthestCut * viewportHeight {
                cut = above
            } else {
                break
            }
        }
        return cut
    }

    /// The slice holding Now and Now's height in it, when Now sits further
    /// down the strip than ``nowClearance``. A slice with the axis off stacks
    /// its bubbles as a list whose height is unrelated to the time layout's
    /// `nowY` and `totalHeight`, so it has no Now to open at.
    private static func now(in days: [TimelineDayLayout], viewportHeight: CGFloat) -> (index: Int, nowY: CGFloat)? {
        guard viewportHeight > 0, let index = days.firstIndex(where: { $0.nowY != nil }),
              days[index].style.showsAxis,
              let nowY = days[index].nowY, days[index].totalHeight > 0 else { return nil }
        let precedingHeight = days[..<index].reduce(0) { $0 + $1.totalHeight }
        guard precedingHeight + nowY > nowClearance else { return nil }
        return (index, nowY)
    }
}

/// The scroll view's height, kept for ``TimelineOpeningTarget``. A plain
/// class in `@State`: writing it on every size change re-evaluates nothing.
final class TimelineViewportHeight {
    var value: CGFloat = 0

    /// The height content is seen through: the scroll view less the bars over
    /// it (navigation bar, a pinned header, the tab bar), which is the span a
    /// scroll anchor measures.
    nonisolated static func visible(in proxy: GeometryProxy) -> CGFloat {
        max(0, proxy.size.height - proxy.safeAreaInsets.top - proxy.safeAreaInsets.bottom)
    }
}
