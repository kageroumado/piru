import Foundation
import SwiftData
import WidgetKit

/// Propagates renames of user-defined substances, custom meds, and combination
/// products across past journal entries and related records while preserving
/// every logged dose's original amount, unit, and strength.
@MainActor
enum CustomSubstanceRenameService {
    /// Counts of records updated by a rename pass.
    struct Outcome: Equatable {
        var dosesRenamed = 0
        var combinationDosesRenamed = 0
        var dailyItemsRenamed = 0
        var occurrencesRenamed = 0
        var inventoryItemsRenamed = 0
        var favoritesRenamed = 0
        var colorsRenamed = 0
        var unitPresetsRenamed = 0
        var quickLogDosesRenamed = 0
        var componentsRenamed = 0
    }

    /// Renames a combination or liquid product across past `DoseEntry` rows
    /// (`combinationName`, plus single-entry doses logged directly under the
    /// product's own name with no catalog `substanceUID`), scheduled meds,
    /// occurrences, favorites, inventory, colors, and custom unit presets.
    /// Logged amounts, units, and strengths are preserved verbatim.
    @discardableResult
    static func renameProduct(
        from oldName: String,
        to newName: String,
        in context: ModelContext,
        notify: Bool = true,
    ) -> Outcome {
        propagate(from: oldName, to: newName, in: context, notify: notify)
    }

    /// Renames a net-new custom substance or hand-typed custom med across past
    /// `DoseEntry` rows (never touching entries carrying a catalog
    /// `substanceUID`), scheduled meds, occurrences, inventory, favorites,
    /// colors, custom unit presets, and any combination-product components that
    /// name it. Logged amounts, units, and strengths are preserved verbatim.
    @discardableResult
    static func renameCustomSubstance(
        from oldName: String,
        to newName: String,
        in context: ModelContext,
        customStore: CustomSubstanceStore? = nil,
        notify: Bool = true,
    ) -> Outcome {
        let oldTrimmed = oldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldTrimmed.isEmpty, !newTrimmed.isEmpty, oldTrimmed != newTrimmed else {
            return Outcome()
        }
        guard SubstanceStore.shared.timelineRow(oldTrimmed) == nil else {
            return Outcome()
        }
        var outcome = propagate(from: oldTrimmed, to: newTrimmed, in: context, notify: notify)
        if let customStore {
            outcome.componentsRenamed = renameComponents(from: oldTrimmed, to: newTrimmed, in: customStore)
        }
        return outcome
    }

    // MARK: - Propagation

