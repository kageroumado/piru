import Foundation

/// The sentence Piru shows for a class-pair interaction rule, in the reader's
/// language.
///
/// The rule itself — which two ``DrugClass`` values interact, and how badly — is
/// data and lives in the bundled database's `interaction_rules`. The sentence is
/// copy: written in the app's voice, and shipped in every language the app ships
/// in, which a database row cannot be. Keeping it here is what stops a data
/// rebuild from putting an untranslated sentence in front of a reader.
///
/// Every row in the bundled database has an entry here, and
/// `InteractionCheckerTests` fails on any rule without localized copy.
///
/// Every sentence is written the same way: the effect, an em dash, then the
/// elaboration. Compact surfaces show only the part before the dash
/// (``InteractionResult/leadClause``), so that half has to stand alone.
enum InteractionRuleCopy {
    /// The class pair this copy is written against, order-independent — the same
    /// key ``InteractionChecker`` resolves a rule under.
    static func key(_ classA: DrugClass, _ classB: DrugClass) -> String {
        [classA.rawValue, classB.rawValue].sorted().joined(separator: "|")
    }

    /// Escalated copy when a dose-sensitive depressant pair (alcohol +
    /// benzodiazepine) crosses into heavy or stacked concurrent dosing.
    static let heavyBenzoAlcoholNote: LocalizedStringResource =
        "Heavy sedation and respiratory depression risk. High doses of alcohol and benzodiazepines can suppress breathing and airway reflexes."

    /// Piru's own sentence for a pair, or `nil` when it has none.
    static func note(_ classA: DrugClass, _ classB: DrugClass) -> LocalizedStringResource? {
        table[key(classA, classB)]
    }

    /// Keyed by ``key(_:_:)``. Built from ``entries`` so each pair is written as
    /// enum cases the compiler checks rather than as a hand-assembled string.
    static let table: [String: LocalizedStringResource] = Dictionary(
        entries.map { (key($0.0, $0.1), $0.2) },
        uniquingKeysWith: { first, _ in first },
    )

