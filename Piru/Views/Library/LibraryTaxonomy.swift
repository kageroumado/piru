import SwiftUI

/// The Library browse taxonomy: bold effect-family cards that replace the flat
/// category list.
///
/// A family is either a **single** card (taps straight through to a substance
/// list) or an **umbrella** that expands in place into its sub-classes. The
/// taxonomy is a *presentation* layer over ``SubstanceCategory``: every
/// browsable category is reachable through exactly one card or sub-class —
/// plus a tag-backed **Common** entry card that deliberately overlaps the
/// families, so someone who doesn't know cannabis is a "cannabinoid" (or that
/// it's filed under THC) still finds it by the familiar name.
struct LibraryFamily: Identifiable {
    /// Where a single card's tap leads — a resolved category, a clinical medical
    /// category, or a tag the substances are flagged with (Common).
    enum Source: Hashable {
        case category(SubstanceCategory)
        case medicalCategory(String)
        case tag(String)

        var route: PushRoute {
            switch self {
            case let .category(category): .libraryCategory(category)
            case let .medicalCategory(name): .libraryMedicalCategory(name)
            case let .tag(tag): .libraryTag(tag)
            }
        }
    }

    let id: String
    let title: LocalizedStringResource
    let icon: String
    let color: Color
    let molecule: String
    /// Single cards link straight to this list; `nil` for umbrellas.
    let source: Source?
    /// Umbrella sub-classes; empty for single cards.
    var subclasses: [LibrarySubclass] = []
    /// Opioids carry the overdose-risk badge.
    var highlightsRisk = false

    var isUmbrella: Bool {
        !subclasses.isEmpty
    }

    /// Every category the card reaches: its own for a single card, its
    /// sub-classes' for an umbrella. Empty for tag-backed or medical cards.
    var categories: [SubstanceCategory] {
        if case let .category(category) = source { return [category] }
        return subclasses.compactMap(\.category)
    }
}

/// One sub-class chip/row inside an umbrella family — backed by either a
/// standard ``SubstanceCategory`` or a clinical `medical_category` string.
struct LibrarySubclass: Identifiable {
    let source: LibraryFamily.Source
    let title: LocalizedStringResource
    let icon: String
    let color: Color
    let blurb: LocalizedStringResource

    init(category: SubstanceCategory, blurb: LocalizedStringResource) {
        source = .category(category)
        title = category.browseTitle
        icon = category.icon
        color = category.color
        self.blurb = blurb
    }

    init(medicalCategory: String, blurb: LocalizedStringResource) {
        source = .medicalCategory(medicalCategory)
        title = LibraryFamily.medicalCategoryTitle(medicalCategory)
        icon = LibraryFamily.medicalCategoryIcon(medicalCategory)
        color = LibraryFamily.medicalCategoryColor(medicalCategory)
        self.blurb = blurb
    }

    var id: String {
        switch source {
        case let .category(category): category.rawValue
        case let .medicalCategory(name): "medical:\(name)"
        case let .tag(tag): "tag:\(tag)"
        }
    }

    var category: SubstanceCategory? {
        if case let .category(category) = source { return category }
        return nil
    }

    var route: PushRoute {
        source.route
    }
}

extension SubstanceCategory {
    /// Title used when browsing this category from the Library. A couple of
    /// categories read better here than their raw class chip: the circular
    /// "Depressant" (inside the *Sedatives & Depressants* family) becomes
    /// "Sedative-Hypnotic". The catch-all "Other" is a genuine miscellaneous
    /// bucket — *not* "Research Chemicals" (those are surfaced by the
    /// `research-chemical` tag instead, so medical odd-ones like Naloxone don't
    /// get mislabeled as RCs).
    var browseTitle: LocalizedStringResource {
        switch self {
        case .depressant: "Sedative-Hypnotic"
        case .other: "Other / Miscellaneous"
        default: displayName
        }
    }
}

extension LocalizedStringResource {
    /// The Library's list of widely known substances. Its own key: "Common" names the
    /// dose tier, which several languages word differently.
    static var commonSubstances: LocalizedStringResource {
        LocalizedStringResource("library.common", defaultValue: "Common", comment: "Library: the list of widely known substances")
    }
}

