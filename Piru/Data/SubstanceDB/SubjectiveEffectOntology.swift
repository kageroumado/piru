import Foundation
import GRDB
import os

/// One SubFxOnEx concept — a rollup (a top-level group, one per domain) or an
/// atomic effect under a rollup. Read from `subjective_effect_concepts`.
nonisolated struct SubjectiveEffectConcept: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let slug: String
    let domain: String
    let isRollup: Bool
    let parentID: String?
    let definition: String?

    /// Localized display label for UI pickers, check-in chips, and note rows;
    /// falls back to the English vocabulary name for specialist atomic terms.
    var localizedName: String {
        SubjectiveEffectOntology.localizedConceptName(slug: slug, fallback: name)
    }

    /// Localized domain label for rollup subtitles and search group headers.
    var localizedDomain: String {
        SubjectiveEffectOntology.localizedDomain(domain)
    }
}

/// A search hit: the concept plus the alias label that matched, when the match
/// came through an alias rather than the concept's own name.
nonisolated struct SubjectiveEffectHit: Identifiable, Hashable, Sendable {
    let concept: SubjectiveEffectConcept
    let matchedAlias: String?
    var id: String {
        concept.id
    }
}

/// Search hits that share a rollup, so the rollup's name is printed once as a
/// section header. `id` is the rollup's id, or the domain for a concept with
/// no rollup.
nonisolated struct SubjectiveEffectHitGroup: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    var hits: [SubjectiveEffectHit]
}

/// The session-note descriptor vocabulary, loaded once from the bundled DB and
/// held in memory: the rollups, their atomic concepts, and the alias index the
/// chip search runs over. The whole vocabulary is small and costs two queries.
///
/// Loaded lazily on first use, synchronously — the tables are tiny and the
/// first read is on the note sheet's open, where a spinner would cost more
/// than the query. Call ``load()`` early (a `.task`) to pay it off-path.
@MainActor
@Observable
final class SubjectiveEffectOntology {
    static let shared = SubjectiveEffectOntology()

    private(set) var isLoaded = false
    private var rollupList: [SubjectiveEffectConcept] = []
    private var atomicsByParent: [String: [SubjectiveEffectConcept]] = [:]
    private var byID: [String: SubjectiveEffectConcept] = [:]
    private var bySlug: [String: SubjectiveEffectConcept] = [:]
    /// `(normalized label, display label, concept id)`, sorted by label.
    private var aliasIndex: [(normalized: String, label: String, effectID: String)] = []

    /// Every rollup in the release's display order.
    var rollups: [SubjectiveEffectConcept] {
        load()
        return rollupList
    }

    /// The atomic concepts under a rollup, in display order.
    func atomics(under rollup: SubjectiveEffectConcept) -> [SubjectiveEffectConcept] {
        load()
        return atomicsByParent[rollup.id] ?? []
    }

    func concept(id: String) -> SubjectiveEffectConcept? {
        load()
        return byID[id]
    }

    /// Look a concept up by its stable slug — how curated Swift-side shortcuts
    /// (the check-in chip rows) name one, since a slug survives a vocabulary
    /// release that re-mints ids and reads as itself in a diff.
    func concept(slug: String) -> SubjectiveEffectConcept? {
        load()
        return bySlug[slug]
    }

    /// The rollup a concept belongs to (itself, for a rollup).
    func rollup(of concept: SubjectiveEffectConcept) -> SubjectiveEffectConcept? {
        guard let parentID = concept.parentID else { return concept.isRollup ? concept : nil }
        return byID[parentID]
    }

    /// Display name for a stored descriptor id. `nil` when the id no longer
    /// resolves — callers `compactMap` so an unresolved id is dropped from
    /// display rather than printed. Never surface the raw id: a UUID in a note
    /// row or a report reads as a bug, and the note keeps the id for the day
    /// a vocabulary carrying it is loaded again.
    func name(for id: String) -> String? {
        concept(id: id)?.name
    }

    /// Localized display name for a stored descriptor id, for UI display.
    func localizedName(for id: String) -> String? {
        concept(id: id)?.localizedName
    }

