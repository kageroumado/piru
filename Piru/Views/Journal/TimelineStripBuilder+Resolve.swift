import SwiftData
import SwiftUI

/// The strip's per-dose resolution: what it reads about each dose, resolved
/// in chunks, and the memory a later build keeps unmoved doses from.
extension TimelineStripBuilder {
    /// An entry's session through `sessions`, the sessions materialized by one
    /// fetch. `entry.session` hands back a fault, and reading its `id` fires a
    /// one-row fetch — one per session per build (508 in a launch trace); the map
    /// reads a live object instead, and an entry whose session is not in it falls
    /// back to the relationship.
    fileprivate static func session(of entry: DoseEntry, in sessions: [PersistentIdentifier: Session]) -> Session? {
        guard let session = entry.session else { return nil }
        return sessions[session.persistentModelID] ?? session
    }

    /// What the strip reads about each dose: its effect state, its share
    /// still in the body, its bubble, its journal day and its session.
    struct Resolved {
        var states: [PersistentIdentifier: ActiveSubstanceState] = [:]
        var remainingFractions: [PersistentIdentifier: Double] = [:]
        var items: [PersistentIdentifier: TimelineDayLayout.CardItem] = [:]
        var days: [PersistentIdentifier: Date] = [:]
        /// Each dose's ``Session/id``, for a dose in a session.
        var sessionIDs: [PersistentIdentifier: UUID] = [:]
        /// Every session holding one of the doses, by id.
        var sessions: [UUID: Session] = [:]
        /// The doses that hold the axis open: every one but a background med.
        var protecting: Set<PersistentIdentifier> = []
        /// How many doses kept the results of the resolve passed as `reusing`.
        fileprivate(set) var keptCount = 0
        /// What the results were resolved from, for the next resolve to keep
        /// the ones that still stand.
        fileprivate var memory = Memory()
    }

    /// What a ``Resolved`` was resolved from. The next resolve keeps a dose's
    /// state, bubble and journal day when all of this holds:
    /// - ``inputs`` are equal: everything the results read besides the dose.
    /// - The dose holds every field the results read: the ones its bubble
    ///   keeps (``Resolver/holds(_:fieldsOf:)``) and its ``Source``.
    /// - Its name's ``NameInputs`` are equal: its custom units and its colors.
    /// - The dose is settled and the clock has not run back: its effects had
    ///   ended and its share in the body had run out, and both stay so at
    ///   every later clock.
    ///
    /// A dose no commit since ``logRevision`` touched holds its fields
    /// without them being read again. A dose's session is looked up afresh
    /// by every resolve.
    fileprivate struct Memory {
        var inputs: Inputs?
        /// The clock the results were resolved at.
        var now = Date.distantFuture
        /// `DoseLogService.shownRevision` when the doses were read, `nil` when
        /// the resolve was given none.
        var logRevision: Int?
        /// By the name each dose was logged under.
        var names: [String: NameInputs] = [:]
        var sources: [PersistentIdentifier: Source] = [:]
        var settled: Set<PersistentIdentifier> = []
    }

    /// Everything a dose's results read besides the dose itself.
    fileprivate struct Inputs: Equatable {
        /// Body weight, the custom-substance overlay's revision, the substance
        /// database's signature (its file, source order, languages and
        /// Library Mode), the region titles are spelled for, and the Day
        /// Starts At hour.
        let settings: String
        /// Journal days are cut in this calendar and its time zone.
        let calendar: Calendar
    }

    /// What a dose's results read through the name it was logged under,
    /// besides the catalog: the substance's custom units, and its tint and
    /// color as the palette resolves them, from a color row or from the
    /// catalog's default.
    fileprivate struct NameInputs: Equatable {
        let customUnits: [UnitAlias]
        let tint: P3Color
        let color: Color
    }

    /// The fields of a dose its results read beyond the ones its bubble
    /// (``TimelineDayLayout/CardItem``) keeps.
    fileprivate struct Source: Equatable {
        let saltForm: String?
        let isomer: String?
        let releaseForm: String?
        let substanceUID: String?
        let displayNameSnapshot: String?
        let mealRaw: String?
        let relativeAmountRaw: Int?
        let isBackgroundMed: Bool

        init(_ entry: DoseEntry) {
            saltForm = entry.saltForm
            isomer = entry.isomer
            releaseForm = entry.releaseForm
            substanceUID = entry.substanceUID
            displayNameSnapshot = entry.displayNameSnapshot
            mealRaw = entry.mealRaw
            relativeAmountRaw = entry.relativeAmountRaw
            isBackgroundMed = entry.isBackgroundMed
        }
    }

