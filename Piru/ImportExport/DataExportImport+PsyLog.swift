import Foundation
import SwiftData

// MARK: - PsyLog Import

/// One profile's store during a PsyLog import: what it already holds, so each
/// store dedups against its own journal and nobody else's.
@MainActor
private final class PsyLogStoreImport {
    let context: ModelContext
    var doseIndex: ImportedDoseIndex
    /// Stored doses on route Other, keyed as if the file's dose were Other too.
    /// An earlier build filed PW's SMOKED as Other; when the same file comes
    /// in again, its dose names the real route, so the stored copy takes that
    /// route instead of a second copy landing beside it.
    var unroutedDoses: [String: [DoseEntry]]

    init(context: ModelContext) {
        self.context = context
        let existing = (try? context.fetch(FetchDescriptor<DoseEntry>())) ?? []
        doseIndex = ImportedDoseIndex(existing)
        unroutedDoses = Dictionary(grouping: existing.filter { $0.route == .other }) {
            DataExportImport.doseDedupKey(for: $0, route: .other)
        }
    }
}

/// One profile's part of one experience: the doses it adds, and the session
/// already holding doses it repeats, so a re-import lands its notes there.
@MainActor
private struct PsyLogExperiencePart {
    var doses: [DoseEntry] = []
    var matched: Session?
}

/// A store other than the importing context's that a PsyLog import wrote
/// into, which ``DataExportImport/importJSON(data:context:customStore:mode:settings:psyLogRouting:)``
/// finishes and commits under that profile's scope.
@MainActor
struct PsyLogImportedStore {
    let profile: UUID
    let context: ModelContext
}

extension DataExportImport {
    /// Adds the experience's timed notes to `session`, skipping any it already
    /// holds at the same moment, whether as the same text or as the structured
    /// note that exported as that line.
    @MainActor
    @discardableResult
    static func importTimedNotes(_ timedNotes: [PsyLogTimedNote], into session: Session, context: ModelContext) -> Int {
        var held = Set((session.notes ?? []).flatMap { note in
            let ms = note.timestamp.msSince1970
            return ["\(ms)|\(note.text.trimmingCharacters(in: .whitespacesAndNewlines))", "\(ms)|\(TripReport.flattenedLine(for: note))"]
        })
        var inserted = 0
        for timed in timedNotes {
            let text = timed.note.trimmingCharacters(in: .whitespacesAndNewlines)
            // Keyed on the time as stored, which is not the file's when
            // `Date(ms:)` had to hold it in range, so the same file again
            // adds nothing.
            let time = Date(ms: timed.time)
            guard !text.isEmpty, held.insert("\(time.msSince1970)|\(text)").inserted else { continue }
            let note = SessionNote(timestamp: time, text: text)
            context.insert(note)
            note.session = session
            inserted += 1
        }
        return inserted
    }

    /// Adds the experience's PsychonautWiki Shulgin ratings to `session`.
    /// Timed ratings attach to an unrated note at the same timestamp or create
    /// their own observation note; overall ratings (`time == nil`) attach to
    /// the session's summary note when one exists, else create an observation
    /// note at the rating's creation date (or session start). Idempotent on
    /// re-import.
    @MainActor
    @discardableResult
    static func importRatings(_ ratings: [PsyLogRating], into session: Session, context: ModelContext) -> Int {
        guard !ratings.isEmpty else { return 0 }
        var notes = session.notes ?? []
        var inserted = 0
        for rating in ratings {
            guard let level = rating.shulginLevel else { continue }
            if let timeMs = rating.time {
                let time = Date(ms: timeMs)
                let storedMs = time.msSince1970
                if notes.contains(where: { $0.timestamp.msSince1970 == storedMs && $0.shulgin == level }) {
                    continue
                }
                if let existing = notes.first(where: {
                    $0.kind != .summary && $0.timestamp.msSince1970 == storedMs && $0.shulgin == nil
                }) {
                    existing.shulgin = level
                    continue
                }
                let note = SessionNote(timestamp: time, text: "", shulgin: level)
                context.insert(note)
                note.session = session
                notes.append(note)
                inserted += 1
            } else {
                if let summary = notes.first(where: { $0.kind == .summary }) {
                    if summary.shulgin == nil {
                        summary.shulgin = level
                        inserted += 1
                    }
                    continue
                }
                let fallbackMs = rating.creationDate != 0 ? rating.creationDate : session.startDate.msSince1970
                let time = Date(ms: fallbackMs)
                let storedMs = time.msSince1970
                if notes.contains(where: { $0.timestamp.msSince1970 == storedMs && $0.shulgin == level }) {
                    continue
                }
                if let existing = notes.first(where: { $0.timestamp.msSince1970 == storedMs && $0.shulgin == nil }) {
                    existing.shulgin = level
                    continue
                }
                let note = SessionNote(timestamp: time, text: "", shulgin: level)
                context.insert(note)
                note.session = session
                notes.append(note)
                inserted += 1
            }
        }
        return inserted
    }