extension LibraryFamily {
    /// Screen title for a tag-backed substance list (the Common card).
    static func tagTitle(_ tag: String) -> LocalizedStringResource {
        switch tag {
        case "common": .commonSubstances
        case "research-chemical": "Research Chemicals"
        default: "\(tag)"
        }
    }

    /// The most recognizable substances in a single card's source, by curated
    /// popularity — shown as the card's example line.
    ///
    /// Memoized per source: resolving it materializes the source's *entire*
    /// `[Substance]` list (each a ~40-field value) just to take the top three
    /// names, and this is called from the card's `body` on every Library /
    /// Search browse-grid render. The top-three-by-popularity is effectively
    /// static (curated popularity over the curated catalog), so caching the
    /// resolved names is safe; a source reorder that reshuffles them is
    /// cosmetic and refreshes on relaunch.
    @MainActor private static var exemplarsCache: [Source: [String]] = [:]
    /// The English-names preference and app language `exemplarsCache` was filled
    /// under. The names are display titles, so changing either in Settings
    /// empties the cache.
    @MainActor private static var exemplarsCacheKey = ExemplarsKey(
        usesEnglishNames: false,
        language: .en,
        libraryMode: .full,
    )

    private struct ExemplarsKey: Equatable {
        let usesEnglishNames: Bool
        let language: ContentLanguage
        let libraryMode: LibraryMode
    }

    static func exemplars(for source: Source?) -> [String] {
        guard let source else { return [] }
        let key = ExemplarsKey(
            usesEnglishNames: LocalizedSubstanceName.usesEnglishNames,
            language: .current,
            libraryMode: UserProfileStore.shared.libraryMode,
        )
        if key != exemplarsCacheKey {
            exemplarsCache.removeAll()
            exemplarsCacheKey = key
        }
        if let cached = exemplarsCache[source] { return cached }
        let list: [Substance] = switch source {
        case let .category(category): SubstanceLibrary.substances(in: category)
        case let .medicalCategory(name): SubstanceStore.shared.substances(inMedicalCategory: name)
        case let .tag(tag): SubstanceLibrary.substances(taggedWith: tag)
        }
        let result = list
            .sorted {
                $0.popularity != $1.popularity
                    ? $0.popularity > $1.popularity
                    : $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending
            }
            .prefix(exemplarCount)
            .map(\.displayTitle)
        exemplarsCache[source] = result
        return result
    }

    /// How many names a card's exemplar line shows.
    private static let exemplarCount = 2

    /// Full effect-family cards with empty buckets pruned. Shared by the
    /// Library browse flow and the Search screen's class grid.
    static var browsable: [LibraryFamily] {
        browsable(for: .full)
    }

    /// Families for `mode` with empty sub-classes and single cards pruned so no
    /// category with zero rows renders a dead card.
    static func browsable(for mode: LibraryMode) -> [LibraryFamily] {
        let standardSummary = SubstanceLibrary.categorySummary()
        let medicalSummary = mode == .medical ? SubstanceStore.shared.medicalCategorySummary() : [:]
        let catalog = mode == .medical ? medicalAll : all
        return catalog.compactMap { family in
            guard family.isUmbrella else {
                return family.hasSubstances(standardSummary: standardSummary, medicalSummary: medicalSummary)
                    ? family
                    : nil
            }
            let live = family.subclasses.filter {
                Self.count(for: $0.source, standardSummary: standardSummary, medicalSummary: medicalSummary) > 0
            }
            guard !live.isEmpty else { return nil }
            var pruned = family
            pruned.subclasses = live
            return pruned
        }
    }

    /// Substance count for a family or subclass source from the cheap histograms.
    static func count(
        for source: Source,
        standardSummary: [SubstanceCategory: Int]? = nil,
        medicalSummary: [String: Int]? = nil,
    ) -> Int {
        switch source {
        case let .category(category):
            (standardSummary ?? SubstanceLibrary.categorySummary())[category] ?? 0
        case let .medicalCategory(name):
            (medicalSummary ?? SubstanceStore.shared.medicalCategorySummary())[name] ?? 0
        case let .tag(tag):
            SubstanceLibrary.tagSummary()[tag] ?? 0
        }
    }

