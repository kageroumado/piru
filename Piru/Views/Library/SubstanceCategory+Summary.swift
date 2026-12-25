import Foundation

extension SubstanceCategory {
    /// What this class of substance *is*, in one or two sentences.
    ///
    /// Sits at the top of the category's browse list, above the substances. It
    /// answers the question a reader arriving at "Stimulant" actually has —
    /// what do these have in common? — which the list of names cannot.
    ///
    /// Written as description, never instruction: what the class does to a
    /// person, and the one thing that most distinguishes it from its
    /// neighbours. `nil` for the categories that are a filing convenience
    /// rather than a pharmacological family.
    var classSummary: LocalizedStringResource? {
        switch self {
        case .stimulant:
            "Increase dopamine and noradrenaline signaling, raising alertness, focus, heart rate, and body temperature. Most act by releasing these neurotransmitters or blocking their reuptake."
        case .psychedelic:
            "Agonists at the 5-HT2A receptor, altering perception, thought, and sense of self. The class divides chemically into phenethylamines, tryptamines, and ergolines (such as LSD)."
        case .dissociative:
            "Block the NMDA glutamate receptor, detaching perception from bodily sensation. Effects scale sharply with dose, from analgesia to anesthesia."
        case .dysdelic:
            "Act at the κ-opioid receptor rather than 5-HT2A, which is why the experience is nothing like a classical psychedelic: dysphoric, disorienting, and usually brief."
        case .deliriant:
            "Block muscarinic acetylcholine receptors. Unlike psychedelics they produce true hallucinations, things that are not there and are not recognized as unreal, alongside amnesia and a narrow margin to toxicity."
        case .opioid:
            "Agonists at the µ-opioid receptor, producing analgesia, warmth, sedation, and depressed breathing through the same mechanism. Tolerance to analgesia and sedation develops faster than tolerance to depressed breathing, narrowing the safety margin."
        case .benzodiazepine:
            "Positive allosteric modulators at GABA-A. They amplify the brain's own inhibitory signal rather than acting on their own. That ceiling is why they are relatively safe alone and dangerous with anything else that sedates."
        case .gabapentinoid:
            "Bind the α2δ subunit of voltage-gated calcium channels, reducing excitatory transmitter release. Gabapentin and pregabalin do not bind GABA receptors despite their names; phenibut also activates GABA-B."
        case .empathogen:
            "Release serotonin, along with dopamine and noradrenaline: warmth, closeness and emotional openness rather than the perceptual change of a psychedelic. Most are amphetamines with a methylenedioxy ring."
        case .cannabinoid:
            "Act at the CB1 receptor. Phytocannabinoids are partial agonists with a ceiling effect; synthetic cannabinoids are full agonists without one, which accounts for the difference in risk."
        case .nootropic:
            "Grouped by intended use rather than shared mechanism: compounds taken for cognition, with widely different pharmacology and mostly limited human evidence."
        case .ampakine:
            "Positive allosteric modulators of the AMPA glutamate receptor. The high-impact ones carry convulsant liability; the low-impact ones are safer and weaker."
        case .eugeroic:
            "Promote wakefulness without the dopaminergic surge of a classical stimulant. The exact mechanism is still debated; the effect is alertness with little euphoria."
        case .depressant:
            "Slow central nervous system activity, mostly through GABA. Their doses add up with each other in a way that is easy to underestimate."
        case .orexinAntagonist:
            "Block the orexin receptors that maintain wakefulness rather than enhancing GABA. They add next-day sedation with other depressants, without brainstem respiratory depression."
        case .antidepressant:
            "Raise serotonin, noradrenaline, or dopamine signaling over weeks rather than hours. This class matters most here for which other substances it blocks or combines with."
        case .antipsychotic:
            "Block dopamine D2 receptors, and usually several serotonin receptors alongside. Sedating, and a common blunting agent for other substances."
        case .antihistamine:
            "Block histamine H1 receptors. First-generation antihistamines cross into the brain and are strongly anticholinergic, causing sedation and, at high doses, delirium."
        case .supplement:
            "Vitamins, minerals, amino acids, and plant preparations. Pharmacologically varied, and interactions are often mistakenly assumed to be absent."
        case .peptide:
            "Short chains of amino acids acting at hormone or growth-factor receptors. Almost all are injected, and almost none have long-term human data."
        case .anticonvulsant:
            "Reduce excessive neuronal firing through sodium-channel blockade, GABA enhancement, or SV2A binding, depending on the drug."
        case .analgesic, .cardiovascular, .antimicrobial, .gastrointestinal,
             .respiratory, .endocrine, .immunological, .other:
            nil
        }
    }
}
