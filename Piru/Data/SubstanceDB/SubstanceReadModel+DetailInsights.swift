import Foundation
import GRDB
import os

extension SubstanceReadModel {
    /// Load visual detail insights for `substance` in a single GRDB read transaction.
    func detailInsights(for substance: Substance, substanceID: Int64) -> SubstanceDetailInsights {
        do {
            return try db.read { db in
                let subID = Int(substanceID)
                let formulations = DetailKineticsReads.loadFormulations(db: db, substanceID: subID)
                let foodEffects = DetailKineticsReads.loadFoodEffects(db: db, substanceID: subID)
                let pkRoutes = DetailKineticsReads.loadPKRoutes(db: db, substanceID: subID)
                let halfLifeMin = DetailKineticsReads.loadPrimaryHalfLifeMinutes(db: db, substanceID: subID, pkRoutes: pkRoutes)
                let metabolites = DetailMetaboliteReads.loadMetabolites(db: db, substanceID: subID)
                let bodyCollisions = MixCollisionReads.loadBodyCollisions(db: db, substanceID: subID, substance: substance)
                let coRiskByDrug = EnzymeHubReads.buildCoRiskIndex(db: db, substanceID: subID, collisions: bodyCollisions)
                let enzymeHubs = EnzymeHubReads.loadEnzymeHubs(
                    db: db,
                    substanceID: subID,
                    substanceName: substance.name,
                    coRiskByDrug: coRiskByDrug,
                )
                let targetResult = ReceptorTargetReads.loadUnifiedTargets(
                    db: db,
                    substanceID: subID,
                    substanceName: substance.name,
                    mechanismHeadline: substance.mechanismOfAction?.summary,
                )
                let offTargets = ReceptorTargetReads.loadOffTargets(db: db, substanceID: subID)
                let regulatorySummary = Self.loadRegulatorySummary(db: db, substanceID: subID, substance: substance)
                let isNonlinear = DetailKineticsReads.isNonlinearKinetics(db: db, substanceID: subID, substanceName: substance.name)

                return SubstanceDetailInsights(
                    formulations: formulations,
                    foodEffects: foodEffects,
                    pkRoutes: pkRoutes,
                    halfLifeMinutes: halfLifeMin,
                    isNonlinearClearance: isNonlinear,
                    activeMetabolites: metabolites.filter { $0.isActive || $0.combinationTrigger != nil },
                    inactiveMetabolites: metabolites.filter { !$0.isActive && $0.combinationTrigger == nil },
                    enzymeHubs: enzymeHubs,
                    bodyCollisions: bodyCollisions,
                    targets: targetResult.primary,
                    downstreamTargets: targetResult.downstream,
                    offTargets: offTargets,
                    regulatorySummary: regulatorySummary,
                )
            }
        } catch {
            Logger.substanceStore.error("detailInsights failed: \(error.localizedDescription, privacy: .public)")
            return .empty
        }
    }

    static func loadRegulatorySummary(
        db: Database,
        substanceID: Int,
        substance: Substance,
        regionCode: String? = Locale.current.region?.identifier,
    ) -> String? {
        if (try? db.tableExists("substance_regulatory")) == true {
            let sid = Int64(substanceID)
            let localCode = regionCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if let localCode, !localCode.isEmpty,
               let localEntry = try? SubstanceReadModel.regulatoryEntry(db: db, substanceID: sid, countryCode: localCode) {
                if let badge = localEntry.shortBadge {
                    return badge
                }
            } else if localCode != "US",
                      let usEntry = try? SubstanceReadModel.regulatoryEntry(db: db, substanceID: sid, countryCode: "US"),
                      let badge = usEntry.shortBadge {
                return badge
            }
        }
        if substance.displayClass == .otc { return "OTC" }
        if substance.isApprovedMedicine { return "Rx" }
        return nil
    }
}

extension SubstanceStore {
    func detailInsights(for substance: Substance) -> SubstanceDetailInsights {
        guard let substanceID = substanceID(forNameOrAlias: substance.name) else { return .empty }
        return reader.detailInsights(for: substance, substanceID: substanceID)
    }
}