    private func hasSubstances(
        standardSummary: [SubstanceCategory: Int],
        medicalSummary: [String: Int],
    ) -> Bool {
        guard let source else { return false }
        switch source {
        case .category, .medicalCategory:
            return Self.count(for: source, standardSummary: standardSummary, medicalSummary: medicalSummary) > 0
        case let .tag(tag):
            return !SubstanceLibrary.substances(taggedWith: tag).isEmpty
        }
    }

    // MARK: - Medical Library framing

    /// Display title for a clinical `medical_category` key from SQLite.
    static func medicalCategoryTitle(_ raw: String) -> LocalizedStringResource {
        switch raw {
        case "Analgesic": "Pain & Fever"
        case "Opioid Analgesic": "Opioid Analgesics"
        case "Muscle Relaxant": "Muscle Relaxants"
        case "Antidepressant": "Antidepressants"
        case "Anxiolytic & Sedative": "Anxiety & Sleep"
        case "Antipsychotic": "Antipsychotics"
        case "ADHD & CNS Stimulant": "ADHD & Wakefulness"
        case "Cardiovascular": "Cardiovascular"
        case "Anticoagulant & Hematologic": "Anticoagulants"
        case "Antimicrobial": "Antibiotics & Antivirals"
        case "Endocrine": "Metabolism & Hormones"
        case "Gastrointestinal": "Stomach & Digestion"
        case "Respiratory": "Asthma, Cough & Cold"
        case "Antihistamine": "Allergies & Antihistamines"
        case "Anticonvulsant": "Seizures & Nerve Pain"
        case "Neurological": "Neurology & Movement"
        case "Anesthetic": "Anesthetics"
        case "Immunological": "Immune & Oncology"
        case "Dermatological": "Skin & Topical"
        case "Ophthalmic": "Eye & Ear"
        case "Urological": "Urology & Prostate"
        case "Addiction Medicine": "Addiction Medicine"
        case "Supplement": "Vitamins & Supplements"
        case "Other": "Other Medicines"
        default: "\(raw)"
        }
    }

    /// Concise clinical framing shown above a Medical Library category list.
    static func medicalCategorySummary(_ raw: String) -> LocalizedStringResource? {
        switch raw {
        case "Analgesic": "NSAIDs, acetaminophen, aspirin, and migraine therapies."
        case "Opioid Analgesic": "Prescription opioid analgesics used for moderate to severe pain."
        case "Muscle Relaxant": "Skeletal muscle relaxants for spasms and musculoskeletal pain."
        case "Antidepressant": "SSRIs, SNRIs, atypicals, tricyclics, and MAOIs."
        case "Anxiolytic & Sedative": "Prescription anxiety, panic, and insomnia medications."
        case "Antipsychotic": "First- and second-generation antipsychotics and mood stabilizers."
        case "ADHD & CNS Stimulant": "Medications for ADHD, narcolepsy, and daytime wakefulness."
        case "Cardiovascular": "Blood pressure, heart rhythm, angina, and cholesterol therapies."
        case "Anticoagulant & Hematologic": "Anticoagulants, antiplatelets, and blood-clotting medicines."
        case "Antimicrobial": "Systemic antibiotics, antivirals, antifungals, and antiparasitics."
        case "Endocrine": "Diabetes, thyroid, corticosteroid, and hormone therapies."
        case "Gastrointestinal": "Acid reducers, antiemetics, laxatives, and gut-motility drugs."
        case "Respiratory": "Inhalers, decongestants, and cough medicines."
        case "Antihistamine": "H1 antihistamines for allergy, hives, and motion sickness."
        case "Anticonvulsant": "Antiepileptics, gabapentinoids, and mood stabilizers."
        case "Neurological": "Parkinson's, Alzheimer's, and neuromuscular medications."
        case "Anesthetic": "General, dissociative, and local anesthetics used in clinical care."
        case "Immunological": "Immunosuppressants, biologics, and oncology agents."
        case "Dermatological": "Prescription and OTC treatments for skin conditions."
        case "Ophthalmic": "Glaucoma, pupil-dilating, and ocular medications."
        case "Urological": "Bladder, prostate, and erectile-dysfunction therapies."
        case "Addiction Medicine": "Opioid, alcohol, and nicotine dependence treatments and reversal agents."
        case "Supplement": "Vitamins, minerals, electrolytes, and over-the-counter supplements."
        default: nil
        }
    }

