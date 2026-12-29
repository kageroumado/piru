import Foundation

extension InteractionChecker {
    /// The `drug_interactions_pk` rows that name something in `activeEntries`.
    ///
    /// Read in both directions: a row lives on one substance's record and names
    /// the other in free text, and which side got the row is an artifact of which
    /// paper was read, not of which drug is affected. Ketamine's record carries
    /// "clarithromycin"; clarithromycin's record carries nothing.
    ///
    /// Matching resolves each counterpart name through ``SubstanceLibrary`` and
    /// compares canonical names, so an alias on either side still connects. About
    /// a third of the table names a real drug this way; the rest names a *class*
    /// ("CYP3A4 inhibitors", "MAOIs") and matches nothing here by design — an
    /// unresolved name is skipped rather than string-matched, because "SSRIs"
    /// substring-matching a logged SSRI would be the checker inferring a claim the
    /// row does not make. Those rows still render in full on the substance's own
    /// Metabolism Interactions card, which is where a class-named row belongs.
    static func pharmacokineticInteractions(
        _ substanceName: String,
        against activeEntries: [DoseEntry],
    ) -> [PKInteractionFinding] {
        let logged = Dictionary(
            activeEntries.compactMap { entry -> (String, String)? in
                guard let canonical = canonicalName(for: entry.substance) else { return nil }
                return (canonical, entry.substance)
            },
            uniquingKeysWith: { first, _ in first },
        )
        guard !logged.isEmpty, let subject = canonicalName(for: substanceName) else { return [] }

        var findings: [PKInteractionFinding] = []
        var seen: Set<Int64> = []

        func collect(rowsFor owner: String, matching candidates: [String: String]) {
            for hit in SubstanceStore.shared.pkInteractions(forSubstanceName: owner) {
                guard !seen.contains(hit.id) else { continue }
                for name in hit.counterpartNames {
                    guard let resolved = canonicalName(for: name), let loggedName = candidates[resolved] else { continue }
                    seen.insert(hit.id)
                    findings.append(PKInteractionFinding(hit: hit, title: "\(title(for: owner)) + \(title(for: loggedName))"))
                    break
                }
            }
        }

        // The prospective substance's own rows, against everything logged…
        collect(rowsFor: substanceName, matching: logged)
        // …then each logged substance's rows, against the prospective one.
        for entry in activeEntries where entry.substance.lowercased() != substanceName.lowercased() {
            collect(rowsFor: entry.substance, matching: [subject: substanceName])
        }
        return findings
    }

    private static func title(for name: String) -> String {
        SubstanceLibrary.lookup(name)?.displayTitle ?? name
    }

    /// A name resolved to the catalog's canonical spelling, lowercased for
    /// comparison. Nil when the catalog does not carry it — which is the signal to
    /// skip, never to fall back to raw string comparison.
    private static func canonicalName(for name: String) -> String? {
        SubstanceLibrary.lookup(name)?.name.lowercased()
    }
}
