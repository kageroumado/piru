import SwiftUI

/// Educational explainer behind the **Tolerance** tool — what the cards *mean*. Frames tolerance as one
/// thing (the brain adapting to a repeated input — an allostatic / predictive view, not the 2000s
/// "receptors used up" picture), explains the three timescales that the engine models, cross-tolerance,
/// and the conditioned/novel-setting danger, then gives each ``ReceptorClasses`` mechanism a one-line
/// character and recovery timescale, with the literature the copy draws on listed last. Copy is
/// mechanism-first and matches the redesigned cards.
struct ToleranceExplainerView: View {
    var body: some View {
        List {
            Group {
                frameSection
                timescalesSection
                crossToleranceSection
                effectSelectiveSection
                conditionedSection
                modelBoundarySection
                mechanismSection
                sourcesSection
            }
            .listRowBackground(CardBackground())
        }
        .insetGroupedListStyle()
        .themedPage()
        .appNavigationBar("How Tolerance Works")
    }

    // MARK: - The idea

    private var frameSection: some View {
        Section {
            concept(
                icon: "brain.head.profile",
                tint: .accentColor,
                title: "The brain adapts to repeated doses",
                body: "With repeated use, your brain anticipates the drug and counters its effect, so the same dose does less. That counter-response is tolerance, and it gradually reverses after you stop.",
            )
            concept(
                icon: "arrow.uturn.backward",
                tint: .teal,
                title: "Why stopping can feel like the opposite",
                body: "When you stop, that compensatory response continues briefly without the drug to balance it, which is why withdrawal or a comedown often feels like the opposite of the drug's effects (flatness after a stimulant, aches after an opioid).",
            )
        } header: {
            Text("Overview")
        }
    }

    // MARK: - Three timescales

    private var timescalesSection: some View {
        Section {
            concept(
                icon: "clock.arrow.circlepath",
                tint: .teal,
                title: "Within a session",
                body: "A second dose soon after the first has a weaker effect because readily releasable neurotransmitter stores are depleted (tachyphylaxis). Those stores replenish within a day.",
            )
            concept(
                icon: "chart.line.downtrend.xyaxis",
                tint: .accentColor,
                title: "Over days to weeks",
                body: "Receptors and enzymes adapt, reducing sensitivity to the drug. This is the tolerance most people mean, and what the bar on each card shows. Sensitivity returns after stopping at a rate that depends on the receptor system.",
            )
            concept(
                icon: "gauge.with.dots.needle.33percent",
                tint: .orange,
                title: "With heavy, prolonged use",
                body: "This can cause longer-lasting adaptation that takes months to reverse. It occurs only well above everyday or therapeutic doses.",
            )
        } header: {
            Text("Three Timescales")
        }
    }

    // MARK: - Cross-tolerance

    private var crossToleranceSection: some View {
        Section {
            concept(
                icon: "arrow.triangle.branch",
                tint: .purple,
                title: "Cross-tolerance follows shared receptors",
                body: "Two drugs that act on the same receptor share tolerance. Recent LSD blunts the effects of psilocybin mushrooms because both act at 5-HT2A; tolerance also transfers between benzodiazepines and between opioids. That's why tolerance is tracked per receptor here, and why a different drug in the same class can still feel weak.",
            )
        } header: {
            Text("Cross-Tolerance")
        }
    }

    // MARK: - Effect-selective tolerance (the ladder's "why")

    private var effectSelectiveSection: some View {
        Section {
            concept(
                icon: "slider.horizontal.below.square.filled.and.square",
                tint: .blue,
                title: "Some effects fade, others don't",
                body: "For most drugs, effects develop tolerance together. Benzodiazepines are the exception: sedation fades almost completely in about two weeks, while anxiety relief, memory impairment, and loss of coordination barely change. That's why the benzodiazepine card shows an effect ladder instead of one bar.",
            )
            concept(
                icon: "circle.hexagongrid",
                tint: .purple,
                title: "Receptor subtypes adapt at different rates",
                body: "GABA-A receptors are built from several \u{03B1}-subtypes that adapt at different rates. \u{03B1}1 mediates sedation and desensitizes (it uncouples, then the receptors are removed from the synapse); \u{03B1}5 is required for sedative tolerance to develop; \u{03B1}2 and \u{03B1}3, which mediate anxiety relief, do not adapt. A dose that no longer makes you sleepy still impairs your memory and coordination as much as it did initially, which is why doses tend to increase.",
            )
        } header: {
            Text("Effect-Selective Tolerance")
        }
    }

    // MARK: - Conditioned / novel-setting

    private var conditionedSection: some View {
        Section {
            concept(
                icon: "mappin.and.ellipse",
                tint: .orange,
                title: "The body learns to anticipate a dose",
                body: "When a drug is taken repeatedly in the same setting and routine, the body learns to trigger compensatory responses before the dose takes effect. This conditioned response contributes to tolerance: the same dose feels weaker partly because the body responds to those cues in advance.",
            )
            concept(
                icon: "location.slash",
                tint: .red,
                title: "A new setting removes conditioned tolerance",
                body: "In an unfamiliar setting, the conditioned compensatory response does not trigger, so the same dose acts as if tolerance were lower. Heroin-tolerant rats given a familiar dose in a novel environment died at markedly higher rates than those dosed in their usual cage; the drug pharmacology was unchanged, but the conditioned cues were absent (Siegel et al., Science 1982).",
            )
            concept(
                icon: "arrow.uturn.backward",
                tint: .teal,
                title: "The cues alone can produce the opposite",
                body: "Once a compensatory response is conditioned, encountering those cues without the drug triggers the response unopposed. The result feels like the opposite of the drug's effects: a stimulant's familiar setting without the stimulant can produce fatigue, and an opioid's without the opioid can produce aches. This is one mechanism behind situational withdrawal.",
            )
            concept(
                icon: "fork.knife",
                tint: .purple,
                title: "Some tolerance only develops if you experience the effect",
                body: "Tolerance to amphetamine's appetite suppression does not develop unless food is available while the drug is active. This tolerance is an instrumental learned response rather than a change in receptor number (Carlton & Wolgin 1971), so tolerance to one effect can exist while tolerance to another has not started.",
            )
        } header: {
            Text("The Learned Part of Tolerance")
        }
    }