    /// SF Symbol for a clinical `medical_category` key.
    static func medicalCategoryIcon(_ raw: String) -> String {
        switch raw {
        case "Analgesic": "cross.case.fill"
        case "Opioid Analgesic": "cross.fill"
        case "Muscle Relaxant": "figure.walk"
        case "Antidepressant": "brain.fill"
        case "Anxiolytic & Sedative": "moon.fill"
        case "Antipsychotic": "brain.head.profile"
        case "ADHD & CNS Stimulant": "bolt.fill"
        case "Cardiovascular": "heart.fill"
        case "Anticoagulant & Hematologic": "drop.fill"
        case "Antimicrobial": "microbe.fill"
        case "Endocrine": "waveform.path.ecg"
        case "Gastrointestinal": "pill.fill"
        case "Respiratory": "lungs.fill"
        case "Antihistamine": "allergens.fill"
        case "Anticonvulsant": "bolt.horizontal.circle.fill"
        case "Neurological": "brain"
        case "Anesthetic": "syringe.fill"
        case "Immunological": "shield.fill"
        case "Dermatological": "bandage.fill"
        case "Ophthalmic": "eye.fill"
        case "Urological": "medical.thermometer.fill"
        case "Addiction Medicine": "lifepreserver.fill"
        case "Supplement": "leaf.fill"
        default: "ellipsis.circle.fill"
        }
    }

    /// Calibrated `SubstanceCategory` backing a clinical `medical_category` so
    /// chip text/fill contrast inherits Piru's L2 palette tokens in light and dark modes.
    static func medicalCategoryBackingCategory(_ raw: String) -> SubstanceCategory {
        switch raw {
        case "Analgesic": .analgesic
        case "Opioid Analgesic": .opioid
        case "Muscle Relaxant": .depressant
        case "Antidepressant": .antidepressant
        case "Anxiolytic & Sedative": .benzodiazepine
        case "Antipsychotic": .antipsychotic
        case "ADHD & CNS Stimulant": .stimulant
        case "Cardiovascular", "Anticoagulant & Hematologic": .cardiovascular
        case "Antimicrobial": .antimicrobial
        case "Endocrine": .endocrine
        case "Gastrointestinal": .gastrointestinal
        case "Respiratory": .respiratory
        case "Antihistamine": .antihistamine
        case "Anticonvulsant", "Neurological": .anticonvulsant
        case "Anesthetic": .cardiovascular
        case "Immunological": .immunological
        case "Dermatological", "Ophthalmic", "Urological": .other
        case "Addiction Medicine": .analgesic
        case "Supplement": .supplement
        default: .other
        }
    }

    /// Concise badge text for compact substance-row chips in Medical mode,
    /// preserving uppercase clinical acronyms such as ADHD and CNS.
    static func medicalCategoryChipLabel(_ raw: String) -> (text: LocalizedStringResource, preservesCase: Bool) {
        let text: LocalizedStringResource = switch raw {
        case "Analgesic": "Analgesic"
        case "Opioid Analgesic": "Opioid"
        case "Muscle Relaxant": "Muscle Relaxant"
        case "Antidepressant": "Antidepressant"
        case "Anxiolytic & Sedative": "Anxiety & Sleep"
        case "Antipsychotic": "Antipsychotic"
        case "ADHD & CNS Stimulant": "ADHD & CNS"
        case "Cardiovascular": "Cardiovascular"
        case "Anticoagulant & Hematologic": "Anticoagulant"
        case "Antimicrobial": "Antimicrobial"
        case "Endocrine": "Endocrine"
        case "Gastrointestinal": "Gastrointestinal"
        case "Respiratory": "Respiratory"
        case "Antihistamine": "Antihistamine"
        case "Anticonvulsant": "Anticonvulsant"
        case "Neurological": "Neurological"
        case "Anesthetic": "Anesthetic"
        case "Immunological": "Immunological"
        case "Dermatological": "Dermatological"
        case "Ophthalmic": "Ophthalmic"
        case "Urological": "Urological"
        case "Addiction Medicine": "Addiction med"
        case "Supplement": "Supplement"
        case "Other": "Other"
        default: "\(raw)"
        }
        return (text, raw == "ADHD & CNS Stimulant")
    }

