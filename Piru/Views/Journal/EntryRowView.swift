import SwiftUI

/// The substance-resolved, render-ready facts about one logged dose, computed
/// **once** when the day's entries change (memoized in `SessionDetailView`'s
/// `resolvedDay`), never in a row `body`, where resolving the substance and
/// dose level would repeat per row on every unrelated screen toggle. Value
/// type + `Equatable` so the row diffs cheaply.
struct DayEntryCore: Equatable {
    let entryID: UUID
    let timestamp: Date
    let endTime: Date?
    let displayName: String
    let amount: Double
    let unit: String
    let route: RouteOfAdministration
    let doseLevel: DoseLevel?
    let tags: [String]
    /// The dose's full modeled duration in minutes (onset → afterglow end), used
    /// to draw the row's elimination-progress rail. `nil` when the substance has
    /// no duration data, or when the dose names a form we decline to model (a
    /// Concerta, a depot injection) — the rail is then omitted, matching the
    /// graph, which marks the dose rather than drawing it.
    var totalMinutes: Double?
    /// The color-map key — the canonical substance string, not the title. A
    /// Concerta row titles "Concerta" but must take Methylphenidate's color, or
    /// the same substance would render in two colors depending on what it was
    /// called.
    let substanceKey: String
    /// Whether the logged amount is the user's estimate — draws a leading `~`.
    let isApproximate: Bool
    /// How far off that estimate may be — draws `± 1` after the amount.
    let amountDeviation: Double?
    /// Whether the dose has no amount at all — draws `?`, no level, no rail.
    let isUnknownDose: Bool
    /// The level an unknown amount was given in words, drawn in place of `?`.
    let relativeAmount: RelativeAmount?
    /// The dose's class, carried so the row can state a sleep clause without a
    /// lookup of its own. `nil` for a substance the catalog cannot resolve.
    let category: SubstanceCategory?
    /// The combination product the dose was logged as part of ("Co-codamol"
    /// under a paracetamol row). `nil` for a dose logged on its own.
    let combinationName: String?
    /// The volume taken of a liquid combination product, in mL ("Part of
    /// Oramorph · 2.5 mL"). `nil` for a per-unit product or a lone dose.
    let combinationVolumeML: Double?
    /// The first line of what the person wrote on the dose, `nil` without one.
    let noteLine: String?

    /// The "Part of …" line under a combination component's name.
    var combinationLine: String? {
        guard let combinationName else { return nil }
        if let combinationVolumeML {
            return String(localized: "Part of \(combinationName) · \(combinationVolumeML.doseFormatted) mL")
        }
        return String(localized: "Part of \(combinationName)")
    }

    /// Resolve each dose row's substance facts once: title, dose level, and the
    /// rail's window.
    ///
    /// The single builder for both ``DayEntryDisplay/make(from:colors:doseHR:)``
    /// (share images) and ``SessionResolveModel`` (session rows), so the two name
    /// substances identically. Caches the per-substance lookup so repeated
    /// substances in a day resolve once.
    ///
    /// `weightKg` is the body weight the effect window is drawn for; `nil` is
    /// the active profile's (another person's rows pass theirs).
    @MainActor
    static func make(from entries: [DoseEntry], weightKg: Double? = nil) -> [DayEntryCore] {
        var cache: [String: Substance?] = [:]
        func substance(_ name: String) -> Substance? {
            let key = name.lowercased()
            if let cached = cache[key] { return cached }
            let resolved = SubstanceLibrary.lookup(name)
            cache[key] = resolved
            return resolved
        }
        return entries.map { entry in
            // Classify against the ladder the dose was actually logged on (salt,
            // isomer, release form), through the classifier the entry detail and
            // the staged editor read, so the row's badge matches theirs.
            let resolved = substance(entry.substance)
            let doseLevel = resolved.flatMap { entry.doseLevel(on: $0) }
            return DayEntryCore(
                entryID: entry.id,
                timestamp: entry.timestamp,
                endTime: entry.endTime,
                displayName: DoseTitle.resolve(for: entry),
                amount: entry.amount,
                unit: entry.unit,
                route: entry.route,
                doseLevel: doseLevel,
                tags: entry.tags,
                // Acute effect window (same source as the timeline curve), so the
                // rail matches the graph — not the long elimination tail.
                totalMinutes: ActiveSubstanceState.from(entry: entry, tint: .neutral, weightKg: weightKg)?.totalMinutes,
                substanceKey: entry.substance.lowercased(),
                isApproximate: entry.isApproximate,
                amountDeviation: entry.amountDeviation,
                isUnknownDose: entry.isUnknownDose,
                relativeAmount: entry.relativeAmount,
                category: resolved?.category,
                combinationName: entry.combinationName,
                combinationVolumeML: entry.combinationName == nil ? nil : entry.volumeML,
                noteLine: entry.notes?
                    .split(whereSeparator: \.isNewline)
                    .lazy
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .first { !$0.isEmpty },
            )
        }
    }
}