    private static let entries: [(DrugClass, DrugClass, LocalizedStringResource)] = [
        (.opioid, .benzodiazepine, "Combined respiratory depression. The leading cause of overdose death."),
        (.opioid, .ghb, "Severe respiratory depression. Both substances suppress breathing."),
        (.opioid, .alcohol, "Respiratory depression and CNS shutdown. A potentially fatal combination."),
        (.maoi, .empathogen, "Risk of fatal serotonin syndrome. MAOIs block the enzyme that clears the serotonin an empathogen releases."),
        (.maoi, .ssri, "Serotonin syndrome, potentially fatal. The labels require a washout of weeks between them."),
        (.maoi, .snri, "Serotonin syndrome, potentially fatal. The labels require a washout of weeks between them."),
        (.maoi, .tca, "Risk of serotonin syndrome and hypertensive crisis."),
        (.maoi, .stimulant, "Hypertensive crisis. A potentially fatal spike in blood pressure."),
        (.maoi, .opioid, "Risk of serotonin syndrome, especially with meperidine/pethidine, tramadol, and tapentadol."),
        (.lithium, .psychedelic, "In 62 reports of this combination, 47% described a seizure and 39% involved medical attention, compared with 0 of 34 reports for lamotrigine. These are self-reports rather than measured incidence rates, but no other pairing shows a comparable signal."),
        (.ghb, .alcohol, "Respiratory depression and loss of consciousness. Very narrow safety margin."),
        (.ghb, .benzodiazepine, "Severe respiratory depression. Both are GABAergic depressants."),
        (.benzodiazepine, .alcohol, "Heavy sedation and blackout risk. High doses can suppress breathing and raise aspiration risk."),
        (.opioid, .gabapentinoid, "Enhanced respiratory depression. Gabapentinoids increase opioid overdose risk."),
        (.opioid, .opioid, "Stacking opioids is unpredictable. Respiratory depression risk compounds."),
        (.opioid, .antihistamine, "Additive CNS and respiratory depression. Antihistamines potentiate opioid sedation."),
        (.opioid, .stimulant, "Stimulants mask overdose signs. When they wear off, respiratory depression can emerge."),
        (.benzodiazepine, .gabapentinoid, "Excessive sedation and respiratory depression risk."),
        (.benzodiazepine, .antihistamine, "Compounded CNS depression. Excessive sedation and impaired breathing."),
        (.ssri, .empathogen, "SSRIs usually blunt MDMA. It may feel much weaker, and the documented harm is taking more to compensate (overheating, heart strain). Case reports don't show serotonin syndrome from this pair alone; MAOIs are the documented danger."),
        (.snri, .empathogen, "SNRIs usually blunt MDMA. It may feel weaker, and the documented harm is taking more to compensate (overheating, heart strain). Case reports don't show serotonin syndrome from this pair alone; MAOIs are the documented danger."),
        (.tca, .empathogen, "TCAs typically blunt MDMA rather than potentiating it, which can prompt redosing; the main risk is added strain on heart rate and blood pressure."),
        (.dissociative, .alcohol, "Risk of respiratory depression, aspiration, and loss of consciousness."),
        (.dissociative, .benzodiazepine, "Deep sedation and loss of coordination. Heavy doses raise unresponsiveness and aspiration risk."),
        (.benzodiazepine, .benzodiazepine, "Stacking benzodiazepines dramatically increases sedation and respiratory depression risk."),
        (.ssri, .snri, "Overlapping serotonin reuptake inhibition. Increased serotonin syndrome risk."),
        (.ssri, .tca, "SSRIs inhibit TCA metabolism. Risk of TCA toxicity and serotonin syndrome."),
        (.gabapentinoid, .alcohol, "Compounded sedation and impaired coordination. High doses can slow breathing, especially alongside opioids."),
        (.serotonergic, .empathogen, "Serotonin syndrome risk. These drugs add serotonin on top of an empathogen's surge. Some (tramadol, meperidine) can also trigger seizures."),
        (.serotonergic, .maoi, "Serotonin syndrome, potentially fatal. MAOIs block the enzyme that clears serotonin."),
        (.serotonergic, .serotonergic, "Serotonin syndrome risk. Two serotonin-raising drugs stacked together."),
        (.serotonergic, .ssri, "Serotonin syndrome risk. A serotonin-raising drug stacked with an SSRI."),
        (.serotonergic, .snri, "Serotonin syndrome risk. A serotonin-raising drug stacked with an SNRI."),
        (.serotonergic, .tca, "Serotonin syndrome risk. A serotonin-raising drug stacked with a tricyclic antidepressant."),
        (.serotonergic, .lithium, "High serotonin load added to lithium's serotonergic activity. The lithium label cites tramadol and fentanyl in this group; serotonin syndrome can develop within hours."),
        (.alpha2Agonist, .opioid, "Heavy sedation with dangerously slow heart rate and breathing. Naloxone reverses the opioid component, not the alpha-2 agonist. Give rescue breaths and call emergency services even after naloxone."),
        (.alpha2Agonist, .alcohol, "Additive sedation and further drops in blood pressure. Stronger drowsiness and dizziness."),
        (.alpha2Agonist, .benzodiazepine, "Compounded sedation and low blood pressure. Stronger drowsiness and dizziness."),
        (.alpha2Agonist, .gabapentinoid, "Additive sedation and low blood pressure. More drowsiness and dizziness."),
        (.alpha2Agonist, .tca, "Tricyclics can antagonize the blood-pressure lowering of clonidine-like drugs, causing blood pressure to rise. This is primarily a clinical management concern rather than an acute overdose risk."),
        (.betaBlocker, .alpha2Agonist, "Stopping the clonidine-type drug suddenly while on a beta-blocker can spike blood pressure to dangerous levels."),
        (.betaBlocker, .stimulant, "Large reviews do not support the traditional contraindication for this pairing. Both agents still strain the heart."),
        (.betaBlocker, .alcohol, "Both can lower blood pressure and add to dizziness. You may feel faint, especially standing up."),
        (.orexinAntagonist, .opioid, "Added drowsiness and next-day grogginess, with more fall and coordination risk. The labels warn about combining with other CNS depressants, opioids included."),
        (.orexinAntagonist, .alcohol, "Alcohol compounds psychomotor and memory impairment with dual orexin receptor antagonists (and raises lemborexant blood levels), increasing next-day drowsiness and unsteadiness. Prescribing labels advise avoiding alcohol."),
        (.orexinAntagonist, .benzodiazepine, "Combining two sleep-promoting drugs increases next-day sedation, fall risk, and impaired coordination. Prescribing labels warn against combining with other CNS depressants."),
        (.orexinAntagonist, .gabapentinoid, "Additive sedation and next-day grogginess. More drowsiness, dizziness, and fall risk."),
        (.orexinAntagonist, .ghb, "Compounded sedation and deeper drowsiness. GHB suppresses breathing on its own, and added sedation makes that harder to notice."),
        (.orexinAntagonist, .antihistamine, "Both cause drowsiness, so next-day sedation and grogginess add up."),
        (.dissociative, .opioid, "Respiratory depression risk. Dissociatives can mask overdose signs."),
        (.opioid, .antipsychotic, "Additive CNS and respiratory depression."),
        (.lithium, .ssri, "Both raise serotonin, creating a risk of serotonin syndrome (agitation, tremor, sweating, rapid heart rate), highest during the first weeks. This pairing is commonly prescribed under clinical monitoring; SSRIs do not raise lithium levels."),
        (.lithium, .snri, "Both raise serotonin, creating a risk of serotonin syndrome (agitation, tremor, sweating, rapid heart rate), highest during the first weeks. This pairing is commonly prescribed under clinical monitoring; SNRIs do not raise lithium levels."),
        (.maoi, .dissociative, "Serotonin syndrome risk. Especially with DXM and other serotonergic dissociatives."),
        (.barbiturate, .opioid, "Combined respiratory depression with no ceiling. Barbiturates deepen an opioid's suppression of breathing until it stops."),
        (.barbiturate, .benzodiazepine, "Life-threatening respiratory depression. A barbiturate opens the GABA-A channel directly rather than modulating it, so this stacks past the point where benzodiazepines alone level off."),
        (.barbiturate, .alcohol, "Life-threatening respiratory depression and loss of consciousness. The classic fatal combination."),
        (.barbiturate, .ghb, "Severe respiratory depression. Two direct-acting depressants with no shared ceiling."),
        (.barbiturate, .barbiturate, "Additive depression with no ceiling, and the margin between a sedating dose and a fatal dose is already narrow."),
        (.barbiturate, .gabapentinoid, "Additive sedation and respiratory depression."),
        (.barbiturate, .antihistamine, "Heavy additive sedation. Deep drowsiness and impaired breathing."),
        (.barbiturate, .dissociative, "Additive CNS and respiratory depression, with a raised risk of vomiting while unresponsive."),
        (.barbiturate, .alpha2Agonist, "Additive sedation, low blood pressure, and slow heart rate."),
        (.barbiturate, .orexinAntagonist, "Additive sedation and next-day impairment."),
        (.barbiturate, .cannabinoid, "Additive sedation, dizziness, and slowed reaction time."),
        (.barbiturate, .antipsychotic, "Additive CNS depression. More sedation and impairment."),
        (.stimulant, .stimulant, "Cardiovascular strain. Combined stimulants raise heart rate and blood pressure."),
        (.stimulant, .psychedelic, "Increased anxiety and vasoconstriction. Stimulants can intensify difficult trips."),
        (.cannabinoid, .psychedelic, "Unpredictable intensification. Cannabis can trigger anxiety or thought loops."),
        (.ssri, .psychedelic, "SSRIs typically reduce psychedelic effects but may increase risk with some compounds."),
        (.ssri, .ssri, "Serotonin accumulation risk. Combining serotonergic agents increases toxicity chance."),
        (.stimulant, .dissociative, "Increased heart rate and blood pressure: cardiovascular strain."),
        (.alcohol, .stimulant, "Stimulants mask alcohol impairment, so it is easy to drink too much."),
        (.alcohol, .antihistamine, "Compounded drowsiness and impaired coordination."),
        (.alcohol, .antipsychotic, "Additive CNS depression. More sedation and impairment."),
        (.gabapentinoid, .gabapentinoid, "Stacking gabapentinoids compounds sedation and respiratory depression risk."),
        (.dissociative, .dissociative, "Compounded dissociation. Disorientation and loss of motor control."),
        (.empathogen, .empathogen, "Serotonin depletion and neurotoxicity risk. Allow adequate recovery between uses."),
        (.lithium, .empathogen, "MDMA releases large amounts of serotonin and lithium adds serotonergic load, making serotonin syndrome the primary risk. Seizures are reported for lithium with classic psychedelics; MDMA has not been studied similarly."),
        (.lithium, .maoi, "MAOIs block the enzyme that clears serotonin, allowing serotonin to accumulate instead of leveling off. Serotonin syndrome is the primary risk; MAOIs do not raise lithium levels."),
        (.stimulant, .ssri, "Some combinations increase serotonin or seizure risk. Monitor for symptoms."),
        (.stimulant, .snri, "Cardiovascular strain and serotonin risk. Watch your heart rate and blood pressure."),
        (.antipsychotic, .antipsychotic, "Combined QTc prolongation risk. Monitor cardiac rhythm."),
        (.gabapentinoid, .antihistamine, "Additive CNS depression. More sedation and impaired coordination."),
        (.cannabinoid, .benzodiazepine, "Additive sedation. Drowsiness and impaired coordination may increase."),
        (.cannabinoid, .opioid, "Additive CNS depression. Sedation and respiratory depression risk may rise."),
        (.cannabinoid, .alcohol, "Additive impairment. More dizziness, drowsiness, and slower reactions."),
        (.alcohol, .maoi, "Draft beer can spike blood pressure. In 98 beer samples, every bottled or canned sample was low in tyramine; the four high enough to react with an irreversible MAOI (phenelzine, tranylcypromine) were all draft beers."),
        (.alcohol, .ssri, "Sertraline and escitalopram showed no added impairment in trials. They did not deepen alcohol's effects on thinking or coordination, though the escitalopram label still advises against drinking."),
        (.cannabinoid, .gabapentinoid, "Added dizziness and drowsiness. Gabapentinoids cause both on their own, and the dronabinol (THC) label warns that drugs causing them add to its effect."),
        (.cannabinoid, .stimulant, "Additive increases in heart rate and blood pressure. THC raises heart rate on its own, and the dronabinol (THC) label advises against combining it with amphetamines and similar stimulants."),
        (.gabapentinoid, .ghb, "Severe respiratory depression. The sodium oxybate (GHB) label lists sedating anti-epileptic drugs among the depressants that raise its risk of respiratory depression and death, and the pregabalin label warns of the same."),
        (.gabapentinoid, .stimulant, "Seizure risk at heavy doses. Pregabalin overdoses have caused seizures, and the amphetamine label warns that stimulants can lower the seizure threshold."),
        (.serotonergic, .stimulant, "Serotonin syndrome risk. A serotonin-raising drug stacked with a stimulant; the amphetamine label warns about this pairing."),
        (.dissociative, .ghb, "Sudden unconsciousness and slowed breathing. The sodium oxybate (GHB) label warns that general anesthetics and other depressants raise its risk of respiratory depression and death."),
        (.pde5Inhibitor, .nitricOxideDonor, "Severe drop in blood pressure. Both dilate blood vessels through the nitric oxide pathway, which can cause fainting or reduce oxygen supply to the heart. The sildenafil label contraindicates nitrates and nitrites, including poppers, in any form."),
        (.dissociative, .gabapentinoid, "Additive sedation, dizziness, and slowed breathing. Gabapentinoids warn of serious respiratory depression when combined with other CNS depressants."),
        (.buspirone, .maoi, "Risk of serotonin syndrome and elevated blood pressure. The buspirone label contraindicates combining it with MAOIs (including linezolid and intravenous methylene blue) and requires a 14-day washout."),
        (.buspirone, .serotonergic, "Serotonin syndrome risk. Buspirone activates 5-HT1A receptors alongside a serotonin-raising drug, and the buspirone label advises monitoring for serotonin syndrome."),
        (.buspirone, .ssri, "Added serotonergic activity. Buspirone is often prescribed with SSRIs, and the buspirone label advises monitoring for serotonin syndrome when combined with other serotonergic drugs."),
        (.buspirone, .snri, "Added serotonergic activity. Buspirone is often prescribed with SNRIs, and the buspirone label advises monitoring for serotonin syndrome when combined with other serotonergic drugs."),
        (.alcohol, .buspirone, "Trials found no added motor or cognitive impairment with alcohol. Individual CNS effects can vary, and the buspirone label still advises avoiding alcohol."),
    ]
}