    /// Imports a PsychonautWiki file into `context`'s journal and, with a
    /// `routing` that maps the file's named people to profiles, each person's
    /// doses into that profile's store. Without one, only the file owner's
    /// unnamed doses import. Returns the other stores written into (unsaved)
    /// and the structured import summary.
    @MainActor
    @discardableResult
    static func importPsyLog(
        data: Data,
        context: ModelContext,
        customStore: CustomSubstanceStore,
        routing: PsyLogRouting? = nil,
    ) throws -> (otherStores: [PsyLogImportedStore], summary: ImportSummary) {
        let file = try JSONDecoder().decode(PsyLogFile.self, from: data)
        let routing = routing ?? .ownerOnly()
        var summary = ImportSummary()
        summary.customSubstancesImported += importCustomSubstances(file.piruCustomSubstances, into: customStore)
        // Custom unit lookup: id -> custom unit
        let customUnitMap = Dictionary(file.customUnits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // PW 18 custom substances are the units that measure no catalog
        // substance and carry no components.
        let pw18Customs = file.customUnits.filter { $0.substanceName == nil && !$0.hasDoseComponents }
            .map { PsyLogCustomSubstance(name: $0.name, units: $0.unit, description: $0.note, roaInfos: $0.roaInfos) }
        summary.customSubstancesImported += importPsyLogCustomSubstances(
            file.customSubstances + pw18Customs, routeFrom: file.experiences, customUnits: customUnitMap, into: customStore,
        )
        summary.customSubstancesImported += importPsyLogComponentUnits(
            file.customUnits,
            routeFrom: file.experiences,
            customUnits: customUnitMap,
            into: customStore,
            context: context,
        )

        // Dedup dose entries against what each store already holds (and within
        // this import) so a merge restore — or re-importing the same file —
        // stays idempotent instead of multiplying every dose. `DoseEntry` has
        // no natural id, so the key is its content: substance, time, dose,
        // unit, route.
        var stores: [UUID: PsyLogStoreImport] = [routing.owner: PsyLogStoreImport(context: context)]
        var storeOrder: [UUID] = [routing.owner]
        func store(for profile: UUID) -> PsyLogStoreImport? {
            if let open = stores[profile] { return open }
            guard let other = routing.context(for: profile) else { return nil }
            let opened = PsyLogStoreImport(context: other)
            stores[profile] = opened
            storeOrder.append(profile)
            return opened
        }

        for experience in file.experiences {
            var parts: [UUID: PsyLogExperiencePart] = [:]
            var partOrder: [UUID] = []
            for ingestion in experience.ingestions {
                guard let profile = routing.profile(forConsumer: ingestion.consumerName),
                      let target = store(for: profile) else { continue }
                if parts[profile] == nil { partOrder.append(profile) }
                var part = parts[profile] ?? PsyLogExperiencePart()
                importIngestion(ingestion, of: experience, customUnits: customUnitMap, into: target, part: &part, summary: &summary)
                parts[profile] = part
            }
            summary.notesImported += importSessions(of: experience, parts: parts, order: partOrder, owner: routing.owner, stores: stores)
        }

        // PsyLog makes every substance carry one of its palette names; those
        // are dropped in favor of Piru's class colors, so an import doesn't
        // arrive as a list of "custom" colors the user never chose here.
        var colorRows = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        for name in file.substanceCompanions.map(\.substanceName) {
            if let row = SubstanceColorStore.ensureRow(for: name, existing: colorRows, in: context) {
                colorRows.append(row)
            }
        }

        // Import daily dose items, skip duplicates by substance name. The
        // file's routine belongs to its owner.
        if !file.dailyDoseItems.isEmpty {
            let existing = (try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []
            let existingNames = Set(existing.map { $0.substance.lowercased() })

            for item in file.dailyDoseItems {
                guard !existingNames.contains(item.substance.lowercased()) else { continue }
                context.insert(DailyDoseItem(
                    substance: item.substance,
                    amount: item.amount,
                    unit: item.unit,
                    route: RouteOfAdministration.from(string: item.route),
                    sortOrder: item.sortOrder,
                ))
                summary.dailyMedsImported += 1
            }
        }
        let otherStores = storeOrder.dropFirst().compactMap { profile in
            stores[profile].map { PsyLogImportedStore(profile: profile, context: $0.context) }
        }
        return (otherStores, summary)
    }

    /// Adds each PsychonautWiki custom substance the journal has no custom
    /// substance of that name for, with its unit, description and the doses
    /// and durations of each route (``PsyLogCustomRoutes``); its default route
    /// is the one the file logs it by most. A custom substance the journal
    /// already has takes only what it leaves empty
    /// (``PsyLogCustomRoutes/filling(_:from:)``), and counts when it does. A
    /// name the library knows is left to the library: a custom entry under it
    /// would override the library record with an uncategorized one.
    @MainActor
    @discardableResult
    private static func importPsyLogCustomSubstances(
        _ list: [PsyLogCustomSubstance],
        routeFrom experiences: [PsyLogExperience],
        customUnits: [Int: PsyLogCustomUnit],
        into customStore: CustomSubstanceStore,
    ) -> Int {
        guard !list.isEmpty else { return 0 }
        var imported = 0
        let routes = mostLoggedRoutes(in: experiences, customUnits: customUnits)
        for custom in list {
            let name = custom.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, SubstanceStore.shared.timelineRow(name) == nil else { continue }
            let units = custom.units.trimmingCharacters(in: .whitespacesAndNewlines)
            let entry = PsyLogCustomRoutes.entry(
                name: name,
                unit: units.isEmpty ? "mg" : units,
                notes: custom.description,
                roaInfos: custom.roaInfos,
                loggedRoute: routes[name.lowercased()],
            )
            if let existing = customStore.all.first(where: { $0.name.lowercased() == name.lowercased() }) {
                guard let filled = PsyLogCustomRoutes.filling(existing, from: entry) else { continue }
                customStore.update(filled)
            } else {
                customStore.add(entry)
            }
            imported += 1
        }
        return imported
    }

    /// The route each name the file doses was logged by most, keyed by its
    /// lowercased name. A tie goes to the route logged first, and a route
    /// Piru has no case for only wins when it is the only one.
    private static func mostLoggedRoutes(
        in experiences: [PsyLogExperience], customUnits: [Int: PsyLogCustomUnit],
    ) -> [String: RouteOfAdministration] {
        var tallies: [String: [RouteOfAdministration: (count: Int, first: Int)]] = [:]
        for (index, ingestion) in experiences.flatMap(\.ingestions).enumerated() {
            let named = ingestion.substanceName ?? ingestion.customUnitId.flatMap { customUnits[$0]?.name }
            guard let name = named?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else { continue }
            let route = RouteOfAdministration.from(string: ingestion.administrationRoute)
            let tally = tallies[name]?[route]
            tallies[name, default: [:]][route] = ((tally?.count ?? 0) + 1, tally?.first ?? index)
        }
        return tallies.compactMapValues { routes in
            routes.min { a, b in
                if (a.key == .other) != (b.key == .other) { return b.key == .other }
                if a.value.count != b.value.count { return a.value.count > b.value.count }
                return a.value.first < b.value.first
            }?.key
        }
    }

    /// Imports component-backed PsychonautWiki 18 custom units as Piru
    /// combination products (`CustomSubstanceEntry` with `components`) and
    /// quantified single-substance custom units (PW 17 or 1-component PW 18)
    /// as `CustomUnitPreset` rows, skipping duplicates and library name
    /// collisions. Returns the number of combination products added to
    /// `customStore`.
    @MainActor
    @discardableResult
    private static func importPsyLogComponentUnits(
        _ units: [PsyLogCustomUnit],
        routeFrom experiences: [PsyLogExperience],
        customUnits: [Int: PsyLogCustomUnit],
        into customStore: CustomSubstanceStore,
        context: ModelContext,
    ) -> Int {
        guard !units.isEmpty else { return 0 }
        var routesByUnitID: [Int: RouteOfAdministration] = [:]
        for ingestion in experiences.lazy.flatMap(\.ingestions) {
            guard let id = ingestion.customUnitId, routesByUnitID[id] == nil else { continue }
            routesByUnitID[id] = RouteOfAdministration.from(string: ingestion.administrationRoute)
        }

        let existingPresets = (try? context.fetch(FetchDescriptor<CustomUnitPreset>())) ?? []
        var presetKeys = Set(existingPresets.map { "\($0.substanceName.lowercased())|\($0.label.lowercased())" })
        var nextSortOrderBySubstance: [String: Double] = [:]
        for preset in existingPresets {
            let key = preset.substanceName.lowercased()
            nextSortOrderBySubstance[key] = max(nextSortOrderBySubstance[key] ?? 0, preset.sortOrder + 1)
        }

        func insertPreset(substance: String, label: String, amountPerUnit: Double, unit: String) {
            let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLabel.isEmpty, amountPerUnit.isFinite, amountPerUnit > 0 else { return }
            let subKey = substance.lowercased()
            let dedupKey = "\(subKey)|\(trimmedLabel.lowercased())"
            guard presetKeys.insert(dedupKey).inserted else { return }
            let order = nextSortOrderBySubstance[subKey] ?? 0
            nextSortOrderBySubstance[subKey] = order + 1
            let resolvedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            context.insert(CustomUnitPreset(
                substanceName: substance,
                label: trimmedLabel,
                amountPerUnit: amountPerUnit,
                unit: resolvedUnit.isEmpty ? "mg" : resolvedUnit,
                sortOrder: order,
            ))
        }

        var productsAdded = 0
        for cu in units {
            let trimmedName = cu.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedUnit = cu.unit.trimmingCharacters(in: .whitespacesAndNewlines)
            let unitRoute = cu.administrationRoute.map(RouteOfAdministration.from(string:))
                ?? routesByUnitID[cu.id]
                ?? .oral

            if !cu.doseComponents.isEmpty {
                let components: [CombinationComponent] = cu.doseComponents.compactMap { component in
                    guard let rawName = component.resolvedSubstanceName(customUnits: customUnits),
                          let perUnit = component.dose, perUnit.isFinite, perUnit > 0
                    else { return nil }
                    let canonical = SubstanceStore.shared.timelineRow(rawName)?.name ?? rawName
                    let compRoute = component.administrationRoute.map(RouteOfAdministration.from(string:)) ?? unitRoute
                    return CombinationComponent(
                        substance: canonical,
                        amountPerUnit: perUnit,
                        unit: component.unit.isEmpty ? "mg" : component.unit,
                        route: compRoute,
                    )
                }
                guard !components.isEmpty else { continue }

                // Register the component-backed custom unit as a product in
                // CustomSubstanceStore unless its name shadows a catalog entry
                // or an existing custom entry.
                if !trimmedName.isEmpty,
                   !customStore.contains(name: trimmedName),
                   SubstanceStore.shared.timelineRow(trimmedName) == nil {
                    let savedUnit = trimmedUnit.isEmpty ? ProductUnitWord.standard.rawValue : trimmedUnit
                    customStore.add(CustomSubstanceEntry(
                        name: trimmedName,
                        defaultRoute: components.first?.route ?? unitRoute,
                        unit: savedUnit,
                        notes: cu.note,
                        components: components,
                    ))
                    productsAdded += 1
                }

                // A single-component custom unit (e.g. "Beer 5%" = 13 g Alcohol)
                // also registers as a CustomUnitPreset on its underlying substance
                // so it appears in Custom Units and that substance's unit picker.
                if components.count == 1 {
                    let component = components[0]
                    let presetLabel = (!trimmedName.isEmpty
                        && trimmedName.caseInsensitiveCompare(component.substance) != .orderedSame)
                        ? trimmedName
                        : trimmedUnit
                    insertPreset(
                        substance: component.substance,
                        label: presetLabel,
                        amountPerUnit: component.amountPerUnit,
                        unit: component.unit,
                    )
                }
            } else if let cuSubstance = cu.substanceName?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !cuSubstance.isEmpty,
                      let perUnit = cu.dose, perUnit.isFinite, perUnit > 0 {
                // PW 17 quantified custom unit for a single substance.
                let canonical = SubstanceStore.shared.timelineRow(cuSubstance)?.name ?? cuSubstance
                let presetLabel = (!trimmedName.isEmpty
                    && trimmedName.caseInsensitiveCompare(canonical) != .orderedSame)
                    ? trimmedName
                    : trimmedUnit
                let resolvedUnit = (cu.originalUnit?.isEmpty == false ? cu.originalUnit : nil) ?? "mg"
                insertPreset(
                    substance: canonical,
                    label: presetLabel,
                    amountPerUnit: perUnit,
                    unit: resolvedUnit,
                )
            }
        }
        return productsAdded
    }

    /// Standard deviation of the product of two independent random variables
    /// `count × perUnit` (Goodman formula, matching PsychonautWiki's
    /// `CustomUnitDose.calculatedStandardDeviation`):
    /// `Var(X·Y) = (sdX² + X²)(sdY² + Y²) − X²·Y²`.
    private nonisolated static func productStandardDeviation(
        count: Double,
        countIsEstimate: Bool,
        countSD: Double?,
        perUnit: Double,
        perUnitIsEstimate: Bool,
        perUnitSD: Double?,
    ) -> Double? {
        let sdX = countIsEstimate ? (countSD ?? 0) : 0
        let sdY = perUnitIsEstimate ? (perUnitSD ?? 0) : 0
        let sum1 = sdX * sdX + count * count
        let sum2 = sdY * sdY + perUnit * perUnit
        let variance = sum1 * sum2 - (count * count) * (perUnit * perUnit)
        return variance > 1e-7 ? sqrt(variance) : nil
    }

    /// One resolved dose derived from a `PsyLogIngestion` (one per component
    /// for a PW 18 multi-component custom unit; one otherwise).
    private struct ResolvedPsyLogDose {
        let substance: String
        let amount: Double?
        let unit: String
        var routeOverride: RouteOfAdministration?
        let isApproximate: Bool
        let amountDeviation: Double?
        var combinationName: String?
        var volumeML: Double?
        var abv: Double?
    }

    /// Resolves substance name, dose amount, unit, and estimate uncertainty from
    /// an ingestion and its optional custom unit:
    /// - PW 18 product custom unit (`doseComponents`): scales each component by
    ///   the logged unit count into that component's unit and tags each entry
    ///   with the custom unit's name as `combinationName`.
    /// - PW 17 custom unit (`substanceName != nil`): when `cu.dose` is set,
    ///   multiplies `count × cu.dose` into `cu.originalUnit` (with Goodman SD);
    ///   when unquantified (`cu.dose == nil`), keeps `count` in `cu.unit`.
    /// - PW 18 custom substance or plain ingestion: keeps `dose` and `units` as
    ///   recorded.
    private static func resolvedDoses(
        for ingestion: PsyLogIngestion,
        customUnits: [Int: PsyLogCustomUnit],
    ) -> [ResolvedPsyLogDose] {
        // PW writes `dose: null` for a dose taken without knowing how much,
        // which lands as an unknown dose. A non-positive number is no dose.
        if let dose = ingestion.dose, dose <= 0 { return [] }

        let customUnit = ingestion.customUnitId.flatMap { customUnits[$0] }

        // PW 18 product custom unit with dose components.
        if let cu = customUnit, !cu.doseComponents.isEmpty {
            let trimmedName = cu.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let combinationName = trimmedName.isEmpty ? nil : trimmedName
            let isLiquid = CombinationComponent.isVolumeUnitWord(cu.unit)
            return cu.doseComponents.compactMap { component in
                guard let substanceName = component.resolvedSubstanceName(customUnits: customUnits) else { return nil }
                let compRoute = component.administrationRoute.map(RouteOfAdministration.from(string:))
                if let count = ingestion.dose, let perUnit = component.dose, perUnit > 0 {
                    let resolvedUnit = component.unit.isEmpty ? ingestion.units : component.unit
                    let deviation = productStandardDeviation(
                        count: count,
                        countIsEstimate: ingestion.isDoseAnEstimate,
                        countSD: ingestion.estimatedDoseStandardDeviation,
                        perUnit: perUnit,
                        perUnitIsEstimate: component.isEstimate,
                        perUnitSD: component.estimatedDoseStandardDeviation,
                    )
                    return ResolvedPsyLogDose(
                        substance: substanceName,
                        amount: count * perUnit,
                        unit: resolvedUnit,
                        routeOverride: compRoute,
                        isApproximate: ingestion.isDoseAnEstimate || component.isEstimate,
                        amountDeviation: deviation,
                        combinationName: combinationName,
                        volumeML: isLiquid ? count : nil,
                        abv: isLiquid ? perUnit : nil,
                    )
                }
                let fallbackUnit = !cu.unit.isEmpty ? cu.unit : ingestion.units
                return ResolvedPsyLogDose(
                    substance: substanceName,
                    amount: ingestion.dose,
                    unit: fallbackUnit,
                    routeOverride: compRoute,
                    isApproximate: ingestion.isDoseAnEstimate || component.isEstimate,
                    amountDeviation: ingestion.dose == nil ? nil : ingestion.estimatedDoseStandardDeviation,
                    combinationName: combinationName,
                )
            }
        }

        // PW 17 custom unit measuring a catalog substance.
        if let cu = customUnit, let cuSubstance = cu.substanceName, !cuSubstance.isEmpty {
            let name = ingestion.substanceName ?? cuSubstance
            if let count = ingestion.dose, let perUnit = cu.dose, perUnit > 0 {
                let resolvedUnit = (cu.originalUnit?.isEmpty == false ? cu.originalUnit : nil) ?? ingestion.units
                let deviation = productStandardDeviation(
                    count: count,
                    countIsEstimate: ingestion.isDoseAnEstimate,
                    countSD: ingestion.estimatedDoseStandardDeviation,
                    perUnit: perUnit,
                    perUnitIsEstimate: cu.isEstimate,
                    perUnitSD: cu.estimatedDoseStandardDeviation,
                )
                return [ResolvedPsyLogDose(
                    substance: name,
                    amount: count * perUnit,
                    unit: resolvedUnit,
                    isApproximate: ingestion.isDoseAnEstimate || cu.isEstimate,
                    amountDeviation: deviation,
                )]
            }
            let unit = if cu.dose != nil, let orig = cu.originalUnit, !orig.isEmpty {
                orig
            } else if !cu.unit.isEmpty {
                cu.unit
            } else {
                ingestion.units
            }
            return [ResolvedPsyLogDose(
                substance: name,
                amount: ingestion.dose,
                unit: unit,
                isApproximate: ingestion.isDoseAnEstimate || cu.isEstimate,
                amountDeviation: ingestion.dose == nil ? nil : ingestion.estimatedDoseStandardDeviation,
            )]
        }

        // Plain ingestion or PW 18 custom substance.
        let name: String
        if let directName = ingestion.substanceName {
            name = directName
        } else if let cu = customUnit {
            name = cu.name
        } else {
            return []
        }
        return [ResolvedPsyLogDose(
            substance: name,
            amount: ingestion.dose,
            unit: ingestion.units,
            isApproximate: ingestion.isDoseAnEstimate,
            amountDeviation: ingestion.estimatedDoseStandardDeviation,
        )]
    }

    /// Inserts one ingestion into `store`, unless the store already holds it.
    @MainActor
    private static func importIngestion(
        _ ingestion: PsyLogIngestion,
        of experience: PsyLogExperience,
        customUnits: [Int: PsyLogCustomUnit],
        into store: PsyLogStoreImport,
        part: inout PsyLogExperiencePart,
        summary: inout ImportSummary,
    ) {
        let resolved = resolvedDoses(for: ingestion, customUnits: customUnits)
        guard !resolved.isEmpty else {
            summary.invalidSkipped += 1
            return
        }

        // The shared parser, never a table of this importer's own: PW
        // writes SMOKED beside INHALED (and PsyLog files carry the same
        // vocabulary), and a local table that missed one filed every
        // such dose as Other.
        let route = RouteOfAdministration.from(string: ingestion.administrationRoute)
        let timestamp = Date(ms: ingestion.time)
        let endTime: Date? = ingestion.endTime.flatMap { ms in
            let end = Date(ms: ms)
            return end > timestamp ? end : nil
        }

        let extractedTags = TagExtractor.extractTags(from: ingestion.notes)
        // A dose's own location (a Piru extension, present only in older
        // Piru PsyLog exports) wins; otherwise inherit the experience's
        // location. PsychonautWiki stores location per experience, so we
        // copy it onto every dose to fit Piru's per-dose model.
        let location = ingestion.location ?? experience.location

        for item in resolved {
            let itemRoute = item.routeOverride ?? route
            let key = doseDedupKey(
                substance: item.substance, timestamp: timestamp, amount: item.amount, unit: item.unit, route: itemRoute,
            )
            if case let .duplicate(stored) = store.doseIndex.claim(key) {
                // Backfill endTime and combinationName onto an earlier import.
                if let stored, stored.endTime == nil, let endTime {
                    stored.endTime = endTime
                }
                if let stored, stored.combinationName == nil, let combinationName = item.combinationName {
                    stored.combinationName = combinationName
                }
                part.matched = part.matched ?? stored?.session
                summary.duplicatesSkipped += 1
                continue
            }
            if itemRoute != .other {
                let unroutedKey = doseDedupKey(
                    substance: item.substance, timestamp: timestamp, amount: item.amount, unit: item.unit, route: .other,
                )
                if let stored = store.unroutedDoses[unroutedKey]?.popLast() {
                    stored.route = itemRoute
                    if stored.endTime == nil, let endTime { stored.endTime = endTime }
                    if stored.combinationName == nil, let combinationName = item.combinationName {
                        stored.combinationName = combinationName
                    }
                    part.matched = part.matched ?? stored.session
                    summary.duplicatesSkipped += 1
                    continue
                }
            }

            let entry = DoseEntry(
                substance: item.substance,
                amount: item.amount ?? 0,
                unit: item.unit,
                route: itemRoute,
                timestamp: timestamp,
                endTime: endTime,
                timeZoneIdentifier: nil,
                notes: ingestion.notes.isEmpty ? nil : ingestion.notes,
                tags: extractedTags,
                locationName: location?.name,
                latitude: location?.latitude,
                longitude: location?.longitude,
                isApproximate: item.isApproximate,
                amountDeviation: item.amountDeviation,
                isUnknownDose: item.amount == nil,
                volumeML: item.volumeML,
                abv: item.abv,
                combinationName: item.combinationName,
            )
            store.context.insert(entry)
            part.doses.append(entry)
            summary.recordDose(substance: item.substance, timestamp: timestamp)
        }
    }

    /// Each PsychonautWiki experience becomes one Piru session per profile
    /// taking part, carrying the title and text to each. A store that already
    /// holds the experience's doses adds no session; its notes go to the
    /// session holding those doses. Timed notes go to the owner's session, or
    /// the first profile's when the owner took nothing, and when more than one
    /// profile took part their sessions share one `sharedExperienceID`.
    @MainActor
    @discardableResult
    private static func importSessions(
        of experience: PsyLogExperience,
        parts: [UUID: PsyLogExperiencePart],
        order: [UUID],
        owner: UUID,
        stores: [UUID: PsyLogStoreImport],
    ) -> Int {
        let text = experience.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var sessions: [(profile: UUID, session: Session)] = []
        for profile in order {
            guard let part = parts[profile], let store = stores[profile] else { continue }
            let session = ProfileScope.$pinned.withValue(profile) {
                importedSession(
                    doses: part.doses,
                    matched: part.matched,
                    title: experience.title.isEmpty ? nil : experience.title,
                    note: text.isEmpty ? nil : text,
                    context: store.context,
                )
            }
            if let session { sessions.append((profile, session)) }
        }
        var notesInserted = 0
        if let holder = sessions.first(where: { $0.profile == owner }) ?? sessions.first,
           let store = stores[holder.profile] {
            notesInserted += importTimedNotes(experience.timedNotes, into: holder.session, context: store.context)
            notesInserted += importRatings(experience.ratings, into: holder.session, context: store.context)
        }
        guard sessions.count > 1 else { return notesInserted }
        let shared = sessions.lazy.compactMap(\.session.sharedExperienceID).first ?? UUID()
        for (_, session) in sessions where session.sharedExperienceID != shared {
            session.sharedExperienceID = shared
        }
        return notesInserted
    }
}