    static func medicalCategoryColor(_ raw: String) -> Color {
        switch raw {
        case "Anesthetic": .Family.Pharmaceutical.accent
        case "Addiction Medicine": .Family.Common.accent
        case "Dermatological": .Family.Peptide.accent
        case "Ophthalmic": .Family.Common.accent
        case "Urological": .Family.Sedative.accent
        default: medicalCategoryBackingCategory(raw).color
        }
    }

    /// Ordered clinical taxonomy shown when Library Mode is `.medical`. Covers
    /// every approved medicine (`is_approved_medicine = 1`) by clinical class.
    static let medicalAll: [LibraryFamily] = [
        LibraryFamily(
            id: "med-pain",
            title: "Pain & Inflammation",
            icon: "cross.case.fill",
            color: .Family.Pharmaceutical.accent,
            molecule: "aspirin",
            source: nil,
            subclasses: [
                .init(medicalCategory: "Analgesic", blurb: "Ibuprofen, acetaminophen, aspirin, naproxen, migraine."),
                .init(medicalCategory: "Opioid Analgesic", blurb: "Oxycodone, morphine, tramadol, hydrocodone."),
                .init(medicalCategory: "Muscle Relaxant", blurb: "Cyclobenzaprine, methocarbamol, tizanidine, baclofen."),
            ],
        ),
        LibraryFamily(
            id: "med-mental-health",
            title: "Mental Health & Sleep",
            icon: "brain.fill",
            color: .Family.Mind.accent,
            molecule: "fluoxetine",
            source: nil,
            subclasses: [
                .init(medicalCategory: "Antidepressant", blurb: "SSRIs, SNRIs, bupropion, trazodone, tricyclics."),
                .init(medicalCategory: "Anxiolytic & Sedative", blurb: "Alprazolam, lorazepam, buspirone, zolpidem, melatonin."),
                .init(medicalCategory: "Antipsychotic", blurb: "Quetiapine, aripiprazole, olanzapine, lithium."),
            ],
        ),
        LibraryFamily(
            id: "med-adhd",
            title: "ADHD & Wakefulness",
            icon: "bolt.fill",
            color: .Family.Stimulant.accent,
            molecule: "amphetamine",
            source: .medicalCategory("ADHD & CNS Stimulant"),
        ),
        LibraryFamily(
            id: "med-heart-blood",
            title: "Heart & Blood",
            icon: "heart.fill",
            color: .Family.Opioid.accent,
            molecule: "aspirin",
            source: nil,
            subclasses: [
                .init(medicalCategory: "Cardiovascular", blurb: "Blood pressure, beta-blockers, statins, heart rhythm."),
                .init(medicalCategory: "Anticoagulant & Hematologic", blurb: "Apixaban, clopidogrel, heparin, rivaroxaban."),
            ],
        ),
        LibraryFamily(
            id: "med-infections",
            title: "Antibiotics & Antivirals",
            icon: "microbe.fill",
            color: .Family.Peptide.accent,
            molecule: "peptide",
            source: .medicalCategory("Antimicrobial"),
        ),
        LibraryFamily(
            id: "med-endocrine",
            title: "Metabolism & Hormones",
            icon: "waveform.path.ecg",
            color: .Family.Empathogen.accent,
            molecule: "peptide",
            source: .medicalCategory("Endocrine"),
        ),
        LibraryFamily(
            id: "med-gi",
            title: "Stomach & Digestion",
            icon: "pill.fill",
            color: .Family.Common.accent,
            molecule: "caffeine",
            source: .medicalCategory("Gastrointestinal"),
        ),
        LibraryFamily(
            id: "med-respiratory",
            title: "Breathing & Allergy",
            icon: "lungs.fill",
            color: .Family.Cannabinoid.accent,
            molecule: "caffeine",
            source: nil,
            subclasses: [
                .init(medicalCategory: "Respiratory", blurb: "Inhalers, decongestants, cough, asthma."),
                .init(medicalCategory: "Antihistamine", blurb: "Cetirizine, loratadine, diphenhydramine, fexofenadine."),
            ],
        ),
        LibraryFamily(
            id: "med-neuro",
            title: "Brain & Nerves",
            icon: "brain",
            color: .Family.Hallucinogen.accent,
            molecule: "diazepam",
            source: nil,
            subclasses: [
                .init(medicalCategory: "Anticonvulsant", blurb: "Gabapentin, pregabalin, lamotrigine, topiramate."),
                .init(medicalCategory: "Neurological", blurb: "Memantine, amantadine, pramipexole, selegiline."),
            ],
        ),
        LibraryFamily(
            id: "med-anesthetics",
            title: "Anesthetics",
            icon: "syringe.fill",
            color: .Family.Sedative.accent,
            molecule: "diazepam",
            source: .medicalCategory("Anesthetic"),
        ),
        LibraryFamily(
            id: "med-immune",
            title: "Immune & Oncology",
            icon: "shield.fill",
            color: .Family.Research.accent,
            molecule: "peptide",
            source: .medicalCategory("Immunological"),
        ),
        LibraryFamily(
            id: "med-specialty",
            title: "Skin, Eyes & Urology",
            icon: "bandage.fill",
            color: .Family.Other.accent,
            molecule: "ascorbic",
            source: nil,
            subclasses: [
                .init(medicalCategory: "Dermatological", blurb: "Tretinoin, salicylic acid, topical steroids."),
                .init(medicalCategory: "Ophthalmic", blurb: "Glaucoma drops, eye and ear medications."),
                .init(medicalCategory: "Urological", blurb: "Sildenafil, finasteride, tamsulosin, bladder therapies."),
            ],
        ),
        LibraryFamily(
            id: "med-addiction",
            title: "Addiction Medicine",
            icon: "lifepreserver.fill",
            color: .Family.Common.accent,
            molecule: "morphine",
            source: .medicalCategory("Addiction Medicine"),
        ),
        LibraryFamily(
            id: "med-supplements",
            title: "Vitamins & Supplements",
            icon: "drop.fill",
            color: .Family.Supplement.accent,
            molecule: "ascorbic",
            source: .medicalCategory("Supplement"),
        ),
        LibraryFamily(
            id: "med-other",
            title: "Other Medicines",
            icon: "ellipsis.circle.fill",
            color: .Family.Other.accent,
            molecule: "aspirin",
            source: .medicalCategory("Other"),
        ),
    ]

