import SwiftData
import SwiftUI

/// Model-derived clearance status for a journal row.
enum BodyLoadStatus {
    /// Still circulating: "26% eliminated in model · threshold ~5 AM", with "33 / 110 mg" as the trailing readout.
    /// `clear` is nil when a scheduled dose comes first, so the date is not when the substance leaves.
    case eliminating(percent: Int, clear: String?, remaining: Double)
    /// Below the model's display threshold; active metabolites may persist.
    case cleared(hasActiveMetabolite: Bool = false)
    /// Insufficient half-life information to estimate clearance.
    case unmodeled
}

/// The "in your body" data for a session: which substances are still circulating
/// (with elimination state) and which have fully cleared, plus the clear-by
/// projection. Computed once and rendered by both the live section and the share
/// image, so the data behind them stays identical.
struct SessionBodyLoadModel {
    struct Active: Identifiable {
        let active: ActiveSubstance
        let displayName: String
        /// Doses logged this session (not just those still circulating).
        let count: Int
        /// The session's summed amount.
        let sessionTotal: Double
        /// Unit `sessionTotal` and `remaining` are denominated in — the unit the
        /// doses were *logged* in, not the library's default for the substance.
        /// Mirrors `Cleared.unit`: in the library's unit this row would print grams
        /// with an "mg" suffix.
        let unit: String
        /// Amount still circulating, converted into `unit`. Held here rather than
        /// read off `active.totalRemaining` so the numerator and the denominator
        /// of the readout can never be in different units.
        let remaining: Double
        /// When the summed curve drops below the clear threshold
        /// (``SessionBodyLoadModel/clearText(for:meds:now:)``), scanned once when the
        /// model is built rather than on every row render. `nil` when My Meds
        /// schedules another dose of the substance before then.
        let clearText: String?
        /// Modeled blood alcohol, for an alcohol row.
        let bloodAlcohol: BloodAlcoholEstimate?
        /// Subjective effect state when this row represents a single dose, so the
        /// PK elimination curve can offer an aligned felt-effect overlay.
        let singleDoseEffectState: ActiveSubstanceState?
        /// Prodrug → active metabolite kinetics when this row is a single logged
        /// dose of a supported prodrug.
        let prodrugKinetics: ProdrugKinetics?

        var id: String {
            "\(active.name)|\(unit)"
        }
    }

    struct Cleared: Identifiable {
        let displayName: String
        let color: Color
        let total: Double
        let unit: String
        let count: Int
        /// `true` when the row is here because no half-life is known, not
        /// because the dose wore off.
        var unmodeled: Bool = false
        /// The parent is cleared but a longer-lived active metabolite may persist.
        var hasActiveMetabolite: Bool = false

        var id: String {
            displayName
        }
    }

    var active: [Active] = []
    var cleared: [Cleared] = []

    /// What a cleared row says beside its total: a substance with no known
    /// half-life says so, and one that wore off says it only beside rows that
    /// are still active.
    func status(of row: Cleared) -> BodyLoadStatus? {
        if row.unmodeled { return .unmodeled }
        return active.isEmpty ? nil : .cleared(hasActiveMetabolite: row.hasActiveMetabolite)
    }

    var isEmpty: Bool {
        active.isEmpty && cleared.isEmpty
    }

    /// `true` when a blood-alcohol estimate is showing and was sized for the
    /// population default weight, so the screen offers to set a real one.
    var bloodAlcoholAssumesDefaultWeight: Bool {
        active.contains { $0.bloodAlcohol != nil && $0.bloodAlcohol?.weight == nil }
    }