    /// Localized label for a SubFxOnEx domain slug (all 21 domains).
    nonisolated static func localizedDomain(_ domain: String) -> String {
        switch domain {
        case "auditory": String(localized: "auditory", comment: "Subjective effect domain")
        case "cognitive": String(localized: "cognitive", comment: "Subjective effect domain")
        case "emotional": String(localized: "emotional", comment: "Subjective effect domain")
        case "gastrointestinal": String(localized: "gastrointestinal", comment: "Subjective effect domain")
        case "gustatory": String(localized: "gustatory", comment: "Subjective effect domain")
        case "interoceptive": String(localized: "interoceptive", comment: "Subjective effect domain")
        case "motor": String(localized: "motor", comment: "Subjective effect domain")
        case "olfactory": String(localized: "olfactory", comment: "Subjective effect domain")
        case "selfhood": String(localized: "selfhood", comment: "Subjective effect domain")
        case "sexual": String(localized: "sexual", comment: "Subjective effect domain")
        case "sleep": String(localized: "sleep", comment: "Subjective effect domain")
        case "social": String(localized: "social", comment: "Subjective effect domain")
        case "somatic": String(localized: "somatic", comment: "Subjective effect domain")
        case "spatial": String(localized: "spatial", comment: "Subjective effect domain")
        case "spiritual": String(localized: "spiritual", comment: "Subjective effect domain")
        case "synesthetic": String(localized: "synesthetic", comment: "Subjective effect domain")
        case "tactile": String(localized: "tactile", comment: "Subjective effect domain")
        case "temporal": String(localized: "temporal", comment: "Subjective effect domain")
        case "vestibular": String(localized: "vestibular", comment: "Subjective effect domain")
        case "visual": String(localized: "visual", comment: "Subjective effect domain")
        case "world-experience": String(localized: "world-experience", comment: "Subjective effect domain")
        default: domain
        }
    }