    /// The ordered family taxonomy. `Common` leads as a friendly entry point;
    /// the rest run from recreational effect-families through clinical classes
    /// to supplements and the research-chemical bucket.
    static let all: [LibraryFamily] = [
        LibraryFamily(
            id: "common",
            title: .commonSubstances,
            icon: "flame.fill",
            // Cool cornflower blue keeps the meta-cards clear of the warm
            // Stimulants orange.
            color: .Family.Common.accent,
            molecule: "caffeine",
            source: .tag("common"),
        ),
        LibraryFamily(
            id: "stimulant",
            title: "Stimulants",
            icon: "bolt.fill",
            color: .Family.Stimulant.accent,
            molecule: "amphetamine",
            source: .category(.stimulant),
        ),
        LibraryFamily(
            id: "empathogen",
            title: "Empathogens",
            icon: "heart.fill",
            color: .Family.Empathogen.accent,
            molecule: "mdma",
            source: .category(.empathogen),
        ),
        LibraryFamily(
            id: "hallucinogen",
            title: "Hallucinogens",
            icon: "eye.fill",
            color: .Family.Hallucinogen.accent,
            molecule: "mescaline",
            source: nil,
            subclasses: [
                .init(category: .psychedelic, blurb: "Serotonergic: LSD, psilocybin, mescaline."),
                .init(category: .dissociative, blurb: "NMDA antagonists: ketamine, DXM, PCP."),
                .init(category: .deliriant, blurb: "Anticholinergic: diphenhydramine, datura, scopolamine."),
                .init(category: .dysdelic, blurb: "κ-opioid agonists: salvia, salvinorin A."),
            ],
        ),
        LibraryFamily(
            id: "cannabinoid",
            title: "Cannabinoids",
            icon: "leaf.fill",
            color: .Family.Cannabinoid.accent,
            molecule: "thc",
            source: .category(.cannabinoid),
        ),
        LibraryFamily(
            id: "opioid",
            title: "Opioids",
            icon: "cross.fill",
            color: .Family.Opioid.accent,
            molecule: "morphine",
            source: .category(.opioid),
            highlightsRisk: true,
        ),
        LibraryFamily(
            id: "sedative",
            title: "Sedatives & Depressants",
            icon: "moon.fill",
            color: .Family.Sedative.accent,
            molecule: "diazepam",
            source: nil,
            subclasses: [
                .init(category: .benzodiazepine, blurb: "GABA-A modulators: diazepam, alprazolam."),
                .init(category: .gabapentinoid, blurb: "α2δ ligands: gabapentin, pregabalin, phenibut."),
                .init(category: .depressant, blurb: "Barbiturates, sedative-hypnotics, and Z-drugs."),
            ],
        ),
        LibraryFamily(
            id: "peptide",
            title: "Peptides",
            icon: "link.circle.fill",
            color: .Family.Peptide.accent,
            molecule: "peptide",
            source: .category(.peptide),
        ),
        LibraryFamily(
            id: "mind",
            title: "Mind & Cognition",
            icon: "brain.fill",
            color: .Family.Mind.accent,
            molecule: "fluoxetine",
            source: nil,
            subclasses: [
                .init(category: .antidepressant, blurb: "SSRIs, SNRIs, and MAOIs."),
                .init(category: .antipsychotic, blurb: "Dopamine antagonists: quetiapine, risperidone."),
                .init(category: .nootropic, blurb: "Racetams, choline, and cognitive aids."),
                .init(category: .ampakine, blurb: "AMPA-receptor positive modulators."),
                .init(category: .eugeroic, blurb: "Wakefulness: modafinil, armodafinil."),
            ],
        ),
        LibraryFamily(
            id: "pharmaceutical",
            title: "Pharmaceuticals",
            icon: "cross.case.fill",
            color: .Family.Pharmaceutical.accent,
            molecule: "aspirin",
            source: nil,
            subclasses: [
                .init(category: .analgesic, blurb: "Non-opioid pain relief: NSAIDs, acetaminophen."),
                .init(category: .antihistamine, blurb: "Allergy and sleep antihistamines."),
                .init(category: .cardiovascular, blurb: "Blood pressure, heart, and cholesterol."),
                .init(category: .antimicrobial, blurb: "Antibiotics, antivirals, and antifungals."),
                .init(category: .gastrointestinal, blurb: "Acid, nausea, and gut motility."),
                .init(category: .respiratory, blurb: "Inhalers, decongestants, and cough medicines."),
                .init(category: .endocrine, blurb: "Hormones, thyroid, and metabolic drugs."),
                .init(category: .immunological, blurb: "Immune modulators and steroids."),
                .init(category: .anticonvulsant, blurb: "Seizure and mood-stabilizing drugs."),
            ],
        ),
        LibraryFamily(
            id: "supplement",
            title: "Supplements",
            icon: "drop.fill",
            color: .Family.Supplement.accent,
            molecule: "ascorbic",
            source: .category(.supplement),
        ),
        LibraryFamily(
            id: "research",
            title: "Research Chemicals",
            icon: "flask.fill",
            color: .Family.Research.accent,
            molecule: "twocb",
            // Tag-driven, not the catch-all category: only compounds flagged
            // `research-chemical` surface here, so medical odd-ones (Naloxone,
            // Naltrexone) that resolve to "Other" stay out.
            source: .tag("research-chemical"),
        ),
        LibraryFamily(
            id: "other",
            title: "Other / Miscellaneous",
            icon: "ellipsis.circle.fill",
            color: .Family.Other.accent,
            molecule: "twocb",
            source: .category(.other),
        ),
    ]
}