    /// Doses resolved between yields: a slice of the main actor short enough
    /// to keep a frame.
    private static let resolveChunk = 250

    /// ``Resolved`` for `entries` under `colors`, in chunks with a yield
    /// between them, so a long log is resolved without holding the main
    /// actor. `nil` when `shouldStop` answers true after a yield.
    ///
    /// `previous` is an earlier answer of this function: a dose it resolved
    /// keeps its results while everything they were read from still stands
    /// (``Memory``), and is resolved from its model otherwise. The answer is
    /// the one a resolve without `previous` gives at `now`.
    ///
    /// `logRevision` is `DoseLogService.shownRevision` as `entries` were read,
    /// and `readTouchedDoses` names the doses the commits after a revision
    /// touched (``DoseLogService/dosesTouched(since:)``): a settled dose
    /// `previous` kept that none of them touched is kept without its fields
    /// being read.
    ///
    /// `shouldStop` runs after every yield, before the next chunk reads a
    /// model: a commit during the yield (a wipe, a restore) can delete the
    /// doses still to be read, and the task is cancelled only once SwiftUI
    /// next evaluates the view, which can be after this continuation runs.
    static func resolve(
        _ entries: [DoseEntry],
        colors: [SubstanceColor],
        colorMap: [String: Color],
        sessions: [PersistentIdentifier: Session],
        reusing previous: Resolved? = nil,
        logRevision: Int? = nil,
        readTouchedDoses: (Int) -> Set<PersistentIdentifier>? = { _ in nil },
        now: Date = DebugClock.now,
        shouldStop: () -> Bool = { Task.isCancelled },
    ) async -> Resolved? {
        var resolver = Resolver(
            tintMap: colors.tintMap, colorMap: colorMap, sessionsByID: sessions, now: now, reusing: previous,
            logRevision: logRevision, readTouchedDoses: readTouchedDoses,
        )
        var index = 0
        while index < entries.count {
            let end = min(index + resolveChunk, entries.count)
            resolver.resolve(entries[index ..< end])
            index = end
            if index < entries.count {
                await Task.yield()
                if shouldStop() { return nil }
            }
        }
        return resolver.resolved
    }

    /// Resolves doses one by one, each substance and each title once: a log
    /// holds thousands of doses of a few dozen substances.
    struct Resolver {
        let tintMap: [String: P3Color]
        let colorMap: [String: Color]
        let sessionsByID: [PersistentIdentifier: Session]
        let now: Date
        let calendar: Calendar
        let boundaryHour: Int
        /// The last resolve's results, when its ``Inputs`` still stand and the
        /// clock has not run back; `nil` resolves every dose from its model.
        private let previous: Resolved?
        /// The doses moved since `previous` read them; `nil` when not known,
        /// and every dose's fields are read.
        private let touched: Set<PersistentIdentifier>?
        var resolved = Resolved()
        /// Per logged name: its substance, its ``NameInputs``, and whether
        /// those are the ones `previous` was resolved with.
        private var names: [String: (substance: Substance?, inputs: NameInputs, stand: Bool)] = [:]
        private var titles: [String: String] = [:]