    /// Group the session's doses per canonical substance (the calculator's own
    /// keying) and join with the live body-load result. Cheap for a session's
    /// handful of doses — the library lookups behind it are cached.
    @MainActor
    static func make(
        entries: [DoseEntry],
        colorMap: [String: Color],
        now: Date = DebugClock.now,
        singleDoseEffectState: ActiveSubstanceState? = nil,
    ) -> SessionBodyLoadModel {
        // The section rebuilds this on its own clock from the doses its screen
        // handed it, so a dose deleted since is left out before anything reads it.
        let entries = entries.filter { !$0.isGone }
        struct Group {
            var name: String
            var total = 0.0
            var unit: String
            /// The group's first dose; every later one is summed in its unit.
            var unitOf: DoseQuantity
            var count = 0
            /// Retained when `count == 1` so a single-dose active row can overlay
            /// its felt-effect curve on the PK plot.
            var loneEntry: DoseEntry?
            /// Every product title the group's doses were logged under — the
            /// user's own word for the substance (a brand, "OxyContin · crushed",
            /// or a Chinese alias like 美金刚). Empty string stands for "logged under the canonical
            /// name", so a mixed group can't be titled by one product.
            var products: Set<String> = []
        }
        // One substance in one unit family — the calculator's own keying, so a
        // substance logged in both g and mL is two rows, each in its own unit,
        // never 500 mg + 1 g read as 501 or an mL remainder labeled in grams.
        struct GroupKey: Hashable {
            let name: String
            let family: DoseQuantity.Family
        }
        var groups: [GroupKey: Group] = [:]
        // Exclude local-only routes and future-dated doses not yet taken at `now`,
        // matching `ActiveSubstanceCalculator.compute` so the active dose count
        // (`N×`) and total denominator agree with the modeled numerator and % eliminated.
        for entry in entries where !entry.route.isLocalOnly && entry.timestamp <= now {
            let substance = SubstanceLibrary.lookup(entry.substance)
            guard let dose = substance?.quantity(of: entry) ?? entry.quantity else { continue }
            let canonical = substance?.name ?? entry.substance
            let key = GroupKey(name: canonical.lowercased(), family: dose.family)
            let productName = entry.productName?.trimmingCharacters(in: .whitespaces) ?? ""
            let product = productName.isEmpty ? "" : DoseTitle.productTitle(productName, releaseForm: entry.releaseForm)
            if var group = groups[key] {
                // The key's family guarantees the two convert.
                guard let amount = dose.value(inUnitOf: group.unitOf) else { continue }
                group.total += amount
                group.count += 1
                group.loneEntry = nil
                group.products.insert(product)
                groups[key] = group
            } else {
                groups[key] = Group(
                    name: canonical, total: entry.amount, unit: entry.unit, unitOf: dose,
                    count: 1, loneEntry: entry, products: [product],
                )
            }
        }

        /// Title a group the way the dose rows above it do. Those resolve
        /// through `DoseTitle`, which honors the user's own word for the
        /// substance, so a dose logged as 美金刚 (or Concerta) titles this
        /// group by that name rather than the canonical one.
        ///
        /// A group mixing products (Concerta + Ritalin) keeps the canonical
        /// name — one brand can't title a total that isn't all that brand. A
        /// personal relabel still outranks both, via `displayName`'s own
        /// precedence.
        func title(canonical: String, products: Set<String>?) -> String {
            let shared = products.flatMap { $0.count == 1 ? $0.first : nil }
            let product = (shared?.isEmpty == false) ? shared : nil
            return CustomSubstanceStore.shared.displayName(for: canonical, fallback: product)
        }

        /// Whether anything can be said about this substance's clearance: a
        /// half-life, or a fixed clearance rate (alcohol). The calculator skips a
        /// dose it cannot model, so without this check the two reasons for being
        /// skipped are indistinguishable downstream.
        func clearanceIsModeled(_ name: String) -> Bool {
            guard let substance = SubstanceLibrary.lookup(name) else { return false }
            return PKResolver.halfLifeMinutes(substance: substance) != nil
                || SubstanceStore.shared.zeroOrderKinetics(
                    forSubstanceName: substance.name, weightKg: UserProfileStore.shared.effectiveWeightKg,
                ) != nil
        }

        let scheduled = scheduledMeds(in: entries.first?.modelContext)
        var model = SessionBodyLoadModel()
        var covered = Set<GroupKey>()
        for active in ActiveSubstanceCalculator.compute(from: entries, colorMap: colorMap, now: now) {
            let activeTotal = SubstanceLibrary.lookup(active.name)?.quantity(active.totalRemaining, unit: active.unit)
                ?? DoseQuantity(active.totalRemaining, unit: active.unit)
            let key = GroupKey(name: active.name.lowercased(), family: activeTotal.family)
            covered.insert(key)
            let group = groups[key]
            // Group values below the display threshold without asserting complete clearance.
            if active.eliminatedFraction >= clearedThreshold {
                model.cleared.append(Cleared(
                    displayName: title(canonical: active.name, products: group?.products),
                    color: active.color,
                    total: group?.total ?? active.totalDosed,
                    unit: group?.unit ?? active.unit,
                    count: group?.count ?? active.doses.count,
                    hasActiveMetabolite: SubstanceLibrary.hasActiveMetabolite(active.name),
                ))
            } else {
                // `group` counts every dose in the session; `active` counts only
                // those still circulating, so the two can settle on different
                // units when the session's first dose was skipped. Convert into
                // the displayed one.
                let unit = group?.unit ?? active.unit
                let remaining = group.flatMap { activeTotal.value(inUnitOf: $0.unitOf) } ?? active.totalRemaining
                let resolvedEffectState: ActiveSubstanceState? = if active.doses.count == 1 {
                    if let provided = singleDoseEffectState,
                       provided.canonicalName.caseInsensitiveCompare(active.name) == .orderedSame {
                        provided
                    } else if let lone = group?.loneEntry {
                        ActiveSubstanceState.from(
                            entry: lone,
                            tint: SubstancePalette.fallback(for: lone.substance),
                        )
                    } else {
                        nil
                    }
                } else {
                    nil
                }
                let prodrugKinetics: ProdrugKinetics? = active.doses.count == 1
                    ? SubstanceStore.shared.prodrugKinetics(forSubstanceName: active.name)
                    : nil
                model.active.append(Active(
                    active: active,
                    displayName: title(canonical: active.name, products: group?.products),
                    count: group?.count ?? active.doses.count,
                    sessionTotal: group?.total ?? active.totalDosed,
                    unit: unit,
                    remaining: remaining,
                    clearText: clearText(for: active, meds: scheduled[active.name.lowercased()] ?? [], now: now),
                    bloodAlcohol: BloodAlcoholEstimate.make(for: active, at: now),
                    singleDoseEffectState: resolvedEffectState,
                    prodrugKinetics: prodrugKinetics,
                ))
            }
        }
        // Substances the calculator dropped. Two different reasons, and they must
        // not read alike: a dose that wore off, and a substance with no half-life
        // to model at all. A single dose that has cleared shows nothing, but an
        // unmodelable one always does — otherwise a substance you just took
        // silently vanishes from the section.
        let dropped = groups
            .filter { key, _ in !covered.contains(key) }
            .compactMap { _, group -> Cleared? in
                let unmodeled = !clearanceIsModeled(group.name)
                guard unmodeled || group.count > 1 else { return nil }
                return Cleared(
                    displayName: title(canonical: group.name, products: group.products),
                    color: colorMap[group.name.lowercased()] ?? Theme.accent,
                    total: group.total,
                    unit: group.unit,
                    count: group.count,
                    unmodeled: unmodeled,
                )
            }
        model.cleared = (model.cleared + dropped).sorted { $0.displayName < $1.displayName }
        return model
    }

