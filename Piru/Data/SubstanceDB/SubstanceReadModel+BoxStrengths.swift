import Foundation
import GRDB

/// The strengths one boxed medication is sold in, as its label prints them.
nonisolated struct BoxStrengths: Equatable {
    let amounts: [Double]
    let unit: String
}

extension SubstanceReadModel {
    /// The registry's strength strings for the tablets and capsules sold under
    /// `brand` in `country`, as read.
    func codedStrengths(brand: String, substance: String, country: String) -> [String] {
        (try? db.read { db in
            try String.fetchAll(db, sql: """
            SELECT DISTINCT cp.strength
              FROM coded_products cp
              JOIN substances s ON s.id = cp.substance_id
             WHERE s.canonical_name = ? AND cp.country = ? AND cp.strength IS NOT NULL
               AND (cp.brand = ? COLLATE NOCASE OR cp.brand LIKE ? || ' %')
               AND cp.route IN ('ORAL', 'orale')
               AND (cp.form LIKE '%tablet%' OR cp.form LIKE '%capsule%' OR cp.form LIKE '%comprim%' OR cp.form LIKE '%lule%')
            """, arguments: [substance, country, brand, brand])
        }) ?? []
    }
}

extension SubstanceStore {
    /// The strengths `brand` comes in: the ones on record for the product, cut
    /// to those sold in `region` when its registry lists them, else the
    /// registry's own. `nil` when neither says.
    func boxStrengths(brand: String, substance: String, region: String?) -> BoxStrengths? {
        let coded = region.flatMap {
            Self.boxStrengths(coded: reader.codedStrengths(brand: brand, substance: substance, country: $0))
        }
        guard let known = productStrengths(forProduct: brand)?.strengths, !known.isEmpty else { return coded }
        guard let coded, coded.unit == "mg" else { return BoxStrengths(amounts: known, unit: "mg") }
        let sold = known.filter(coded.amounts.contains)
        return BoxStrengths(amounts: sold.isEmpty ? known : sold, unit: "mg")
    }

    /// Registry strings as label strengths. A registry that lists the weight of
    /// the salt ("27,977 mg" for a 25 mg capsule) names no strength a person
    /// would recognize, so one such value rejects the list.
    static func boxStrengths(coded: [String]) -> BoxStrengths? {
        var byUnit: [String: Set<Double>] = [:]
        for raw in coded {
            let text = raw.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "microgrammes", with: "µg")
            // One piece only: "20 mg/mL" is a solution.
            guard !text.contains("/") || text.hasSuffix("/1") else { continue }
            guard let strength = LabelMatcher.parseStrength(text) else { continue }
            guard (strength.amount * 10).rounded() == strength.amount * 10 else { return nil }
            byUnit[strength.unit, default: []].insert(strength.amount)
        }
        guard let (unit, amounts) = byUnit.max(by: { $0.value.count < $1.value.count }) else { return nil }
        return BoxStrengths(amounts: amounts.sorted(), unit: unit)
    }
}
