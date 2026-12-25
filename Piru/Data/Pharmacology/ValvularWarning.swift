import Foundation

/// The heart-valve warning: the substance, or the class it belongs to, activates
/// the 5-HT2B receptor, the mechanism of drug-induced valvular heart disease.
///
/// Three independent bases, any one sufficient. The substance's own binding
/// rows decide it when they engage the receptor (``engagesAntitarget(_:)``). An
/// active metabolite's rows decide it for a parent that is weak itself:
/// fenfluramine binds 5-HT2B at ~4 µM, and norfenfluramine, which it is cleared
/// to, is the agonist that damaged valves. A class declaration reaches the
/// members that were never assayed, which is most of every class that carries
/// the risk. Shown on the substance page at every detail level, whether or not
/// the substance has transporter data.
struct ValvularWarning: Hashable {
    /// The `class_warnings.kind` this warning reads.
    static let kind = "valvulopathy-5ht2b"

    /// A cited primary study backing this warning, from an engaging 5-HT2B
    /// binding row (direct or metabolite) or a class-level declaration.
    struct Reference: Identifiable, Hashable {
        let id: String
        let title: String?
        let citation: RowCitation
    }

    /// The substance's own binding rows engage 5-HT2B.
    let engagedByBindings: Bool
    /// The first active metabolite (by name) whose own rows engage 5-HT2B.
    let engagingMetabolite: String?
    /// The class declaration that reaches this substance, when one does.
    let declaringClass: ClassWarning?
    /// Deduplicated primary references supporting this warning: engaging binding
    /// citations first, followed by class-declaration citations.
    let references: [Reference]

    /// `nil` unless at least one basis holds.
    static func resolve(
        bindings: [BindingHit],
        metabolites: [MetaboliteBindings] = [],
        classWarnings: [ClassWarning],
    ) -> ValvularWarning? {
        let directHits = engagingBindings(bindings)
        let engaged = !directHits.isEmpty
        // A parent that directly antagonizes 5-HT2B blocks activation by its
        // metabolite (e.g., trazodone blocks mCPP at 5-HT2B; Rothman 2000).
        let blockedByParent = !engaged && antagonizesAntitarget(bindings)
        let engagingMet = blockedByParent
            ? nil
            : metabolites.first { engagesAntitarget($0.bindings) }
        let metabolite = engagingMet?.name
        let declaring = blockedByParent ? nil : classWarnings.first { $0.kind == kind }
        guard engaged || metabolite != nil || declaring != nil else { return nil }

        let bindingHits = engaged ? directHits : (engagingMet.map { engagingBindings($0.bindings) } ?? [])
        let references = mergeReferences(bindingHits: bindingHits, classReferences: declaring?.references ?? [])
        return ValvularWarning(
            engagedByBindings: engaged,
            engagingMetabolite: metabolite,
            declaringClass: declaring,
            references: references,
        )
    }

    /// Whether the bindings engage 5-HT2B strongly enough for the warning.
    ///
    /// **Partial agonism counts.** Pergolide, cabergoline and norfenfluramine are partial agonists at
    /// this receptor and are precisely the drugs that caused valvular fibrosis; reading only `agonist`
    /// missed 25B-NBOMe and 25C-NBOMe at Kᵢ 0.5 and 1.1 nM. Antagonists never count — cariprazine,
    /// phentermine, trazodone and viloxazine block the receptor.
    ///
    /// **Potency counts too**, on the app's own ``ReceptorStrength`` bands, at moderate or better.
    /// Without that floor 4-fluoroamphetamine qualifies on a 14.4 µM EC₅₀ — three orders of magnitude
    /// above any dose — and a heart-valve warning that appears on anything ever assayed at 5-HT2B
    /// teaches the reader to ignore it. A row with no measurement falls back to its curated
    /// ``BindingHit/affinityTier``, so a hand-graded row still speaks; a row with neither says nothing.
    static func engagesAntitarget(_ bindings: [BindingHit]) -> Bool {
        !engagingBindings(bindings).isEmpty
    }

    /// Whether the substance itself potently antagonizes 5-HT2B (moderate tier
    /// or stronger), blocking metabolite-mediated activation (Rothman 2000).
    static func antagonizesAntitarget(_ bindings: [BindingHit]) -> Bool {
        bindings.contains { hit in
            guard hit.target.uppercased().hasPrefix("5-HT2B"),
                  hit.action == "antagonist" || hit.action == "inverseAgonist" else { return false }
            let tier = ReceptorStrength.tier(kiNm: hit.kiNm, ec50Nm: hit.ec50Nm, ic50Nm: hit.ic50Nm)
                ?? hit.affinityTier
            return (tier ?? 0) >= 2
        }
    }

    private static func engagingBindings(_ bindings: [BindingHit]) -> [BindingHit] {
        bindings.filter { hit in
            guard hit.target.uppercased().hasPrefix("5-HT2B"),
                  hit.action == "agonist" || hit.action == "partialAgonist" else { return false }
            let tier = ReceptorStrength.tier(kiNm: hit.kiNm, ec50Nm: hit.ec50Nm, ic50Nm: hit.ic50Nm)
                ?? hit.affinityTier
            return (tier ?? 0) >= 2
        }
    }

    private static func mergeReferences(
        bindingHits: [BindingHit],
        classReferences: [ClassContext.Reference],
    ) -> [Reference] {
        var order: [String] = []
        var byKey: [String: Reference] = [:]

        func append(title: String?, citation: RowCitation?) {
            guard let citation else { return }
            let key = dedupKey(for: citation)
            let cleanedTitle = title.flatMap { $0.isEmpty ? nil : $0 }
            if let existing = byKey[key] {
                if existing.title == nil, let cleanedTitle {
                    byKey[key] = Reference(id: key, title: cleanedTitle, citation: existing.citation)
                }
                return
            }
            order.append(key)
            byKey[key] = Reference(id: key, title: cleanedTitle, citation: citation)
        }

        for hit in bindingHits {
            append(title: hit.citationTitle, citation: hit.citation)
        }
        for ref in classReferences {
            append(title: ref.title, citation: ref.citation)
        }
        return order.compactMap { byKey[$0] }
    }

    private static func dedupKey(for citation: RowCitation) -> String {
        if let doi = citation.doi?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !doi.isEmpty {
            return "doi:\(doi)"
        }
        if let pmid = citation.pmid {
            return "pmid:\(pmid)"
        }
        return "url:\(citation.url ?? "")"
    }
}