        init(
            tintMap: [String: P3Color],
            colorMap: [String: Color],
            sessionsByID: [PersistentIdentifier: Session],
            now: Date = DebugClock.now,
            reusing previous: Resolved? = nil,
            logRevision: Int? = nil,
            readTouchedDoses: (Int) -> Set<PersistentIdentifier>? = { _ in nil },
        ) {
            let calendar = Calendar.current
            let boundaryHour = Calendar.sessionDayBoundaryHour
            let inputs = Inputs(
                settings: [
                    "\(UserProfileStore.shared.effectiveWeightKg)",
                    "\(CustomSubstanceStore.shared.revision)",
                    "\(CustomUnitStore.shared.signature)",
                    SubstanceStore.shared.dataSignature,
                    LaunchCacheInputs.region,
                    "\(boundaryHour)",
                ].joined(separator: "\u{1F}"),
                calendar: calendar,
            )
            self.tintMap = tintMap
            self.colorMap = colorMap
            self.sessionsByID = sessionsByID
            self.now = now
            self.calendar = calendar
            self.boundaryHour = boundaryHour
            if let previous, previous.memory.inputs == inputs, previous.memory.now <= now {
                self.previous = previous
                touched = if logRevision != nil, let readAt = previous.memory.logRevision {
                    readTouchedDoses(readAt)
                } else {
                    nil
                }
            } else {
                self.previous = nil
                touched = nil
            }
            resolved.memory.inputs = inputs
            resolved.memory.now = now
            resolved.memory.logRevision = logRevision
        }

        mutating func resolve(_ entries: ArraySlice<DoseEntry>) {
            // A dose deleted and saved keeps `isDeleted` false; its detached
            // context is what marks it.
            for entry in entries where !entry.isDeleted && entry.modelContext != nil {
                let id = entry.persistentModelID
                if keepUntouched(entry, id: id) { continue }
                var kept: (item: TimelineDayLayout.CardItem, day: Date)?
                if let previous, previous.memory.settled.contains(id),
                   let item = previous.items[id], let day = previous.days[id], Self.holds(entry, fieldsOf: item) {
                    kept = (item, day)
                }
                let source = Source(entry)
                resolved.memory.sources[id] = source
                if let previous, let kept, previous.memory.sources[id] == source, named(kept.item.substance).stand {
                    // A settled dose has no share left in the body and no
                    // running state on its bubble, so only these three carry over.
                    if let state = previous.states[id] {
                        resolved.states[id] = state
                    }
                    resolved.items[id] = kept.item
                    resolved.days[id] = kept.day
                    resolved.memory.settled.insert(id)
                    resolved.keptCount += 1
                } else {
                    let name = entry.substance
                    let known = named(name)
                    let substance = known.substance
                    let state = ActiveSubstanceState.from(entry: entry, substance: substance, tint: known.inputs.tint)
                    if let state {
                        resolved.states[id] = state
                    }
                    let share = TimelineStripBuilder.remainingShare(of: entry, substance: substance, now: now)
                    if let fraction = share.fraction {
                        resolved.remainingFractions[id] = fraction
                    }
                    // The bubble's phase progress reads the state while its effects run.
                    let running = state.map { $0.doseTimestamp.addingTimeInterval($0.totalMinutes * 60) > now } ?? false
                    let item = TimelineDayLayout.CardItem(
                        entry: entry,
                        displayName: title(of: entry, named: name, source: source),
                        color: known.inputs.color,
                        remainingFraction: share.fraction,
                        state: running ? state : nil,
                    )
                    resolved.items[id] = item
                    resolved.days[id] = calendar.journalDay(for: item.timestamp, boundaryHour: boundaryHour)
                    if !running, share.isSettled {
                        resolved.memory.settled.insert(id)
                    }
                }
                if let session = TimelineStripBuilder.session(of: entry, in: sessionsByID) {
                    resolved.sessionIDs[id] = session.id
                    resolved.sessions[session.id] = session
                }
                if !source.isBackgroundMed {
                    resolved.protecting.insert(id)
                }
            }
        }

        /// Carries over a settled dose no commit has touched since `previous`
        /// read it, reading none of its fields but its session. `false` leaves
        /// the dose to be resolved.
        private mutating func keepUntouched(_ entry: DoseEntry, id: PersistentIdentifier) -> Bool {
            guard let touched, !touched.contains(id), let previous, previous.memory.settled.contains(id),
                  let item = previous.items[id], let day = previous.days[id],
                  let source = previous.memory.sources[id], named(item.substance).stand else { return false }
            resolved.memory.sources[id] = source
            if let state = previous.states[id] {
                resolved.states[id] = state
            }
            resolved.items[id] = item
            resolved.days[id] = day
            resolved.memory.settled.insert(id)
            resolved.keptCount += 1
            if let session = TimelineStripBuilder.session(of: entry, in: sessionsByID) {
                resolved.sessionIDs[id] = session.id
                resolved.sessions[session.id] = session
            }
            if !source.isBackgroundMed {
                resolved.protecting.insert(id)
            }
            return true
        }

