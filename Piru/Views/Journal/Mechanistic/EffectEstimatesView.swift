import SwiftUI

// MARK: - Entry card (session detail → Effect Estimates)

/// The gateway card shown between the Timeline and the dose list when the engine
/// can model a session: a small live preview and the title, pushing to the full
/// ``EffectEstimatesView``, so the timeline stays uncluttered and all the
/// methodology/disclaimer copy has room to live on its own screen.
struct EffectEstimatesCard: View {
    let result: MechanisticSessionModel.Result
    let startDate: Date
    let nowHours: Double
    let doseMarks: [MechanisticSessionModel.DoseMark]
    /// Substances in the session the engine can't model (display names).
    let ignored: [String]

    var body: some View {
        Section {
            NavigationLink {
                EffectEstimatesView(
                    result: result,
                    startDate: startDate,
                    nowHours: nowHours,
                    doseMarks: doseMarks,
                    ignored: ignored,
                )
            } label: {
                HStack(spacing: Spacing.xl) {
                    EffectThumbnail(result: result)
                        .frame(width: 54, height: 44)
                    Text("Effect Estimates")
                        .cardTitle()
                }
                .padding(.vertical, Spacing.xxs)
            }
        }
    }
}

/// A muted "Experimental" pill — the honest-badge idiom, signaling the feature
/// is a model rather than a measurement wherever it's surfaced.
struct ExperimentalTag: View {
    var body: some View {
        Text("Experimental")
            .font(.caption2.weight(.semibold))
            .textCase(CapsuleChipSize.compact.wordCase)
            .foregroundStyle(Theme.secondaryLabel)
            .padding(.horizontal, 7)
            .padding(.vertical, Spacing.xxs)
            .background(Color.platformSecondarySystemFill, in: skinChipShape())
    }
}

/// A tiny non-interactive preview of the session's "Mood" curve — the live
/// glimpse on the entry card. Draws the shape only (no axes/labels); the real
/// charts live on the pushed screen.
struct EffectThumbnail: View {
    let result: MechanisticSessionModel.Result

    private let lens: EffectLens = .mood