    /// Localized label for every SubFxOnEx rollup category (21) and every
    /// curated check-in highlight and side-effect chip (49). Specialist atomic
    /// descriptors not listed here fall back to their vocabulary name.
    nonisolated static func localizedConceptName(slug: String, fallback: String) -> String {
        switch slug {
        // MARK: Rollup categories (21)

        case "visual-distortions": String(localized: "visual distortions", comment: "Subjective effect category")
        case "auditory-distortions": String(localized: "auditory distortions", comment: "Subjective effect category")
        case "olfactory-change": String(localized: "olfactory change", comment: "Subjective effect category")
        case "gustatory-change": String(localized: "gustatory change", comment: "Subjective effect category")
        case "synesthetic-change": String(localized: "synesthetic change", comment: "Subjective effect category")
        case "vestibular-change": String(localized: "vestibular change", comment: "Subjective effect category")
        case "body-awareness-change": String(localized: "body awareness change", comment: "Subjective effect category")
        case "body-load": String(localized: "body load", comment: "Subjective effect category")
        case "motor-change": String(localized: "motor change", comment: "Subjective effect category")
        case "gastrointestinal-effects": String(localized: "gastrointestinal effects", comment: "Subjective effect category")
        case "emotional-change": String(localized: "emotional change", comment: "Subjective effect category")
        case "cognitive-change": String(localized: "cognitive change", comment: "Subjective effect category")
        case "time-distortion": String(localized: "time distortion", comment: "Subjective effect category")
        case "spatial-change": String(localized: "spatial change", comment: "Subjective effect category")
        case "world-experience-change": String(localized: "world-experience change", comment: "Subjective effect category")
        case "selfhood-change": String(localized: "selfhood change", comment: "Subjective effect category")
        case "spiritual-experience": String(localized: "spiritual experience", comment: "Subjective effect category")
        case "social-change": String(localized: "social change", comment: "Subjective effect category")
        case "tactile-change": String(localized: "tactile change", comment: "Subjective effect category")
        case "sexual-change": String(localized: "sexual change", comment: "Subjective effect category")
        case "sleep-disturbance": String(localized: "sleep disturbance", comment: "Subjective effect category")

        // MARK: Check-in highlights & side effects (49)
        case "amnesia": String(localized: "amnesia", comment: "Check-in effect descriptor")
        case "anxiety": String(localized: "anxiety", comment: "Check-in effect descriptor")
        case "anxiety-relief": String(localized: "anxiety relief", comment: "Check-in effect descriptor")
        case "awe": String(localized: "awe", comment: "Check-in effect descriptor")
        case "blurred-vision": String(localized: "blurred vision", comment: "Check-in effect descriptor")
        case "bruxism": String(localized: "bruxism", comment: "Check-in effect descriptor")
        case "calmness": String(localized: "calmness", comment: "Check-in effect descriptor")
        case "complex-visual-hallucination": String(localized: "complex visual hallucination", comment: "Check-in effect descriptor")
        case "confusion": String(localized: "confusion", comment: "Check-in effect descriptor")
        case "constipation": String(localized: "constipation", comment: "Check-in effect descriptor")
        case "derealization": String(localized: "derealization", comment: "Check-in effect descriptor")
        case "difficulty-falling-asleep": String(localized: "difficulty falling asleep", comment: "Check-in effect descriptor")
        case "dizziness": String(localized: "dizziness", comment: "Check-in effect descriptor")
        case "drowsiness": String(localized: "drowsiness", comment: "Check-in effect descriptor")
        case "dry-mouth": String(localized: "dry mouth", comment: "Check-in effect descriptor")
        case "dysphoria": String(localized: "dysphoria", comment: "Check-in effect descriptor")
        case "ego-dissolution": String(localized: "ego dissolution", comment: "Check-in effect descriptor")
        case "emotional-warmth": String(localized: "emotional warmth", comment: "Check-in effect descriptor")
        case "empathy-enhancement": String(localized: "empathy enhancement", comment: "Check-in effect descriptor")
        case "euphoria": String(localized: "euphoria", comment: "Check-in effect descriptor")
        case "geometric-imagery": String(localized: "geometric imagery", comment: "Check-in effect descriptor")
        case "impaired-balance": String(localized: "impaired balance", comment: "Check-in effect descriptor")
        case "incoordination": String(localized: "incoordination", comment: "Check-in effect descriptor")
        case "increased-appetite": String(localized: "increased appetite", comment: "Check-in effect descriptor")
        case "increased-focus": String(localized: "increased focus", comment: "Check-in effect descriptor")
        case "irritability": String(localized: "irritability", comment: "Check-in effect descriptor")
        case "itching": String(localized: "itching", comment: "Check-in effect descriptor")
        case "jaw-tension": String(localized: "jaw tension", comment: "Check-in effect descriptor")
        case "loss-of-appetite": String(localized: "loss of appetite", comment: "Check-in effect descriptor")
        case "memory-impairment": String(localized: "memory impairment", comment: "Check-in effect descriptor")
        case "motivation-enhancement": String(localized: "motivation enhancement", comment: "Check-in effect descriptor")
        case "muscle-relaxation": String(localized: "muscle relaxation", comment: "Check-in effect descriptor")
        case "muscle-tension": String(localized: "muscle tension", comment: "Check-in effect descriptor")
        case "nausea": String(localized: "nausea", comment: "Check-in effect descriptor")
        case "nystagmus": String(localized: "nystagmus", comment: "Check-in effect descriptor")
        case "pain-relief": String(localized: "pain relief", comment: "Check-in effect descriptor")
        case "palpitations": String(localized: "palpitations", comment: "Check-in effect descriptor")
        case "paranoia": String(localized: "paranoia", comment: "Check-in effect descriptor")
        case "physical-comfort": String(localized: "physical comfort", comment: "Check-in effect descriptor")
        case "restlessness": String(localized: "restlessness", comment: "Check-in effect descriptor")
        case "sedation": String(localized: "sedation", comment: "Check-in effect descriptor")
        case "social-openness": String(localized: "social openness", comment: "Check-in effect descriptor")
        case "talkativeness": String(localized: "talkativeness", comment: "Check-in effect descriptor")
        case "temperature-fluctuation": String(localized: "temperature fluctuation", comment: "Check-in effect descriptor")
        case "time-dilation": String(localized: "time dilation", comment: "Check-in effect descriptor")
        case "tremor": String(localized: "tremor", comment: "Check-in effect descriptor")
        case "urinary-retention": String(localized: "urinary retention", comment: "Check-in effect descriptor")
        case "vomiting": String(localized: "vomiting", comment: "Check-in effect descriptor")
        case "warmth": String(localized: "warmth", comment: "Check-in effect descriptor")
        default: fallback
        }
    }

