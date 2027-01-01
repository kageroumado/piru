import Foundation
import SwiftData

/// Stage 1 of the Usage aggregation: the doses of a journal reduced to
/// `Sendable` values on the main actor, where the ``SubstanceLibrary`` lookups
/// and the `@Model` reads happen. The Usage screen and the agent interface
/// both build their snapshot here.
extension UsageJournalSnapshot {
    /// Reduce logged doses to plain values, resolving each one's category and
    /// dose level through the ``SubstanceLibrary`` façade (never the raw store —
    /// the façade is what overlays the user's own duration/relabel edits).
    ///
    /// The library lookup is memoized per distinct substance name and the dose
    /// ladder per (name, route, salt, isomer), so a thousand caffeine doses cost
    /// one lookup.
    ///
    /// The check-in notes come from `context`, each tied to its session by the
    /// index that session's doses carry. A dose's place and tags are read
    /// only when `places` and `tags` are set; without them the label tables
    /// hold none.
    @MainActor
    static func resolve(
        entries: [DoseEntry], context: ModelContext? = nil, places: Bool = true, tags: Bool = true,
    ) -> UsageJournalSnapshot {
        let categoryIndices = Dictionary(
            SubstanceCategory.allCases.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first },
        )
        let routeIndices = Dictionary(
            RouteOfAdministration.allCases.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first },
        )
        let otherCategoryIndex = categoryIndices[.other] ?? 0
        let supplementCategoryIndex = categoryIndices[.supplement] ?? 0

        var substanceIndices: [String: Int] = [:]
        var moleculeIndices: [String: Int] = [:]
        var substances: [UsageSubstanceRef] = []
        var resolvedSubstances: [String: Substance?] = [:]
        var titles: [TitleKey: String] = [:]
        /// A molecule's plain title by its canonical name, shared by its brand rows.
        var moleculeNames: [String: String] = [:]
        var ladders: [LadderKey: DoseLadder?] = [:]
        var sessionIndices: [PersistentIdentifier: Int] = [:]
        var labels = LabelTables(readsPlaces: places, readsTags: tags)

        var snapshots: [UsageEntrySnapshot] = []
        snapshots.reserveCapacity(entries.count)

        for entry in entries {
            let key = entry.substance.lowercased()
            var substance: Substance?
            if let cached = resolvedSubstances[key] {
                substance = cached
            } else {
                substance = SubstanceLibrary.lookup(entry.substance)
                resolvedSubstances[key] = substance
            }

            // A row per dose title, so a branded med ("Concerta") is its own row.
            let titleKey = TitleKey(
                substance: key, productName: entry.productName, namesForm: entry.namesAForm,
                isomer: entry.isomer, releaseForm: entry.releaseForm, saltForm: entry.saltForm,
            )
            let title: String
            if let cached = titles[titleKey] {
                title = cached
            } else {
                title = DoseTitle.resolve(for: entry)
                titles[titleKey] = title
            }

            let categoryIndex = substance.flatMap { categoryIndices[$0.category] } ?? otherCategoryIndex
            // The molecule is the library's canonical substance, which a brand row shares.
            let canonical = substance?.name ?? entry.substance
            let moleculeKey = canonical.lowercased()
            let rowKey = title.lowercased()
            let substanceIndex: Int
            if let existing = substanceIndices[rowKey] {
                substanceIndex = existing
            } else {
                substanceIndex = substances.count
                substanceIndices[rowKey] = substanceIndex
                let moleculeName: String
                if let cached = moleculeNames[canonical] {
                    moleculeName = cached
                } else {
                    moleculeName = DoseTitle.resolve(
                        substance: canonical, productName: nil, namesForm: false,
                        isomer: nil, releaseForm: nil, saltForm: nil,
                    )
                    moleculeNames[canonical] = moleculeName
                }
                substances.append(UsageSubstanceRef(
                    name: title,
                    displayName: title,
                    categoryIndex: categoryIndex,
                    colorKey: entry.substance,
                    moleculeName: moleculeName,
                ))
            }

            let moleculeIndex: Int
            if let existing = moleculeIndices[moleculeKey] {
                moleculeIndex = existing
            } else {
                moleculeIndex = moleculeIndices.count
                moleculeIndices[moleculeKey] = moleculeIndex
            }

            let ladderKey = LadderKey(
                substance: key, route: entry.route,
                saltForm: entry.saltForm, isomer: entry.isomer, releaseForm: entry.releaseForm,
            )
            var ladder: DoseLadder?
            if let cached = ladders[ladderKey] {
                ladder = cached
            } else {
                ladder = substance?.tierLadder(
                    for: entry.route, saltForm: entry.saltForm, isomer: entry.isomer, releaseForm: entry.releaseForm,
                )
                ladders[ladderKey] = ladder
            }
            // An unknown dose is counted but has no tier and no common-dose
            // multiple — a 0 would read as the lowest tier.
            let dose = substance?.quantity(of: entry) ?? entry.quantity

            var sessionIndex: Int?
            if let session = entry.session?.persistentModelID {
                if let known = sessionIndices[session] {
                    sessionIndex = known
                } else {
                    sessionIndex = sessionIndices.count
                    sessionIndices[session] = sessionIndex
                }
            }

            snapshots.append(UsageEntrySnapshot(
                substanceIndex: substanceIndex,
                moleculeIndex: moleculeIndex,
                // A Quiet med's dose is a supplement's, as under My Meds and
                // the Journal's Supplements switch; its row keeps its class.
                categoryIndex: entry.isBackgroundMed ? supplementCategoryIndex : categoryIndex,
                routeIndex: routeIndices[entry.route] ?? 0,
                doseLevelIndex: dose.flatMap { ladder?.level(of: $0) }.map(Self.index(of:)),
                commonDoses: dose.flatMap { ladder?.commonDoses(of: $0) },
                timestamp: entry.timestamp,
                amount: dose?.value,
                unitIndex: dose.map { labels.unit(of: $0) },
                sessionIndex: sessionIndex,
                isBackground: entry.isBackgroundMed,
                context: labels.context(of: entry),
                entryID: entry.id,
            ))
        }

        return UsageJournalSnapshot(
            entries: snapshots,
            substances: substances,
            notes: context.map { notes(in: $0, sessionIndices: sessionIndices) } ?? [],
            labels: labels.tables,
        )
    }

    /// Every check-in that rated something, in a session one of the doses belongs to.
    @MainActor
    private static func notes(in context: ModelContext, sessionIndices: [PersistentIdentifier: Int]) -> [UsageNoteSnapshot] {
        let notes = (try? context.fetch(FetchDescriptor<SessionNote>())) ?? []
        return notes.compactMap { note in
            guard !note.isDeleted, note.mood != nil || note.energy != nil || note.shulgin != nil,
                  let session = note.session, let index = sessionIndices[session.persistentModelID] else { return nil }
            return UsageNoteSnapshot(
                sessionIndex: index, timestamp: note.timestamp,
                mood: note.mood, energy: note.energy, shulgin: note.shulgin,
            )
        }
    }

    /// The label tables under construction: each distinct unit, meal, site,
    /// place and tag gets an index the first time a dose carries it.
    private struct LabelTables {
        let readsPlaces: Bool
        let readsTags: Bool
        var tables = UsageJournalLabels()
        private var units: [String: Int] = [:]
        private var meals: [String: Int] = [:]
        private var sites: [String: Int] = [:]
        private var places: [String: Int] = [:]
        private var tags: [String: Int] = [:]

        init(readsPlaces: Bool, readsTags: Bool) {
            self.readsPlaces = readsPlaces
            self.readsTags = readsTags
        }

        mutating func unit(of dose: DoseQuantity) -> Int {
            let symbol = dose.unitSymbol
            if let known = units[symbol] { return known }
            let milligrams = dose.milligrams.flatMap { dose.value > 0 ? $0 / dose.value : nil }
            tables.units.append(UsageUnit(symbol: symbol, milligrams: milligrams))
            units[symbol] = tables.units.count - 1
            return tables.units.count - 1
        }

        mutating func context(of entry: DoseEntry) -> UsageEntryContext {
            var context = UsageEntryContext()
            if let raw = entry.mealRaw, let meal = entry.meal {
                context.meal = Self.index(of: raw, label: meal.label, in: &meals, table: &tables.meals)
            }
            if let raw = entry.injectionSiteRaw, let site = entry.injectionSite {
                context.site = Self.index(of: raw, label: site.label, in: &sites, table: &tables.sites)
            }
            if readsPlaces, let place = entry.locationName, !place.isEmpty {
                context.place = Self.index(of: place, label: place, in: &places, table: &tables.places)
            }
            if readsTags, entry.tagsRaw != nil {
                context.tags = entry.tags.filter { !$0.isEmpty }.map { tag in
                    Self.index(of: tag.lowercased(), label: tag, in: &tags, table: &tables.tags)
                }
            }
            return context
        }

        private static func index(of key: String, label: String, in indices: inout [String: Int], table: inout [String]) -> Int {
            if let known = indices[key] { return known }
            table.append(label)
            indices[key] = table.count - 1
            return table.count - 1
        }
    }

    /// Every field ``DoseTitle/resolve(for:)`` reads, so a thousand Concerta
    /// doses resolve their title once.
    private struct TitleKey: Hashable {
        let substance: String
        let productName: String?
        let namesForm: Bool
        let isomer: String?
        let releaseForm: String?
        let saltForm: String?
    }

    /// Identity of one dose ladder: a substance's tiers for a route, narrowed to
    /// the logged salt/isomer (the salt overload matters — a magnesium glycinate
    /// dose must not be read against the default form's numbers) and release
    /// form (an extended-release product has no ladder).
    private struct LadderKey: Hashable {
        let substance: String
        let route: RouteOfAdministration
        let saltForm: String?
        let isomer: String?
        let releaseForm: String?
    }

    /// `DoseLevel` → its position in `DoseLevel.allCases`. Written out rather
    /// than derived from `allCases` so it is a compile-time total switch: a new
    /// tier would break the build here instead of silently shifting dose-level bands.
    static func index(of level: DoseLevel) -> Int {
        switch level {
        case .sub: 0
        case .threshold: 1
        case .light: 2
        case .common: 3
        case .strong: 4
        case .heavy: 5
        }
    }
}