    var body: some View {
        Canvas { context, size in
            guard let channel = lens.channel else { return }
            let series = result.timeline[keyPath: channel]
            let t = result.timeline.t
            guard t.count > 1, series.count == t.count, let range = result.ranges[lens.rawValue] else { return }
            let span = max(result.contentSpan, 0.5)
            let lo = min(range.lo, 0)
            let denom = max(range.hi - lo, 0.0001)
            func x(_ hour: Double) -> CGFloat {
                CGFloat(min(max(hour / span, 0), 1)) * size.width
            }
            func y(_ value: Double) -> CGFloat {
                size.height - CGFloat((value - lo) / denom) * size.height
            }

            let zeroY = y(0)
            var line = Path()
            var posFill = Path()
            var negFill = Path()
            var started = false
            var lastX: CGFloat = 0
            for i in 0 ..< t.count where t[i] <= span + 0.001 {
                let px = x(t[i])
                let py = y(series[i])
                let posY = y(max(series[i], 0))
                let negY = y(min(series[i], 0))
                if started {
                    line.addLine(to: CGPoint(x: px, y: py))
                    posFill.addLine(to: CGPoint(x: px, y: posY))
                    negFill.addLine(to: CGPoint(x: px, y: negY))
                } else {
                    line.move(to: CGPoint(x: px, y: py))
                    posFill.move(to: CGPoint(x: px, y: zeroY))
                    posFill.addLine(to: CGPoint(x: px, y: posY))
                    negFill.move(to: CGPoint(x: px, y: zeroY))
                    negFill.addLine(to: CGPoint(x: px, y: negY))
                    started = true
                }
                lastX = px
            }
            guard started else { return }

            posFill.addLine(to: CGPoint(x: lastX, y: zeroY))
            posFill.closeSubpath()
            context.fill(posFill, with: .linearGradient(
                Gradient(colors: [lens.color.opacity(0.32), lens.color.opacity(0.04)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: zeroY),
            ))

            if lo < 0, lens.fullCrashDepth > 0 {
                let fullY = y(-lens.fullCrashDepth)
                negFill.addLine(to: CGPoint(x: lastX, y: zeroY))
                negFill.closeSubpath()
                context.fill(negFill, with: .linearGradient(
                    Gradient(stops: lens.negativeFillStops()),
                    startPoint: CGPoint(x: 0, y: zeroY),
                    endPoint: CGPoint(x: 0, y: fullY),
                ))
                context.stroke(line, with: .linearGradient(
                    Gradient(stops: lens.negativeStrokeStops()),
                    startPoint: CGPoint(x: 0, y: zeroY),
                    endPoint: CGPoint(x: 0, y: fullY),
                ), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            } else {
                context.stroke(line, with: .color(lens.color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .background(lens.color.opacity(Theme.Opacity.hairline), in: RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.inner, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Dedicated screen

/// The full effect-estimates screen: every mechanistic lens as its own tall
/// card, charts first. Words are kept to what a chart cannot show (which
/// entries sit outside the model, and when a session is too busy to trust);
/// the explanation is one tap away in ``EffectModelExplainerView``.
struct EffectEstimatesView: View {
    let result: MechanisticSessionModel.Result
    let startDate: Date
    let nowHours: Double
    let doseMarks: [MechanisticSessionModel.DoseMark]
    let ignored: [String]

    /// Fixed per-card chart height. Taller than the inline session-detail graph —
    /// this is the dedicated screen, so each curve gets room to read.
    private let chartHeight: CGFloat = 200

    /// The dose a tap on any chart has picked out.
    @State private var selectedDose: MechanisticSessionModel.DoseMark?

    var body: some View {
        List {
            ForEach(result.activeLenses) { lens in
                lensCard(lens)
            }
            if let sleepHorizon = result.sleepHorizon {
                SleepHorizonCard(estimate: sleepHorizon, startDate: startDate)
            } else {
                #if !os(Android)
                    if !EffectInsightsEntitlement.isUnlocked(.personalCalibration) {
                        Section {
                            EffectPersonalizationUpsellRow()
                                .listRowBackground(CardBackground())
                        }
                    }
                #endif
            }
            if let extent = result.dopamine {
                ModeledDopamineSections(
                    t: result.timeline.t,
                    dopamine: result.timeline.D,
                    adapted: result.timeline.adaptedD,
                    store: result.timeline.store,
                    extent: extent,
                    span: result.contentSpan,
                    startDate: startDate,
                    nowHours: nowHours,
                    doseMarks: doseMarks,
                    selectedDose: $selectedDose,
                )
            }
            if !ignored.isEmpty || isBusySession || hasToleranceShift || isPersonalized {
                notes
            }
        }
        .insetGroupedListStyle()
        .scrollContentBackground(.hidden)
        .compactListSectionSpacing()
        .skinBackdrop()
        .readableWidth()
        .navigationTitle("Effect Estimates")
        .largeNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .platformTopBarTrailing) {
                NavigationLink {
                    EffectModelExplainerView()
                } label: {
                    Label("How this works", systemImage: "questionmark.circle")
                }
            }
        }
    }

    // MARK: Notes — what the charts cannot show

    /// The engine is calibrated on single-substance, single-dose lab data. A
    /// session that stacks many intakes and substances multiplies the parameters
    /// it has to juggle, so we flag it. Threshold: more than five modeled intakes.
    private var isBusySession: Bool {
        doseMarks.count > 5
    }

    private var hasToleranceShift: Bool {
        result.tolerance.hasActiveShift
    }

    private var isPersonalized: Bool {
        guard let post = result.personalization else { return false }
        return post.converged && post.observationsUsed >= 2
    }

    private var notes: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if hasToleranceShift {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text("Tolerance applied")
                            .fontWeight(.semibold)
                        Text("Curves reflect your recent dose history.")
                    }
                    .accessibilityElement(children: .combine)
                }
                if isPersonalized, let post = result.personalization {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text("Calibrated")
                            .fontWeight(.semibold)
                        calibrationDetail(for: post)
                    }
                    .accessibilityElement(children: .combine)
                }
                if !ignored.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text("Not modeled")
                            .fontWeight(.semibold)
                        Text(ignored.formatted(.list(type: .and)))
                    }
                    .accessibilityElement(children: .combine)
                }
                if isBusySession {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.cautionAccent)
                            .accessibilityHidden(true)
                        Text("Estimates become less reliable as more entries and substances are combined.")
                    }
                }
            }
            .captionSecondary()
            .fixedSize(horizontal: false, vertical: true)
            .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xxl, bottom: 0, trailing: Spacing.xxl))
            .listRowBackground(Color.clear)
        }
    }

    private func calibrationDetail(for post: PersonalPKUpdater.Posterior) -> Text {
        switch (post.usesCheckIns, post.usesHeartRate, post.usesSleep) {
        case (true, true, true):
            Text("Adjusted from prior check-ins, Apple Health heart rate, and sleep.")
        case (true, true, false):
            Text("Adjusted from prior check-ins and Apple Health heart rate.")
        case (true, false, true):
            Text("Adjusted from prior check-ins and Apple Health sleep.")
        case (false, true, true):
            Text("Adjusted from Apple Health heart rate and sleep.")
        case (false, true, false):
            Text("Adjusted from Apple Health heart rate.")
        case (false, false, true):
            Text("Adjusted from Apple Health sleep.")
        default:
            Text("Adjusted from \(post.displayCheckInCount) prior check-ins.")
        }
    }

    // MARK: Per-lens card

    private func lensCard(_ lens: EffectLens) -> some View {
        Section {
            MechanisticChartView(
                result: result,
                lens: lens,
                startDate: startDate,
                nowHours: nowHours,
                doseMarks: doseMarks,
                selectedDose: $selectedDose,
                interactive: true,
                startFramed: true,
            )
            .frame(height: chartHeight)
            .listRowInsets(EdgeInsets(top: 4, leading: 0.5, bottom: 4, trailing: 0.5))
            .listRowSeparator(.hidden)
            .listRowBackground(CardBackground())

        } header: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: lens.symbol)
                    .foregroundStyle(lens.color)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(lens.label)
                    .sectionLabel()
                    .foregroundStyle(.primary)
            }
            .textCase(nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(lens.label))
            .accessibilityAddTraits(.isHeader)
        }
    }
}