    /// Eliminated fraction at or above which this screen calls a substance fully
    /// cleared (display-only; see ``make``).
    private static let clearedThreshold = 0.95

    /// Clock/weekday time the summed multi-dose curve drops to ~3% of the total
    /// dosed — a forward scan matching the curve's superposition math. `nil`
    /// when one of `meds` is due before then: the projection covers only the
    /// doses logged so far, so for a regimen it is not when the substance leaves.
    private static func clearText(for active: ActiveSubstance, meds: [DailyDoseItem], now: Date) -> String? {
        guard let clear = projectedDate(remainingFraction: 0.03, active: active, now: now) else {
            return String(localized: "soon")
        }
        let calendar = Calendar.current
        let loggedToday = active.doses.count { $0.timestamp <= now && calendar.isDate($0.timestamp, inSameDayAs: now) }
        if scheduledDose(of: meds, before: clear, now: now, loggedToday: loggedToday, calendar: calendar) { return nil }
        return milestoneText(clear)
    }

    /// My Meds' scheduled (not as-needed) items, keyed by lowercased canonical
    /// substance name, the calculator's own keying.
    @MainActor
    private static func scheduledMeds(in context: ModelContext?) -> [String: [DailyDoseItem]] {
        guard let context, let items = try? context.fetch(FetchDescriptor<DailyDoseItem>()) else { return [:] }
        return Dictionary(grouping: items.filter { !$0.isAsNeeded }) { item in
            (SubstanceLibrary.lookup(item.substance)?.name ?? item.substance).lowercased()
        }
    }

