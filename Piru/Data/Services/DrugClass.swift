import Foundation

// MARK: - Drug Class (for interaction matching)

/// `CaseIterable` so the coverage gates enumerate the classes themselves — a new
/// case joins the unruled set, or gets a representative substance, by failing a
/// test rather than by being missed off a hand-written list.
nonisolated enum DrugClass: String, Codable, CaseIterable, Identifiable {
    case opioid
    case benzodiazepine
    /// Barbiturates (phenobarbital, pentobarbital, secobarbital, thiopental, …) and
    /// primidone, which is metabolized to phenobarbital. Separate from
    /// ``benzodiazepine`` because the mechanism differs where it matters most: a
    /// benzodiazepine only *modulates* GABA-A and its depression therefore plateaus,
    /// while a barbiturate opens the chloride channel directly and keeps going. That
    /// missing ceiling is why barbiturate + benzodiazepine is `dangerous` here where
    /// benzodiazepine × benzodiazepine is `unsafe`, and why the therapeutic-to-fatal
    /// margin is narrow enough that these were displaced clinically.
    case barbiturate
    case stimulant
    case psychedelic
    case dissociative
    case empathogen
    case cannabinoid
    case gabapentinoid
    case alcohol
    case ghb
    /// Dual orexin receptor antagonists (suvorexant, lemborexant, daridorexant — the
    /// modern DORA sleep meds). They block OX1R/OX2R rather than enhancing GABA, so they
    /// carry additive next-day sedation / psychomotor / fall risk with other CNS
    /// depressants but — critically — do NOT add brainstem respiratory depression. Hence
    /// only `.caution` rules, never the benzo/opioid respiratory-synergy danger tier.
    case orexinAntagonist
    case antihistamine
    case maoi
    case ssri
    case snri
    case tca
    /// Serotonin-*adding* agents with a genuine additive serotonin-toxicity risk — releasers or
    /// reuptake inhibitors that are NOT therapeutic antidepressant SERT blockers (which blunt
    /// empathogens). Tramadol, meperidine/pethidine, and dextromethorphan: they *stack* serotonergic
    /// load rather than competing it away, so they get danger rules, not the antidepressant blunting
    /// readout.
    case serotonergic
    /// Buspirone (azapirone 5-HT1A partial agonist). Distinct from ``ssri`` (does not inhibit SERT
    /// or blunt empathogens) and from ``serotonergic`` (does not carry the MDMA-dangerous or
    /// stimulant-unsafe rules of serotonin releasers/reuptake inhibitors).
    case buspirone
    case lithium
    case antipsychotic
    /// Centrally-acting alpha-2 adrenergic agonists (clonidine, guanfacine, tizanidine, dexmedetomidine,
    /// lofexidine; the xylazine/medetomidine "tranq" adulterants). Additive sedation/bradycardia/
    /// hypotension; the alpha-2 component is NOT reversed by naloxone.
    case alpha2Agonist
    /// Beta-adrenergic antagonists (propranolol, metoprolol, atenolol, carvedilol, …). The documented
    /// "unopposed alpha" edge is alpha-2-agonist *withdrawal* while beta-blocked, NOT routine
    /// beta-blocker + stimulant (that contraindication is contested dogma — see the evidence run).
    case betaBlocker
    /// PDE5 inhibitors (sildenafil, tadalafil, vardenafil, avanafil). They keep
    /// cGMP from being broken down, so anything that makes more of it through
    /// nitric oxide lowers blood pressure far past what either does alone.
    case pde5Inhibitor
    /// Nitric oxide donors: organic nitrates (nitroglycerin, isosorbide mono- and
    /// dinitrate) and alkyl nitrites (poppers). One class because the PDE5
    /// inhibitor labels contraindicate them as one group, "organic nitrates or
    /// organic nitrites in any form".
    case nitricOxideDonor
    /// Drugs carrying a clinically significant QTc-prolongation trait
    /// (`pd_risk_profiles.trait = 'qt_prolonging'`, grade ≥ 2 — Known or
    /// Possible Risk of Torsades de Pointes). Stacking QT-prolonging drugs
    /// widens QTc additively via `pd_interaction_rules` (`pd_qt_high_pair`,
    /// `pd_qt_moderate_pair`).
    case qtProlonging
    /// Vitamins, minerals, amino acids, herbal preparations. Like ``other`` it
    /// currently appears in **no rule**, so every substance routed here is
    /// interaction-invisible. Kept as its own case rather than folded into
    /// `other` because the rules it is missing are real and specific (5-HTP with
    /// a serotonergic; St John's Wort inducing CYP3A4; grapefruit inhibiting it)
    /// — this is where they go when they are sourced.
    case supplement
    case other

    /// The classes no rule mentions. Everything routed to one of these returns
    /// nothing for every pairing; `InteractionRuleTests` pins the set so a new
    /// class cannot join it unnoticed.
    static let unruled: Set<DrugClass> = [.other, .supplement]

    var id: String {
        rawValue
    }

    /// Classes backed by `interaction_rules` that a user can pick as explicit
    /// interaction-class overrides on a custom substance.
    static var selectableOverrides: [DrugClass] {
        allCases.filter { !unruled.contains($0) && $0 != .qtProlonging }
    }

    var displayName: LocalizedStringResource {
        switch self {
        case .opioid: "Opioid"
        case .benzodiazepine: "Benzodiazepine"
        case .barbiturate: "Barbiturate"
        case .stimulant: "Stimulant"
        case .psychedelic: "Psychedelic"
        case .dissociative: "Dissociative"
        case .empathogen: "Empathogen"
        case .cannabinoid: "Cannabinoid"
        case .gabapentinoid: "Gabapentinoid"
        case .alcohol: "Alcohol"
        case .ghb: "GHB / GBL"
        case .orexinAntagonist: "Orexin Antagonist"
        case .antihistamine: "Antihistamine"
        case .maoi: "MAOI"
        case .ssri: "SSRI"
        case .snri: "SNRI"
        case .tca: "TCA"
        case .serotonergic: "Serotonergic"
        case .buspirone: "Buspirone"
        case .lithium: "Lithium"
        case .antipsychotic: "Antipsychotic"
        case .alpha2Agonist: "Alpha-2 Agonist"
        case .betaBlocker: "Beta-Blocker"
        case .pde5Inhibitor: "PDE5 Inhibitor"
        case .nitricOxideDonor: "Nitrate / Nitrite"
        case .qtProlonging: "QT-Prolonging"
        case .supplement: "Supplement"
        case .other: "Other"
        }
    }
}