    // MARK: - Model boundary

    private var modelBoundarySection: some View {
        Section {
            concept(
                icon: "ruler",
                tint: Theme.secondaryLabel,
                title: "What this number does not include",
                body: "Every layer above is calculated from your dose log and elapsed time. Much of actual tolerance is associative: it attaches to the setting, routines, and cues around a dose. That is why tolerance in a familiar context can be much higher than in an unfamiliar one, and why those cues without the dose can produce the opposite of the drug's effect. Piru does not record where you were or what you were doing, so treat this estimate as pharmacological only, not total tolerance.",
            )
        } header: {
            Text("Model Boundary")
        }
    }

    // MARK: - Per-mechanism reference

    private var mechanismSection: some View {
        Section {
            ForEach(orderedClasses, id: \.self) { cls in
                mechanismRow(cls)
            }
        } header: {
            Text("By Mechanism")
        }
    }

    private func mechanismRow(_ cls: ReceptorClasses.ReceptorClass) -> some View {
        let parameters = ReceptorClasses.parameters(for: cls)
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(cls.displayName)
                .sectionLabel()
            Label(recoveryDescriptor(parameters), systemImage: "clock.arrow.circlepath")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
            Text(meaning(cls))
                .captionSecondary()
        }
        .padding(.vertical, Spacing.xs)
    }

    // MARK: - Sources

    /// The literature the copy above draws on, one row per topic.
    private var sourcesSection: some View {
        Section("Sources") {
            Group {
                Text("Benzodiazepine effect kinetics: Vinkers & Olivier 2012; Piot & Jovanovic 2026.")
                Text("Conditioned tolerance: Siegel 1976; Siegel, Hinson, Krank & McCully 1982; Weise-Kelly & Siegel 2001; Carlton & Wolgin 1971.")
            }
            .font(.caption2)
            .foregroundStyle(Theme.secondaryLabel)
        }
    }

    // MARK: - Class copy

    /// Classes in a teaching order (the everyday-tolerance ones first, then the rebound-hosting
    /// adrenergics last — they barely tolerize), `.unknown` omitted.
    private var orderedClasses: [ReceptorClasses.ReceptorClass] {
        [
            .psychedelic5HT2A, .muOpioid, .gaba, .nmdaAntagonist, .cannabinoidCB1, .adenosine,
            .catecholamineStimulant, .serotonergicReleaser, .nicotinic, .alpha2Delta, .alpha2Agonist, .betaBlocker,
        ]
    }

    /// A qualitative recovery timescale from the class's adaptive layer — the days–weeks baseline
    /// shift that dominates how long sensitivity takes to return.
    private func recoveryDescriptor(_ parameters: ReceptorClasses.Parameters) -> LocalizedStringResource {
        let tauDays = parameters.tauAdaptiveMinutes / (60 * 24)
        switch tauDays {
        case ..<2: return "Recovers in days"
        case ..<8: return "Recovers in about a week"
        case ..<20: return "Recovers over weeks"
        case ..<70: return "Recovers over a month or more"
        default: return "Recovers over months"
        }
    }

    private func meaning(_ cls: ReceptorClasses.ReceptorClass) -> LocalizedStringResource {
        switch cls {
        case .psychedelic5HT2A:
            "Strong and fast: a repeat exposure soon after has much less effect. Resets within a few days."
        case .muOpioid:
            "Strong tolerance that drops after a break or a change of setting, making a return to a previous dose dangerous."
        case .gaba:
            "Tolerance plus physical dependence; stopping abruptly after heavy regular use can be dangerous."
        case .nmdaAntagonist:
            "Builds its own tolerance, and can also slow opioid tolerance when taken together."
        case .cannabinoidCB1:
            "Builds quickly and recovers fairly quickly once you stop."
        case .adenosine:
            "Predictable tolerance that builds steadily with regular use."
        case .catecholamineStimulant:
            "A fast within-session fade, plus a modest, slower shift with heavy use. The effect on the heart fades far less than the felt effect."
        case .serotonergicReleaser:
            "Tolerance builds with use and recovers over weeks. Recovery after MDMA-type use is slower because it depletes serotonin stores in addition to affecting the receptors."
        case .nicotinic:
            "Mostly fast receptor desensitization that recovers between uses rather than a lasting change."
        case .alpha2Delta:
            "Sedative tolerance builds; dependence can develop within weeks of daily use. Phenibut withdrawal is among the most severe."
        case .alpha2Agonist:
            "Barely builds tolerance; stopping suddenly can cause a sharp blood pressure rebound."
        case .betaBlocker:
            "Barely builds tolerance; stopping suddenly can make heart rate and blood pressure rebound."
        case .unknown:
            "Generic class-default kinetics at the lowest confidence."
        }
    }

    // MARK: - Concept card

    private func concept(icon: String, tint: Color, title: LocalizedStringKey, body: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            Image(systemName: icon)
                .font(.piru(.title3))
                .foregroundStyle(tint)
                .frame(width: 28)
                .padding(.top, Spacing.xxs)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title)
                    .sectionLabel()
                Text(body)
                    .captionSecondary()
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}