        private mutating func named(_ name: String) -> (substance: Substance?, inputs: NameInputs, stand: Bool) {
            if let known = names[name] { return known }
            let substance = SubstanceLibrary.lookup(name)
            let inputs = NameInputs(
                customUnits: substance?.customUnitAliases ?? [],
                tint: SubstancePalette.tint(for: name, tintMap: tintMap),
                color: SubstancePalette.color(for: name, colorMap: colorMap),
            )
            let known = (substance, inputs, previous?.memory.names[name] == inputs)
            names[name] = known
            resolved.memory.names[name] = inputs
            return known
        }

        /// Whether `entry` holds the fields `item`, its bubble, was made
        /// from. The bubble's level reads ``DoseEntry/isUnknownDose`` here and
        /// ``Source/relativeAmountRaw``.
        private static func holds(_ entry: DoseEntry, fieldsOf item: TimelineDayLayout.CardItem) -> Bool {
            guard entry.id == item.id, entry.timestamp == item.timestamp, entry.endTime == item.endTime else { return false }
            guard entry.substance == item.substance, entry.amount == item.amount, entry.unit == item.unit else { return false }
            guard entry.route == item.route, entry.isUnknownDose == item.isUnknownDose else { return false }
            guard entry.isApproximate == item.isApproximate, entry.amountDeviation == item.amountDeviation else { return false }
            return entry.productName == item.productName && entry.combinationName == item.combinationName
        }

        /// ``DoseTitle/resolve(for:)``, once per distinct set of the fields
        /// it reads. `name` is the dose's ``DoseEntry/substance``.
        private mutating func title(of entry: DoseEntry, named name: String, source: Source) -> String {
            let key = [
                name, entry.productName ?? "", source.isomer ?? "",
                source.releaseForm ?? "", source.saltForm ?? "", source.displayNameSnapshot ?? "",
            ].joined(separator: "\u{1F}")
            if let known = titles[key] { return known }
            let title = DoseTitle.resolve(for: entry)
            titles[key] = title
            return title
        }
    }

    /// The fraction of `entry` still in the body at `now`, or `nil` when it
    /// is cleared or not modeled. Reads the same ``DoseEntry/modeledKinetics(substance:)``
    /// as ``ActiveSubstanceCalculator`` (supplements and unmodeled forms contribute
    /// nothing; ≤3% counts as cleared) so the card badge and the In Your System
    /// readout agree for independently cleared doses — depot doses included, on
    /// their long depot half-life. Alcohol has a shared remainder, shown in the
    /// aggregate body-load readout instead. `substance` is the catalog's
    /// resolve of `entry.substance`.
    static func remainingFraction(of entry: DoseEntry, substance: Substance?, now: Date) -> Double? {
        remainingShare(of: entry, substance: substance, now: now).fraction
    }

    /// ``remainingFraction(of:substance:now:)``, and whether the answer is
    /// settled: `nil` at `now` and at every later clock, because the dose has
    /// no modeled share at all or its modeled tail has run out.
    fileprivate static func remainingShare(
        of entry: DoseEntry, substance: Substance?, now: Date,
    ) -> (fraction: Double?, isSettled: Bool) {
        // An unknown dose has no amount to eliminate; its bubble shows no
        // remaining percentage.
        guard !entry.isUnknownDose else { return (nil, true) }
        guard let modeled = entry.modeledKinetics(substance: substance) else { return (nil, true) }
        guard modeled.kinetics.zeroOrder == nil else { return (nil, true) }

        let elapsed = now.timeIntervalSince(entry.timestamp) / 60
        let horizon = modeled.kinetics.tailMinutes(halfLives: 6)
        // The tail has run out once `elapsed` reaches `horizon`, and `elapsed`
        // only grows; a dose logged ahead of the clock has its share to come.
        guard elapsed >= 0, elapsed < horizon else { return (nil, elapsed >= horizon) }

        let uneliminated = modeled.kinetics.fractionRemaining(at: elapsed)
        guard uneliminated > 0.03 else { return (nil, false) }
        return (modeled.kinetics.fractionInBody(at: elapsed), false)
    }
}