    /// Whether one of `meds` has a dose slot after `now` and before `date`.
    ///
    /// Today, every reminder time of every due med is a slot, and the
    /// `loggedToday` doses already taken fill the earliest of them, the way
    /// adherence counts a day; an open slot still ahead of `now` is due. A dose
    /// taken early therefore fills the slot it was taken for. On a later due
    /// day the med's earliest reminder time counts (the day's start when it
    /// has none).
    static func scheduledDose(
        of meds: [DailyDoseItem], before date: Date, now: Date, loggedToday: Int = 0, calendar: Calendar = .current,
    ) -> Bool {
        guard !meds.isEmpty else { return false }
        let today = calendar.journalDay(for: now)
        /// When a med's slot falls on `day`, or the day's start for a med with no set time.
        func firing(_ minutes: Int?, on day: Date) -> Date {
            guard let minutes else { return calendar.journalDayStart(of: day) }
            return calendar.date(ofSlot: minutes, inJournalDay: day)
        }
        let todaySlots = meds
            .filter { AdherenceCalculator.isDue($0, on: today) }
            .flatMap { med in med.reminderTimesMinutes.isEmpty ? [nil] : med.reminderTimesMinutes.map(Optional.some) }
            .map { firing($0, on: today) }
            .sorted()
            .dropFirst(max(0, loggedToday))
        if todaySlots.contains(where: { $0 > now && $0 < date }) { return true }
        var day = calendar.journalDay(after: today)
        while calendar.journalDayStart(of: day) < date {
            for med in meds where AdherenceCalculator.isDue(med, on: day) {
                let earliest = med.reminderTimesMinutes.min { Calendar.journalMinutes(ofSlot: $0) < Calendar.journalMinutes(ofSlot: $1) }
                if firing(earliest, on: day) < date { return true }
            }
            day = calendar.journalDay(after: day)
        }
        return false
    }

    private static func projectedDate(remainingFraction target: Double, active: ActiveSubstance, now: Date) -> Date? {
        if let course = active.zeroOrderCourse, let first = active.doses.first,
           let zeroOrder = first.kinetics.zeroOrder {
            let mgPerUnit = zeroOrder.doseMg / first.amount
            return course.dateUntilRemaining(target * active.totalDosed * mgPerUnit * course.kinetics.bioavailability)
        }
        // A release still running (Jornay PM's 10 h lag, Concerta's core) holds the
        // dose in the body past ten half-lives of a tablet, so the horizon covers it.
        let horizonMinutes = active.doses.map { $0.kinetics.tailMinutes(halfLives: 10) }.max() ?? 0
        let stepMinutes = max(1.0, active.halfLifeMinutes.map { $0 / 200 } ?? horizonMinutes / 2_000)
        var minutesAhead = 0.0
        while minutesAhead <= horizonMinutes {
            let when = now.addingTimeInterval(minutesAhead * 60)
            let remaining = active.remaining(at: when)
            if remaining <= target * active.totalDosed { return when }
            minutesAhead += stepMinutes
        }
        return nil
    }

    /// Clock time for a same-day milestone; weekday + hour once it crosses into
    /// another day ("Fri 6 AM") — minutes are dropped there both because they're
    /// false precision that far out and because the full "Fri 6:54 AM" overflows
    /// the meta line. Also used by the dose detail's "effects ended · cleared"
    /// receipt so milestones read alike.
    ///
    /// Past the coming week the weekday name stops identifying a date and starts
    /// misnaming one: a long-acting drug clearing ~81 days out (fluoxetine's
    /// 16-day t½) would render "Sun 1 PM", which reads as *this* Sunday — an
    /// eleven-week error stated with total confidence. Beyond that horizon the
    /// calendar date is the only honest form, and the hour is dropped with it
    /// (a to-the-hour claim months out is noise).
    static func milestoneText(_ date: Date, now: Date = DebugClock.now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        let daysAhead = calendar.dateComponents([.day], from: now, to: date).day ?? 0
        guard daysAhead < 6 else {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.weekday(.abbreviated).hour())
    }
}