/// A `DayEntryCore` plus the row's resolved color. Color is applied at the
/// row-build site (a cheap `colorMap` lookup) rather than memoized with the
/// substance resolve, so a recolor doesn't force the heavy resolve to re-run.
struct DayEntryDisplay: Equatable {
    let core: DayEntryCore
    let color: Color
    /// This dose's Apple Health heart-rate response (HR at dose → the extreme reached),
    /// when the session has vitals and the overlay is enabled. Applied at the row-build
    /// site like `color`, so it updates when HealthKit data arrives without re-running
    /// the heavy substance resolve. Nil — the default — renders no chip.
    var hr: DoseHRResponse?
    /// Substance colors for ``DoseHRResponse/confounders`` — what the chip's overlap
    /// mark is drawn in. Resolved here rather than carried on the response so the
    /// analysis stays free of SwiftUI, and empty when nothing overlapped.
    var confounderColors: [Color] = []

    /// Build render-ready displays for a set of doses. Hoisted so off-screen
    /// consumers (e.g. the share-image renderer) reproduce the on-screen rows
    /// exactly — heart-rate chips included, which is why `doseHR` is threaded in
    /// rather than recomputed: HealthKit is the session screen's to read.
    @MainActor
    static func make(
        from entries: [DoseEntry],
        colors: [SubstanceColor],
        doseHR: [UUID: DoseHRResponse] = [:],
    ) -> [DayEntryDisplay] {
        let colorMap = colors.colorMap
        return DayEntryCore.make(from: entries).map { core -> DayEntryDisplay in
            let hr = doseHR[core.entryID]
            return DayEntryDisplay(
                core: core,
                color: colorMap[core.substanceKey] ?? Theme.accent,
                hr: hr,
                confounderColors: (hr?.confounders ?? []).map { colorMap[$0.lowercased()] ?? Theme.accent },
            )
        }
    }
}