    /// Rank concepts for a chip-search query: exact name, name prefix, alias
    /// prefix, name contains, alias contains. Rollups are searchable too (they
    /// are legitimate descriptors — "body load" is a chip of its own).
    func search(_ query: String, limit: Int = 30) -> [SubjectiveEffectHit] {
        load()
        let q = Self.normalize(query)
        guard !q.isEmpty else { return [] }
        var scored: [String: (score: Int, alias: String?)] = [:]
        func consider(_ id: String, score: Int, alias: String?) {
            if let current = scored[id], current.score <= score { return }
            scored[id] = (score, alias)
        }
        for concept in byID.values {
            let localized = Self.normalize(concept.localizedName)
            let english = Self.normalize(concept.name)
            for candidate in localized == english ? [english] : [localized, english] {
                if candidate == q {
                    consider(concept.id, score: 0, alias: nil)
                } else if candidate.hasPrefix(q) {
                    consider(concept.id, score: 1, alias: nil)
                } else if candidate.contains(q) {
                    consider(concept.id, score: 3, alias: nil)
                }
            }
        }
        for alias in aliasIndex {
            if alias.normalized.hasPrefix(q) {
                consider(alias.effectID, score: 2, alias: alias.label)
            } else if alias.normalized.contains(q) {
                consider(alias.effectID, score: 4, alias: alias.label)
            }
        }
        return scored
            .compactMap { id, entry -> (SubjectiveEffectHit, Int)? in
                guard let concept = byID[id] else { return nil }
                return (SubjectiveEffectHit(concept: concept, matchedAlias: entry.alias), entry.score)
            }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                return lhs.0.concept.name < rhs.0.concept.name
            }
            .prefix(limit)
            .map(\.0)
    }

    /// ``search(_:limit:)`` grouped under each hit's rollup. Groups keep the
    /// rank order of their best hit, and hits keep their rank within a group.
    func searchGrouped(_ query: String, limit: Int = 30) -> [SubjectiveEffectHitGroup] {
        var groups: [SubjectiveEffectHitGroup] = []
        var indexByKey: [String: Int] = [:]
        for hit in search(query, limit: limit) {
            let parent = rollup(of: hit.concept)
            let key = parent?.id ?? hit.concept.domain
            if let index = indexByKey[key] {
                groups[index].hits.append(hit)
            } else {
                indexByKey[key] = groups.count
                let title = parent?.localizedName ?? Self.localizedDomain(hit.concept.domain)
                groups.append(SubjectiveEffectHitGroup(id: key, title: title, hits: [hit]))
            }
        }
        return groups
    }

    /// The release's label normalization (`subfxonex-normalization-v1`): NFKD,
    /// combining marks stripped, lowercase, every dash to ASCII `-`, underscores
    /// to spaces, whitespace collapsed. Applied to queries so a typed
    /// "Closed–eye" matches the stored "closed-eye".
    nonisolated static func normalize(_ raw: String) -> String {
        var s = raw.decomposedStringWithCompatibilityMapping
        s = s.unicodeScalars.filter { !$0.properties.isDiacritic }.map { String($0) }.joined()
        // Greek letters are spelled out before lowercasing, or Δ would become δ.
        for (symbol, word) in [("Δ", "delta"), ("δ", "delta"), ("α", "alpha"), ("β", "beta")] {
            s = s.replacingOccurrences(of: symbol, with: word)
        }
        s = s.lowercased()
        for dash in ["‐", "‑", "‒", "–", "—", "―", "−"] {
            s = s.replacingOccurrences(of: dash, with: "-")
        }
        s = s.replacingOccurrences(of: "_", with: " ")
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Load

    /// Read both tables once. A database without them loads as empty rather
    /// than failing.
    func load() {
        guard !isLoaded else { return }
        isLoaded = true
        do {
            let (concepts, aliases) = try SubstanceStore.shared.substancesDB.read { db -> ([SubjectiveEffectConcept], [(String, String, String)]) in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT id, name, slug, domain, kind, parent_id, definition
                      FROM subjective_effect_concepts
                     ORDER BY position, name
                """)
                let concepts = rows.map { row in
                    SubjectiveEffectConcept(
                        id: row["id"], name: row["name"], slug: row["slug"], domain: row["domain"],
                        isRollup: (row["kind"] as String) == "rollup",
                        parentID: row["parent_id"], definition: row["definition"],
                    )
                }
                let aliasRows = try Row.fetchAll(db, sql: """
                    SELECT normalized_label, label, effect_id
                      FROM subjective_effect_concept_aliases
                     ORDER BY normalized_label
                """)
                let aliases = aliasRows.map { ($0["normalized_label"] as String, $0["label"] as String, $0["effect_id"] as String) }
                return (concepts, aliases)
            }
            byID = Dictionary(concepts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            bySlug = Dictionary(concepts.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
            rollupList = concepts.filter(\.isRollup)
            atomicsByParent = Dictionary(grouping: concepts.filter { !$0.isRollup && $0.parentID != nil }, by: { $0.parentID! })
            aliasIndex = aliases.map { (normalized: $0.0, label: $0.1, effectID: $0.2) }
        } catch {
            Logger.subjectiveEffects.error("Subjective-effect vocabulary unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }
}