    private static func propagate(
        from oldName: String,
        to newName: String,
        in context: ModelContext,
        notify: Bool,
    ) -> Outcome {
        let oldTrimmed = oldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldTrimmed.isEmpty, !newTrimmed.isEmpty, oldTrimmed != newTrimmed else {
            return Outcome()
        }

        let oldIsCatalog = SubstanceStore.shared.timelineRow(oldTrimmed) != nil
        var outcome = Outcome()

        // 1. Past journal entries: rewrite substance (for non-catalog custom
        //    doses) and combinationName (for product doses), keeping logged
        //    amount, unit, volume, and concentration untouched.
        let doses = (try? context.fetch(FetchDescriptor<DoseEntry>())) ?? []
        for entry in doses {
            if let combo = entry.combinationName, combo.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                entry.combinationName = newTrimmed
                outcome.combinationDosesRenamed += 1
            }
            if !oldIsCatalog,
               entry.substanceUID == nil,
               entry.substance.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                entry.substance = newTrimmed
                if let snapshot = entry.displayNameSnapshot,
                   snapshot.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                    entry.displayNameSnapshot = newTrimmed
                }
                if let product = entry.productName,
                   product.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                    entry.productName = newTrimmed
                }
                outcome.dosesRenamed += 1
            }
        }

        // 2. Scheduled meds referencing the old name (non-catalog only).
        let dailyItems = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
        for item in dailyItems where item.substanceUID == nil
            && item.substance.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
            item.substance = newTrimmed
            if let product = item.productName,
               product.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                item.productName = newTrimmed
            }
            outcome.dailyItemsRenamed += 1
        }

        // 3. Routine occurrences (avoiding duplicate natural keys).
        let occurrences = (try? context.fetch(FetchDescriptor<RoutineOccurrence>())) ?? []
        var occupiedOccurrenceKeys = Set(
            occurrences
                .filter { $0.substanceUID != nil || $0.substance.caseInsensitiveCompare(oldTrimmed) != .orderedSame }
                .map { occurrenceKey($0, substance: $0.substance) },
        )
        for occurrence in occurrences where occurrence.substanceUID == nil
            && occurrence.substance.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
            let targetKey = occurrenceKey(occurrence, substance: newTrimmed)
            guard occupiedOccurrenceKeys.insert(targetKey).inserted else { continue }
            occurrence.substance = newTrimmed
            outcome.occurrencesRenamed += 1
        }

        if !oldIsCatalog {
            // 4. Inventory items tracking this custom substance/product.
            let inventoryItems = (try? context.fetch(FetchDescriptor<InventoryItem>())) ?? []
            for item in inventoryItems where item.substance.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                item.substance = newTrimmed
                if let snapshot = item.displayNameSnapshot,
                   snapshot.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                    item.displayNameSnapshot = newTrimmed
                }
                if let product = item.productName,
                   product.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                    item.productName = newTrimmed
                }
                outcome.inventoryItemsRenamed += 1
            }

            // 5. Favorites (`@Attribute(.unique)` on `substance`).
            let favorites = (try? context.fetch(FetchDescriptor<FavoriteSubstance>())) ?? []
            for favorite in favorites where favorite.substanceUID == nil
                && favorite.substance.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                let targetExists = favorites.contains {
                    $0.persistentModelID != favorite.persistentModelID
                        && $0.substance.caseInsensitiveCompare(newTrimmed) == .orderedSame
                }
                if targetExists {
                    context.delete(favorite)
                } else {
                    favorite.substance = newTrimmed
                    if let product = favorite.productName,
                       product.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                        favorite.productName = newTrimmed
                    }
                    outcome.favoritesRenamed += 1
                }
            }

            // 6. Substance colors (`@Attribute(.unique)` on `substance`).
            let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
            for color in colors where color.substance.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                let targetExists = colors.contains {
                    $0.persistentModelID != color.persistentModelID
                        && $0.substance.caseInsensitiveCompare(newTrimmed) == .orderedSame
                }
                if !targetExists {
                    color.substance = newTrimmed
                    outcome.colorsRenamed += 1
                }
            }

            // 7. Custom unit presets scoped to this custom substance.
            let presets = (try? context.fetch(FetchDescriptor<CustomUnitPreset>())) ?? []
            var occupiedPresetKeys = Set(
                presets
                    .filter { $0.substanceName.caseInsensitiveCompare(oldTrimmed) != .orderedSame }
                    .map { "\($0.substanceName.lowercased())|\($0.label.lowercased())" },
            )
            for preset in presets where preset.substanceName.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                let targetKey = "\(newTrimmed.lowercased())|\(preset.label.lowercased())"
                if occupiedPresetKeys.insert(targetKey).inserted {
                    preset.substanceName = newTrimmed.lowercased()
                    outcome.unitPresetsRenamed += 1
                } else {
                    context.delete(preset)
                }
            }

            // 8. Curated Quick Log recent chips for this custom substance.
            let quickLogDoses = (try? context.fetch(FetchDescriptor<QuickLogDose>())) ?? []
            var occupiedQuickLogKeys = Set(
                quickLogDoses
                    .filter {
                        $0.substanceUID != nil
                            || $0.substance.caseInsensitiveCompare(oldTrimmed) != .orderedSame
                    }
                    .map(\.key),
            )
            for dose in quickLogDoses where dose.substanceUID == nil
                && dose.substance.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                let targetKey = QuickLogDose.makeKey(
                    substance: newTrimmed,
                    route: dose.route,
                    amount: dose.amount,
                    unit: dose.unit,
                    substanceUID: dose.substanceUID,
                    isomer: dose.isomer,
                    releaseForm: dose.releaseForm,
                    saltForm: dose.saltForm,
                    volumeML: dose.volumeML,
                    abv: dose.abv,
                    drinkName: dose.drinkName,
                )
                if occupiedQuickLogKeys.insert(targetKey).inserted {
                    dose.substance = newTrimmed
                    if let product = dose.productName,
                       product.caseInsensitiveCompare(oldTrimmed) == .orderedSame {
                        dose.productName = newTrimmed
                    }
                    outcome.quickLogDosesRenamed += 1
                } else {
                    context.delete(dose)
                }
            }
            var suppressed = QuickLogManager.suppressedRecents
            if suppressed.remove(oldTrimmed.lowercased()) != nil {
                suppressed.insert(newTrimmed.lowercased())
                QuickLogManager.suppressedRecents = suppressed
            }
        }

        context.saveOrLog("rename custom substance")

        if outcome.inventoryItemsRenamed > 0 {
            InventoryService.recompute(forSubstances: [newTrimmed], in: context, notify: false)
        }
        // A renamed row carries a name no write path met: the new name may
        // already be stocked (the identity merge folds the two) or have no color
        // row (the color mint gives it one).
        if outcome.inventoryItemsRenamed + outcome.dosesRenamed + outcome.dailyItemsRenamed > 0 {
            LaunchPassGate.recordArrivals()
        }
        if outcome.unitPresetsRenamed > 0 {
            CustomUnitStore.shared.reloadIfBound(to: context)
        }
        DayResolveCache.shared.clear()
        let updatedColors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        ActiveSessionManager.shared.renameSubstance(from: oldTrimmed, to: newTrimmed, allColors: updatedColors)
        DoseLogService.shared.changed()
        if notify {
            WidgetCenter.shared.reloadAllTimelines()
        }
        return outcome
    }

    /// A routine occurrence's natural key with its substance written as `substance`: two rows
    /// with one key would be one occurrence counted twice.
    static func occurrenceKey(_ occurrence: RoutineOccurrence, substance: String) -> String {
        let daySeconds = Int64(occurrence.dueDay.timeIntervalSince1970.rounded())
        let slot = occurrence.slotMinutes.map(String.init) ?? ""
        return "\(occurrence.routineName)\u{1F}\(substance.lowercased())\u{1F}\(occurrence.routeRaw)\u{1F}\(daySeconds)\u{1F}\(slot)"
    }

    private static func renameComponents(from oldName: String, to newName: String, in store: CustomSubstanceStore) -> Int {
        var updatedCount = 0
        for var entry in store.all {
            guard var components = entry.components, !components.isEmpty else { continue }
            var modified = false
            for index in components.indices
                where components[index].substance.caseInsensitiveCompare(oldName) == .orderedSame {
                components[index].substance = newName
                modified = true
                updatedCount += 1
            }
            if modified {
                entry.components = components
                store.update(entry)
            }
        }
        return updatedCount
    }
}