/// Subtle Piru Pro upsell row for check-in and Apple Health calibration inside
/// Sleep Horizon and Effect Estimates.
struct EffectPersonalizationUpsellRow: View {
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        Button {
            navigator.present(.club(lead: .calibration))
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: "waveform.path.ecg")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("Personalize with your sleep & heart rate")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Spacing.sm)
                ClubMark()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("effectEstimates.personalizeUpsell")
    }
}

/// The source behind the explainer's one cited statement.
private enum ExplainerSources {
    /// Sulzer, Sonders, Poulsen & Galli (2005), Prog Neurobiol 75:406–433: the
    /// abstract names vesicle-to-cytosol redistribution and reverse transport
    /// through the plasma-membrane carrier as the two primary mechanisms.
    static let releaserMechanism = URL(string: "https://doi.org/10.1016/j.pneurobio.2005.04.003")!
}

/// The drawn story of one example dose. The model's assumptions and limits
/// in words are one row below it, in ``EffectModelAssumptionsView``.
struct EffectModelExplainerView: View {
    @State private var story = EffectStoryPlayer()

    var body: some View {
        List {
            EffectStorySection(player: story)
            Section {
                NavigationLink("Assumptions and limits") {
                    EffectModelAssumptionsView()
                }
                .listRowBackground(CardBackground())
            }
        }
        .insetGroupedListStyle()
        .scrollContentBackground(.hidden)
        .skinBackdrop()
        .readableWidth()
        .navigationTitle("How this works")
        .task {
            await story.load()
        }
    }
}

/// What the model assumes, what it was calibrated on and what it cannot say.
struct EffectModelAssumptionsView: View {
    var body: some View {
        List {
            Section("Mood") {
                Text("Mood tracks the gap between extracellular dopamine and a two-speed adapting set-point, weighted by how quickly levels rise, plus serotonin warmth, opioid liking, and 5-HT2A or NMDA mood lift.")
                Text("As dopamine falls below the adapted set-point, acute adaptation and remaining wakefulness can pull Mood below baseline before recovering overnight; deeper dips shift toward red. Shaded bands show the typical 80% range across human clearance and sensitivity differences.")
            }
            .listRowBackground(CardBackground())
            Section("Focus & Fatigue") {
                Text("Focus follows prefrontal dopamine and norepinephrine inside an inverted-U optimal window: therapeutic doses sustain Clear or Driven focus, while suprathreshold overstimulation scatters focus and sustained cognitive wear or comedown shifts it into Foggy or Exhausted.")
            }
            .listRowBackground(CardBackground())
            Section("Body") {
                Text("Body blends peripheral cardiovascular arousal with lower-threshold central wakefulness on a 0–100% scale (Calm, Active, Elevated, Strained), adjusted for chronic autonomic habituation.")
            }
            .listRowBackground(CardBackground())
            Section("Sleep Horizon") {
                Text("Sleep Horizon pairs the Borbély two-process sleep model (homeostatic sleep pressure and a circadian phase aligned to your habitual wake time) against combined autonomic and central wakefulness, adenosine A2A blockade, sedation, and wakefulness-attenuated melatonin.")
            }
            .listRowBackground(CardBackground())
            Section("Dopamine & Stores") {
                Text("Amphetamine-type releasers move dopamine out of storage vesicles into the cell and push it out through the dopamine transporter running in reverse, while reuptake blockers hold dopamine in the synapse without emptying stores.")
                Link(destination: ExplainerSources.releaserMechanism) {
                    Text(verbatim: "Sulzer et al. 2005, Progress in Neurobiology ↗")
                        .font(.footnote)
                }
                Text("Single clinical doses leave vesicular stores mostly full; sustained multi-day heavy dosing draws down a slower synthesis reserve.")
            }
            .listRowBackground(CardBackground())
            Section("Calibration & Personalization") {
                Text("The model covers 63 CNS substances across stimulants, entactogens, opioids, benzodiazepines, gabapentinoids, GHB, dissociatives, psychedelics, SSRIs, and cardiovascular or sleep adjuncts, with manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Focalin XR, Mydayis, Jornay PM, Wellbutrin XL), 8-channel causal tolerance replay, and optional on-device calibration from your prior check-ins and Apple Health heart rate and sleep.")
            }
            .listRowBackground(CardBackground())
            Section("Limitations") {
                Text("These curves illustrate model estimates. They do not measure your mood, focus, body load, sleep, impairment, or physical safety. Individual metabolism and combinations vary substantially.")
                Text("Use your check-ins to record how you actually felt. Follow prescribed directions and consult a qualified healthcare professional before making medical decisions.")
            }
            .listRowBackground(CardBackground())
        }
        .insetGroupedListStyle()
        .scrollContentBackground(.hidden)
        .skinBackdrop()
        .readableWidth()
        .navigationTitle("Assumptions and limits")
        .inlineNavigationTitle()
    }
}
