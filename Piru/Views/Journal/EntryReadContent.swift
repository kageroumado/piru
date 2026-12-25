import SwiftUI
import TipKit

/// The read-mode body of ``EntryDetailView``: timeline hero, dose card, body
/// load, session context, journaling context, and the substance reference card.
struct EntryReadContent: View {
    let entry: DoseEntry
    let substance: Substance?
    let state: ActiveSubstanceState?
    let substanceColor: Color
    let colorMap: [String: Color]
    let sessionInteraction: InteractionResult?

    @State private var metaboliteModel = ActiveMetaboliteEntryModel()
    @State private var combinationModel = CombinationMetaboliteEntryModel()

    var body: some View {
        // Timeline graph — the session screen's bordered-chart treatment as a
        // headerless section of its own. List rows clip content to the section's
        // rounded-rect mask (no public opt-out), so the row carries enough
        // side/bottom margin that the flat chart's corners and pan track stay
        // clear of the corner rounding.
        if let state {
            Section {
                EntryTimelineGraph(state: state, chartFrame: true)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .popoverTip(GraphGestureTip())
            }
            #if canImport(UIKit)
            .listSectionSpacing(12)
            #endif
        } else {
            Section {
                // Not "no pharmacokinetic data" — the body-load section directly
                // below often shows a half-life and an elimination curve, so that
                // wording contradicted the next screenful. What's actually absent
                // is an acute *effect* profile, the graph's only subject. Stated
                // neutrally because the branch covers three unlike cases: chronic
                // medication that has no acute curve to draw, a substance whose
                // duration data we simply lack, and an unmodeled release form.
                Label("No effect timeline for this substance and route.", systemImage: "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.vertical, Spacing.xs)
            }
        }

        // The dose card — the graph's explainer. The chip cluster tucks into the
        // top-right corner concentrically, so the row's insets are the corner gap;
        // the leading text column keeps the standard 20pt.
        Section {
            EntryReadHero(entry: entry, substance: substance, state: state, substanceColor: substanceColor)
                .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 16, trailing: 20))
        }
        // Driven from the hero, which always renders. "Also Active" cannot load
        // itself — it has no rows until the fetch lands, and a `.task` on a view
        // producing no rows never runs.
        .task(id: substance?.name) {
            if let name = substance?.name { metaboliteModel.load(substanceName: name) }
        }
        .task(id: entry.id) {
            combinationModel.load(entry: entry)
        }

        if isAlcoholEntry, UserProfileStore.shared.aldh2Deficient {
            AcetaldehydeCard(gramsEthanol: entryGramsEthanol)
        }

        if isOralCannabisEntry {
            ElevenHydroxyTHCCard()
        }

        // Body load, scoped to this dose — rendered only while the substance is
        // actually still in the body (a cleared dose answers the residual fact
        // via the hero's receipt line instead).
        SessionBodyLoadSection(
            entries: [entry],
            colorMap: colorMap,
            header: "In Your Body",
            activeOnly: true,
            effectState: state,
            showsProdrugCurve: false,
        )

        // A depot ester's serum curve — the Injection Levels tool's chart, drawn
        // from the whole log so this dose is seen in its cycle, with the tool one
        // tap away.
        if let analyte = DepotLevels.analyte(for: entry) {
            DepotLevelsSection(analyte: analyte)
        }

        // Directly under In Your Body: that card says how much is left, this one
        // says of what. Unlike the library's copy of this surface it is not
        // tier-gated — see ``ActiveMetaboliteEntrySection``.
        if let substance {
            ActiveMetaboliteEntrySection(
                metabolites: metaboliteModel.metabolites,
                prodrugKinetics: metaboliteModel.prodrugKinetics,
                doseTimestamp: entry.timestamp,
                substance: substance,
                accent: substanceColor,
            )
        }

        // The pair-gated counterpart: a species this dose forms only because
        // something else was onboard with it. Sits directly under "Also Active"
        // — same question ("what is working besides what I took"), different
        // answer shape.
        CombinationMetaboliteEntrySection(formations: combinationModel.formations)