/// One dose row's content: color dot + name, the dose + route phrase, strength
/// chip, tags, and the clock/relative time. Renders purely from a
/// `DayEntryDisplay` — it does **no** substance lookup of its own (that happens
/// once, upstream).
struct EntryRowView: View {
    let display: DayEntryDisplay
    /// Whether to show the "13h ago" relative line under the clock time. Set by
    /// the day detail for today/yesterday so every row in a recent day matches;
    /// older days show the clock time alone, keeping the column symmetric.
    var showRelativeTime: Bool = false
    /// Whether the dose's note is printed under it. Off by default: the share
    /// image draws these rows too, and a note is private until its writer
    /// opens it.
    var showsNote = false
    /// The disclosure chevron, for a row that opens its dose. A read-only row
    /// (another person's dose in a shared session) leaves it out.
    var showsChevron = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Time since the dose, or until it when it is logged for later: "13h 25m ago", "in 3h 30m".
    private func relativeTime(at now: Date) -> String {
        EntryDoseFormat.relativeText(from: display.core.timestamp, now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if dynamicTypeSize.isAccessibilitySize {
                // At accessibility sizes the one-line layout would truncate both
                // the name and the dose to "…", so stack them: name cluster on
                // top, the dose (still the hero) on its own line below.
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    nameCluster(nameLineLimit: 2)
                    HStack(alignment: .center, spacing: Spacing.md) {
                        doseText
                        Spacer(minLength: 8)
                        chevron
                    }
                }
            } else {
                // Dot · name on the left; the dose and route — the hero, in the
                // same rounded face as the detail card — and the disclosure chevron
                // on the right. Center-aligned so the name, dose, and chevron
                // all sit on one line at the dose's height.
                HStack(alignment: .center, spacing: Spacing.md) {
                    nameCluster(nameLineLimit: 1)
                    Spacer(minLength: 8)
                    doseText
                    chevron
                }
            }

            if let hr = display.hr {
                hrChip(hr)
            }

            eliminationFooter

            if showsNote, let noteLine = display.core.noteLine {
                Text(verbatim: noteLine)
                    .captionSecondary()
                    .lineLimit(1)
            }

            if !display.core.tags.isEmpty {
                tagRow
            }
        }
        .padding(.vertical, 1)
    }

    /// Tags on their own line as unfilled, bordered pills. On the meta line they
    /// fight the clock time hard enough to wrap "PM" mid-token, and the outline
    /// lets a rarely-used tag read as a quiet annotation rather than another
    /// filled badge.
    private var tagRow: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(display.core.tags, id: \.self) { tag in
                Text(verbatim: TagExtractor.localizedDisplayName(for: tag)).capsuleOutlineChip()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func nameCluster(nameLineLimit: Int) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: "circle.fill")
                .font(.chartAnnotation)
                .foregroundStyle(display.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(display.core.displayName)
                    .font(.body.weight(.semibold))
                    .lineLimit(nameLineLimit)
                if let combinationLine = display.core.combinationLine {
                    Text(combinationLine)
                        .captionSecondary()
                        .lineLimit(1)
                }
            }
        }
    }

    /// The dose figure and route ("2.5 g oral") in one baseline-aligned phrase:
    /// primary rounded numeral, secondary unit, and plain secondary route text.
    /// A form that already says its route ("Usual vape") prints none.
    /// Strength stays in ``strengthChip`` below so only level and tags wear pills.
    private var doseText: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    doseInline
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        doseMeasurement
                        routeText
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                doseInline
            }
        }
        .layoutPriority(1)
    }

    private var doseInline: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            doseMeasurement
            routeText
        }
        .accessibilityElement(children: .combine)
    }

    private var doseMeasurement: some View {
        MeasurementLabel(
            amount: display.core.amount,
            unit: display.core.unit,
            isApproximate: display.core.isApproximate,
            deviation: display.core.amountDeviation,
            isUnknown: display.core.isUnknownDose,
            relative: display.core.relativeAmount,
        )
        .accessibilityLabel(doseAccessibilityLabel)
    }

    @ViewBuilder
    private var routeText: some View {
        if !EverydayForm.impliesRoute(unit: display.core.unit, route: display.core.route) {
            Text(display.core.route.localizedName)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .textCase(.lowercase)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var chevron: some View {
        if showsChevron {
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryLabel)
                .accessibilityHidden(true)
        }
    }

    /// The strength badge ("light"/"common"/"heavy"…), tinted by the level's
    /// color so the tier reads as color *and* text at all times, the live
    /// countdown included.
    @ViewBuilder
    private var strengthChip: some View {
        if let level = display.core.doseLevel {
            Text(level.displayName)
                .capsuleChip(text: level.labelColor, fill: level.swiftUIColor)
                // VoiceOver already gets the level through the dose's label.
                .accessibilityHidden(true)
        }
    }

    /// The clock time + relative "ago" with the persistent strength chip, and —
    /// while the dose is active — the elimination-progress rail with its live
    /// countdown alongside, refreshed each minute. The rail line reads
    /// left-to-right as "how far along → how much left"; a fully-worn-off dose
    /// shows no rail.
    private var eliminationFooter: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = DebugClock.override ?? context.date
            let elapsed = now.timeIntervalSince(display.core.timestamp) / 60
            let total = display.core.totalMinutes
            // A dose logged for later has nothing left to run down yet.
            let active = total.map { elapsed >= 0 && elapsed < $0 } ?? false

            VStack(alignment: .leading, spacing: 7) {
                if dynamicTypeSize.isAccessibilitySize {
                    // The side-by-side columns compress at accessibility sizes
                    // until the clock time wraps mid-token ("3:33 A / M") —
                    // stack them instead, each line free to use the full width.
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        metaTextLine(now: now)
                        strengthChip
                    }
                } else {
                    HStack(spacing: Spacing.md) {
                        metaTextLine(now: now)
                        Spacer(minLength: 8)
                        strengthChip
                    }
                }

                if let total, active {
                    railRow(elapsed: elapsed, total: total, now: now)
                    DoseSleepClause(
                        effectsEnd: display.core.timestamp.addingTimeInterval(total * 60),
                        affectsSleep: display.core.category.map { SubstanceCategory.wakePromoting.contains($0) } ?? false,
                    )
                }
            }
        }
    }

    /// Clock time and the relative "ago" — one gray line. Tags moved to their own
    /// ``tagRow`` so they can't crowd the clock time.
    private func metaTextLine(now: Date) -> some View {
        timeLine(now: now)
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryLabel)
            .monospacedDigit()
    }

    /// The elimination-progress rail with the live countdown at its trailing
    /// edge — the number sits beside the bar it measures.
    private func railRow(elapsed: Double, total: Double, now: Date) -> some View {
        HStack(spacing: Spacing.lg) {
            GeometryReader { geo in
                let fraction = min(1, max(0, elapsed / total))
                ZStack(alignment: .leading) {
                    Capsule().fill(display.color.opacity(Theme.Opacity.tint))
                    Capsule()
                        .fill(display.color.opacity(0.6))
                        .frame(width: max(0, geo.size.width * fraction))
                }
            }
            .frame(height: 3)
            Text(remainingText(total: total, now: now))
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.secondaryLabel)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// Clock time plus optional consumption duration and relative "ago" phrase.
    private func timeLine(now: Date) -> some View {
        HStack(spacing: 0) {
            Text(display.core.timestamp.formatted(date: .omitted, time: .shortened))
            if let endTime = display.core.endTime, endTime > display.core.timestamp {
                Text(verbatim: "  ·  ")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(TrayTime.overCompact(duration: endTime.timeIntervalSince(display.core.timestamp)))
            }
            if showRelativeTime {
                Text(verbatim: "  ·  ")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(relativeTime(at: now))
            }
        }
    }

    /// "1h 4m left" — the modeled time until this dose's effects fully fade.
    private func remainingText(total: Double, now: Date) -> String {
        let remaining = total * 60 - now.timeIntervalSince(display.core.timestamp)
        return String(localized: "\(remaining.durationHM) left")
    }

    /// VoiceOver spells out the dose *and* its level, since the level is conveyed
    /// only by color on screen.
    private var doseAccessibilityLabel: Text {
        if display.core.isUnknownDose {
            return display.core.relativeAmount.map { Text($0.text(unit: display.core.unit)) } ?? Text("unknown amount")
        }
        let dose = MeasurementLabel.spoken(
            amount: display.core.amount, unit: display.core.unit,
            isApproximate: display.core.isApproximate, deviation: display.core.amountDeviation,
        )
        guard let level = display.core.doseLevel else { return Text(dose) }
        return Text("\(dose), \(String(localized: level.displayName))")
    }

    /// This dose's heart-rate response: HR at dose → the extreme reached within the
    /// response window, the delta, and a mini sparkline of the window. Data-only — the
    /// analysis happens upstream in `SessionDetailModel.loadVitals`.
    private func hrChip(_ hr: DoseHRResponse) -> some View {
        // Quiet inline metric: a heart glyph in the vitals hue with the numbers in the
        // label color — reads as data, not a colored pill.
        HStack(spacing: 5) {
            Image(systemName: "heart.fill")
                .font(.chartAnnotation)
                .foregroundStyle(VitalsPalette.heart)
            Text(verbatim: "\(hr.atDose)")
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
            Image(systemName: "arrow.right")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(Theme.tertiaryLabel)
            Text(verbatim: "\(hr.extreme)")
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
            Text("bpm")
                .foregroundStyle(Theme.secondaryLabel)
            Text(verbatim: "\(hr.delta >= 0 ? "+" : "")\(hr.delta)")
                .foregroundStyle(deltaColor(hr))
            if hr.sparkline.count >= 2 {
                HRSparkline(values: hr.sparkline)
                    .frame(width: 34, height: 12)
                    .padding(.leading, Spacing.xxs)
            }
            if !display.confounderColors.isEmpty {
                overlapMark
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(hrAccessibilityLabel(hr)))
    }

    /// The reading is shared with whatever was still coming up — drawn as that
    /// substance's own dot, overlapping this row's, in the color language the timeline
    /// already taught. Marked, not hidden: the numbers happened, they just aren\'t this
    /// dose's alone. It trails the whole chip so it qualifies the reading rather than
    /// reading as part of one of the numbers.
    private var overlapMark: some View {
        HStack(spacing: -3) {
            ForEach(Array(([display.color] + display.confounderColors).enumerated()), id: \.offset) { _, color in
                LegendDot(color: color, size: .compact)
                    .overlay(Circle().strokeBorder(Theme.background, lineWidth: 1))
            }
        }
        .padding(.leading, 3)
    }

    /// A move that cleared the noise floor wears the vitals hue in **either** direction —
    /// heart rate is one measurement, and coloring a fall differently from a rise would
    /// score the dose rather than report it. A move inside the noise floor goes gray: the
    /// numbers are still shown, the response claim is not.
    private func deltaColor(_ hr: DoseHRResponse) -> Color {
        hr.direction == .unchanged ? Theme.secondaryLabel : VitalsPalette.heart
    }

    /// VoiceOver gets the direction, the noise verdict, and any overlapping substance —
    /// all of which the chip carries as color or a glyph.
    private func hrAccessibilityLabel(_ hr: DoseHRResponse) -> String {
        let reading = switch hr.direction {
        case .rose: String(localized: "Heart rate \(hr.atDose) rising to \(hr.extreme) beats per minute")
        case .fell: String(localized: "Heart rate \(hr.atDose) falling to \(hr.extreme) beats per minute")
        case .unchanged: String(localized: "Heart rate \(hr.atDose) beats per minute, no clear change")
        }
        guard hr.isConfounded else { return reading }
        let overlap = String(localized: "overlaps \(hr.confounders.formatted(.list(type: .and)))")
        return "\(reading), \(overlap)"
    }
}

/// A tiny line sparkline of heart-rate values, min–max normalized to its frame.
private struct HRSparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            Path { path in
                guard values.count >= 2, let lo = values.min(), let hi = values.max() else { return }
                let span = max(1, hi - lo)
                for (index, value) in values.enumerated() {
                    let x = geo.size.width * CGFloat(index) / CGFloat(values.count - 1)
                    let y = geo.size.height * (1 - CGFloat((value - lo) / span))
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(VitalsPalette.heart, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
        }
    }
}
