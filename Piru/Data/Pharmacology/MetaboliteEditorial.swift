import Foundation

/// Curated one-liners for **divergent** active metabolites — the cases where a
/// metabolite acts on a *different* axis than its parent, so a potency ratio says
/// nothing useful and the generic "acts differently, not simply stronger or
/// weaker" says nearly nothing at all.
///
/// The statement resolver keeps divergent metabolites out of the "Also Active"
/// headline (they are reference pharmacology, not a duration fact), so these
/// render as calm lines inside the **Metabolism** disclosure. Each sentence is
/// the real payload: what the metabolite actually does, and — where it is the
/// point — that how much you form is genetic. This is the tramadol case, the one
/// the feature most wants to serve and served worst.
///
/// Voice matches ``CombinationMetabolite/formationNote``: states what forms,
/// states what it does, states the consequence, stops. No dosing, no advice to
/// use — the metabolite names itself in the sentence, so the note needs no
/// interpolated parent and reads as description.
///
/// Keyed by `(parent, metabolite)` against the canonical names as stored in the
/// bundled DB, matched case-insensitively and loosely (punctuation- and
/// space-insensitive substring) so a curator string like
/// `"O-desmethyltramadol (M1)"` or `"MDA (3,4-methylenedioxyamphetamine)"` still
/// resolves.
///
/// The sentences stay here rather than in `metabolism.notes`: that column carries
/// the enrichment layer's quoted paper text with its citation, and these are
/// localized app copy — a different register in a column with no `language`
/// dimension. `MetaboliteEditorialTests` is what keeps the keys honest, failing
/// when a key stops naming a real metabolism row.
nonisolated enum MetaboliteEditorial {
    struct DivergentNote {
        let parent: String
        let metabolite: String
        let note: LocalizedStringResource
    }

    /// The curated sentence for a divergent metabolite, if one exists. `parent`
    /// is the substance's canonical name; `metabolite` is the raw
    /// `metabolite_name` from the row.
    static func divergentNote(parent: String, metabolite: String) -> LocalizedStringResource? {
        let parentKey = normalize(parent)
        let metaboliteKey = normalize(metabolite)
        return notes.first {
            normalize($0.parent) == parentKey && metaboliteKey.contains(normalize($0.metabolite))
        }?.note
    }

    /// Lowercase, strip everything but a–z/0–9 — so "O-desmethyltramadol (M1)"
    /// and "odesmethyltramadol" compare equal. Not `PharmacologyNameKey`: this
    /// is a (parent, metabolite) pair matcher with deliberate strip-everything
    /// semantics, not a keyed substance lookup.
    private static func normalize(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    static let notes: [DivergentNote] = [
        // The flagship. Tramadol is a weak opioid plus an SNRI; the opioid effect
        // most people feel is the metabolite's, and the CYP2D6 gene decides how
        // much of it there is.
        .init(
            parent: "Tramadol",
            metabolite: "O-desmethyltramadol",
            note: "Tramadol itself is a weak opioid that also raises serotonin and noradrenaline. Most of the opioid effect comes from this metabolite, and how much your body forms depends on the CYP2D6 gene, so the same dose can produce a strong opioid effect in one person and almost none in another.",
        ),
        // mCPP is anxiogenic/dysphoric — the opposite of "trazodone, continued".
        .init(
            parent: "Trazodone",
            metabolite: "meta-chlorophenylpiperazine",
            note: "mCPP acts differently on serotonin receptors than trazodone. It tends to cause activation or anxiety rather than sedation, which helps explain why trazodone's later effects can differ from its initial sedating onset.",
        ),
        // Noribogaine carries the long tail on a different mechanism.
        .init(
            parent: "Ibogaine",
            metabolite: "noribogaine",
            note: "Noribogaine is long-acting and has a different profile from ibogaine, with stronger serotonin reuptake inhibition and κ-opioid activity. It accounts for much of the prolonged after-effects.",
        ),
        // Normeperidine is a convulsant, not a painkiller — the reason meperidine
        // is not used for ongoing pain.
        .init(
            parent: "Pethidine",
            metabolite: "normeperidine",
            note: "Normeperidine is a stimulating metabolite, not a painkiller. It builds up with repeated or high doses and lowers the seizure threshold, which is why meperidine isn't used for long-term pain.",
        ),
        // Dextrorphan is the stronger NMDA blocker — the dissociative axis.
        .init(
            parent: "Dextromethorphan",
            metabolite: "dextrorphan",
            note: "Dextrorphan blocks NMDA receptors more strongly than DXM itself. As the more dissociative compound, it is the main reason effects change in quality at higher doses beyond lasting longer.",
        ),
        // Meprobamate is a barbiturate-like downer in its own right.
        .init(
            parent: "Carisoprodol",
            metabolite: "meprobamate",
            note: "Meprobamate is a long-acting, barbiturate-like sedative in its own right. It acts more like a classic CNS depressant than carisoprodol, and accounts for much of the sedation and dependence potential.",
        ),
        // Nortriptyline is a marketed drug; noradrenergic shift.
        .init(
            parent: "Amitriptyline",
            metabolite: "nortriptyline",
            note: "Nortriptyline is a marketed antidepressant in its own right and is more noradrenergic than amitriptyline, so it tends to be more activating than the parent drug.",
        ),
        // Desipramine, same shape.
        .init(
            parent: "Imipramine",
            metabolite: "desipramine",
            note: "Desipramine is a marketed antidepressant in its own right, and more noradrenergic than imipramine. As it forms, the effect shifts toward the more activating end.",
        ),
        .init(
            parent: "Clomipramine",
            metabolite: "N-desmethylclomipramine",
            note: "The desmethyl metabolite shifts clomipramine's strongly serotonergic action toward noradrenaline, so the two don't act quite alike. The balance moves as the metabolite accumulates.",
        ),
        // Norquetiapine adds NRI/antidepressant activity quetiapine lacks.
        .init(
            parent: "Quetiapine",
            metabolite: "norquetiapine",
            note: "Norquetiapine adds noradrenaline reuptake inhibition and antidepressant-like activity, which quetiapine largely lacks, producing effects distinct from quetiapine's primarily sedating profile.",
        ),
        // HNK barely touches NMDA; separate, non-dissociative axis.
        .init(
            parent: "Ketamine",
            metabolite: "hydroxynorketamine",
            note: "This metabolite (HNK) has minimal activity at the NMDA receptor that ketamine blocks. It is studied for a separate, non-dissociative antidepressant effect.",
        ),
        // MDA — more psychedelic, longer-lived. Descriptive, no encouragement.
        .init(
            parent: "MDMA",
            metabolite: "MDA",
            note: "MDA is an active drug of its own, more amphetamine-like, more hallucinogenic and longer-lived than MDMA, so the later hours can feel qualitatively different from the peak.",
        ),
        // Norbuprenorphine acts more like a full agonist and drives respiratory effect.
        .init(
            parent: "Buprenorphine",
            metabolite: "norbuprenorphine",
            note: "Norbuprenorphine acts differently from buprenorphine. It behaves more like a full opioid agonist and contributes to respiratory effects, which buprenorphine's own ceiling doesn't fully predict.",
        ),
        // Cetirizine — the sedation fades into a plain antihistamine.
        .init(
            parent: "Hydroxyzine",
            metabolite: "cetirizine",
            note: "Cetirizine, a common non-drowsy antihistamine, is hydroxyzine's main metabolite. Because it is far less sedating, hydroxyzine's calming effect fades into standard antihistamine activity as it converts.",
        ),
        // Norephedrine adds sympathomimetic tone (vasoconstriction, BP rise)
        // that amphetamine's central action doesn't predict.
        .init(
            parent: "Amphetamine",
            metabolite: "norephedrine",
            note: "Norephedrine (phenylpropanolamine) is a peripheral sympathomimetic. It raises blood pressure and narrows blood vessels more than amphetamine's central action would predict, adding cardiovascular load the parent's CNS profile doesn't warn about.",
        ),
        // 7-Aminoclonazepam is pharmacologically inactive — the standard
        // urinary marker.
        .init(
            parent: "Clonazepam",
            metabolite: "7-aminoclonazepam",
            note: "7-aminoclonazepam has no meaningful activity at GABA-A. It is used as a urine marker for clonazepam exposure.",
        ),
        // Norfenfluramine is the serotonin releaser that drove fenfluramine's
        // weight-loss action (and its cardiac valve damage).
        .init(
            parent: "Fenfluramine",
            metabolite: "norfenfluramine",
            note: "Norfenfluramine is a more potent serotonin releaser than fenfluramine itself. It drives much of the pharmacological effect, including the 5-HT₂B agonism linked to cardiac valve damage in the 1990s weight-loss era.",
        ),
        // N-succinyl-nor-mephedrone — a Phase II conjugate with unknown activity.
        .init(
            parent: "Mephedrone",
            metabolite: "N-succinyl-nor-mephedrone",
            note: "This unusual Phase II conjugate retains the nor-mephedrone core. Whether it has pharmacological activity is unknown, but its long plasma half-life means it lingers well past mephedrone's short duration.",
        ),
        // Cotinine is the long-lived marker, not a nicotinic agonist.
        .init(
            parent: "Nicotine",
            metabolite: "cotinine",
            note: "Cotinine has negligible nicotinic activity. It is the standard biomarker for tobacco exposure, and its long half-life (~16 hours) keeps it detectable in blood and urine days after the last cigarette.",
        ),
        // EDDP is inactive — the standard urinary marker for methadone.
        .init(
            parent: "Methadone",
            metabolite: "EDDP",
            note: "EDDP has no opioid activity. It is the main urine marker for methadone compliance monitoring.",
        ),
        // M3G is the major morphine metabolite (~60%) and is neuroexcitatory,
        // not analgesic — the reason high-dose or renally impaired patients
        // get myoclonus and hyperalgesia rather than more pain relief.
        .init(
            parent: "Morphine",
            metabolite: "morphine-3-glucuronide",
            note: "M3G is morphine's major metabolite (~60% of the dose) and has no analgesic activity. At high concentrations it's neuroexcitatory, contributing to myoclonus and paradoxical pain increase rather than pain relief. It accumulates in renal impairment, which is why morphine dosing needs adjustment when kidneys are compromised.",
        ),
    ]
}