        EntrySessionSection(entry: entry, sessionInteraction: sessionInteraction, colorMap: colorMap)

        EntryContextSection(entry: entry)

        EntryAboutSection(entry: entry, substance: substance)
    }

    /// The substance is alcohol. Matched on the entry's own name so the
    /// acetaldehyde readout doesn't depend on substance resolution — the same
    /// predicate the zero-order timeline curve uses.
    private var isAlcoholEntry: Bool {
        let name = entry.substance.trimmingCharacters(in: .whitespaces).lowercased()
        return name == "alcohol" || name == "ethanol"
    }

    /// Cannabis taken **orally** (edible/oil/capsule) — the only place the
    /// 11-OH-THC first-pass story is the dominant, actionable effect. Inhaled
    /// cannabis is deliberately excluded (little first-pass conversion).
    private var isOralCannabisEntry: Bool {
        guard entry.route == .oral else { return false }
        let name = entry.substance.trimmingCharacters(in: .whitespaces).lowercased()
        return name == "cannabis" || name == "thc" || name == "marijuana" || name == "weed"
            || name == "edible" || name == "edibles" || name == "delta-9-thc" || name == "δ9-thc"
    }

    /// Grams of ethanol in this committed dose, when it is a mass (a "drink" included).
    private var entryGramsEthanol: Double? {
        guard isAlcoholEntry, case let .mass(mass)? = substance?.quantity(of: entry) ?? entry.quantity else { return nil }
        return mass.value(in: .grams)
    }
}

/// The dose card's headline: amount + chips + when + the live phase rail (or the
/// ended/cleared receipt). Minute ticks keep the relative time and phase current
/// while the screen stays open.
struct EntryReadHero: View {
    let entry: DoseEntry
    let substance: Substance?
    let state: ActiveSubstanceState?
    let substanceColor: Color

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = DebugClock.override ?? context.date
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: 3) {
                    // At accessibility sizes the chips drop under the amount;
                    // beside it they squeezed the number to "1…".
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            amountLabel
                            chips
                        }
                    } else {
                        HStack(alignment: .top) {
                            amountLabel
                            Spacer(minLength: 8)
                            // Pulled 6pt past the text column so the capsules sit ~14pt
                            // off the card's top/trailing edges — concentric with its
                            // corner radius.
                            chips
                                .padding(.trailing, -6)
                        }
                    }
                    Text(verbatim: timestampLine(now: now))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                        .monospacedDigit()
                    if let endTime = entry.endTime, now >= entry.timestamp, now < endTime {
                        let remainingSeconds = (endTime.timeIntervalSince(now) / 60).rounded(.up) * 60
                        HStack(spacing: Spacing.xs) {
                            Image(systemName: "timer")
                                .imageScale(.small)
                                .foregroundStyle(substanceColor)
                                .accessibilityHidden(true)
                            Text("Consuming · \(remainingSeconds.durationHM) left")
                                .foregroundStyle(.primary)
                        }
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                    }
                    if let combination = entry.combinationName {
                        Text("Part of \(combination)")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    if let drinkLine = byVolumeDisplayLine {
                        Label(drinkLine, systemImage: byVolumeSymbol)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(substanceColor)
                    }
                    if entry.isExcludedFromInventory, !entry.isUnknownDose {
                        HStack(spacing: Spacing.xs) {
                            Image(systemName: "shippingbox")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                            Text("Not from stock")
                        }
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                    }
                }

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    EntryLiveStatus(state: state, now: now, clearedDate: clearedDate)
                    if let state, now < state.doseTimestamp.addingTimeInterval(state.totalMinutes * 60) {
                        DoseSleepClause(
                            effectsEnd: state.doseTimestamp.addingTimeInterval(state.totalMinutes * 60),
                            affectsSleep: substance.map { SubstanceCategory.wakePromoting.contains($0.category) } ?? false,
                        )
                    }
                }
            }
        }
    }

    private func timestampLine(now: Date) -> String {
        let startText = entry.timestamp.formatted(date: .abbreviated, time: .shortened)
        guard let endTime = entry.endTime, endTime > entry.timestamp else {
            return "\(startText) · \(EntryDoseFormat.relativeText(from: entry.timestamp, now: now))"
        }
        let endText = Calendar.current.isDate(entry.timestamp, inSameDayAs: endTime)
            ? endTime.formatted(date: .omitted, time: .shortened)
            : endTime.formatted(date: .abbreviated, time: .shortened)
        let durationText = TrayTime.overCompact(duration: endTime.timeIntervalSince(entry.timestamp))
        return "\(startText) – \(endText) · \(durationText)"
    }

    /// The dose row's number treatment at hero scale — the tier is carried by
    /// the strength chip, not by tinting the figure.
    private var amountLabel: some View {
        MeasurementLabel(
            amount: entry.amount,
            unit: entry.unit,
            isApproximate: entry.isApproximate,
            deviation: entry.amountDeviation,
            isUnknown: entry.isUnknownDose,
            relative: entry.relativeAmount,
            numberStyle: .largeTitle,
            numberWeight: .bold,
            unitStyle: .title3,
        )
    }

    private var chips: some View {
        HStack(spacing: Spacing.sm) {
            if let saltForm = entry.saltForm {
                // A chemical name, not localized, shown as written (``ChipLabel/name``).
                Text(verbatim: saltForm)
                    .heroOutlineChip(stroke: substanceColor)
            }
            ROAPill(route: entry.route, size: .regular)
            EntryStrengthChip(level: committedDoseLevel)
        }
    }

    /// The glyph beside the by-volume line: a syringe for a vial drawn by
    /// concentration, else the curated drink preset the log is named after
    /// (a "Beer" log gets the mug), with the wineglass for a drink of the
    /// user's own naming.
    private var byVolumeSymbol: String {
        // A component of a liquid combination product: the volume taken of it.
        if entry.combinationName != nil { return "drop" }
        // A solution of a substance with no by-volume input of its own.
        guard let capability = substance?.byVolumeDosing else { return "drop" }
        if capability.isVialConcentration { return "syringe" }
        let name = entry.drinkName?.trimmingCharacters(in: .whitespaces) ?? ""
        let preset = capability.drinkPresets.first {
            String(localized: $0.name).caseInsensitiveCompare(name) == .orderedSame
        }
        return preset?.systemImage ?? (capability.isMassPerVolume ? "cup.and.saucer" : "wineglass")
    }

    /// "IPA · 568 mL · 6% ABV" for alcohol, "40 mL · 40 mg/mL" for an injectable
    /// ester, "0.25 mL · 2 g/mL" for a component of a liquid combination
    /// product (its `abv` is the amount per mL), for a dose logged by volume,
    /// else nil.
    private var byVolumeDisplayLine: String? {
        guard let ml = entry.volumeML, let abv = entry.abv else { return nil }
        if entry.combinationName != nil {
            // Fractions of a milliliter are the point of a liquid, so the
            // volume keeps the dose rounding rather than one decimal.
            return "\(ml.doseFormatted) mL · \(abv.doseFormatted) \(entry.unit.unitDisplay(for: abv))/mL"
        }
        // Percent by volume only for a substance whose own input is ABV
        // (alcohol); any other solution in grams reads as g/mL.
        let isPercentByVolume = substance.map { $0.byVolumeDosing.map { !$0.isMassPerVolume } ?? false } ?? (entry.unit == "g")
        if isPercentByVolume {
            return ByVolumeBreadcrumb.make(name: entry.drinkName, volumeML: ml, abv: abv)
        }
        let core = "\(ByVolumeDosing.formatTrimmed(ml)) mL · \(ByVolumeDosing.formatTrimmed(abv)) \(entry.unit)/mL"
        if let name = entry.drinkName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            return "\(name) · \(core)"
        }
        return core
    }

    /// Dose level of the committed entry, classified against the ladder the dose
    /// was logged on (salt, isomer, release form) by the same classifier the
    /// edit mode reads, so the two modes agree about the same dose.
    private var committedDoseLevel: DoseLevel? {
        guard let sub = substance, sub.displayClass.showsDoseLadder else { return nil }
        return entry.doseLevel(on: sub)
    }

    /// When this dose dropped below ~3% remaining — the same threshold and the same
    /// release (``DoseEntry/modeledKinetics(substance:)``) as the session's body-load
    /// projection. `nil` when the body-load model has nothing to say about the dose.
    private var clearedDate: Date? {
        guard let modeled = entry.modeledKinetics(substance: substance),
              let minutes = modeled.kinetics.minutesUntilRemaining(0.03) else { return nil }
        return entry.timestamp.addingTimeInterval(minutes * 60)
    }
}

/// The tier badge ("light"/"common"/"heavy"), sized to match ``ROAPill``'s
/// `.regular` metrics so it aligns with the route pill in the hero.
struct EntryStrengthChip: View {
    let level: DoseLevel?

    var body: some View {
        if let level {
            Text(level.displayName)
                .heroChip(text: level.labelColor, fill: level.swiftUIColor)
        }
    }
}

/// The live phase rail while the dose is active, or the archival ended receipt
/// once effects have worn off — same slot, so the hero's shape doesn't reflow.
struct EntryLiveStatus: View {
    let state: ActiveSubstanceState?
    let now: Date
    let clearedDate: Date?

    var body: some View {
        if let state {
            let start = state.doseTimestamp
            let end = start.addingTimeInterval(state.totalMinutes * 60)
            if now >= start, now < end {
                DosePhaseProgressBar(state: state, now: now)
            } else if now >= end {
                EntryEndedReceipt(end: end, cleared: clearedDate)
            }
        }
    }
}

/// The archival answer once effects have worn off: when they ended, and — when
/// the PK model can say — when the body finished clearing the dose.
struct EntryEndedReceipt: View {
    let end: Date
    let cleared: Date?

    var body: some View {
        Label {
            text
        } icon: {
            Image(systemName: DosePhaseGlyph.ended)
        }
        .captionSecondary()
        // The check glyph is decoration; a Label would otherwise speak it as
        // "Selected" beside the sentence.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var text: Text {
        if let cleared, cleared > end {
            Text("Effects ended ~\(SessionBodyLoadModel.milestoneText(end)) · cleared ~\(SessionBodyLoadModel.milestoneText(cleared))")
        } else {
            Text("Effects ended ~\(SessionBodyLoadModel.milestoneText(end))")
        }
    }
}

/// The dose's PK curve. Read mode draws it with the session screen's chart
/// frame; edit mode keeps it in a plain card, live-previewing the drafts.
struct EntryTimelineGraph: View {
    let state: ActiveSubstanceState
    let chartFrame: Bool

    var body: some View {
        TimelineGraphView(
            substances: [state],
            currentTime: .now,
            compact: false,
            chartFrame: chartFrame,
            showsMilestones: CurveMilestonePolicy.allows([state]),
            synchronous: chartFrame,
        )
        .frame(height: chartFrame ? 176 : 160)
    }
}

/// Shared relative-time grammar for the entry-detail subviews — "44m ago" /
/// "3h 21m ago" / "2d ago", and "in 3h 30m" for a dose logged for later.
enum EntryDoseFormat {
    static func relativeText(from date: Date, now: Date) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed <= -60 {
            // Rounded up to the next minute, so the wait never reads a minute short.
            let wait = (-elapsed / 60).rounded(.up) * 60
            return String(localized: "in \(wait.durationHM)")
        }
        let totalMinutes = Int(max(0, elapsed) / 60)
        guard totalMinutes >= 1 else { return String(localized: "just now") }
        let hours = totalMinutes / 60
        if hours >= 24 {
            return String(localized: "\(hours / 24)d ago")
        }
        let minutes = totalMinutes % 60
        if hours > 0, minutes > 0 {
            return String(localized: "\(hours)h \(minutes)m ago")
        } else if hours > 0 {
            return String(localized: "\(hours)h ago")
        }
        return String(localized: "\(minutes)m ago")
    }
}
