import Foundation

// MARK: - Codable types

/// One route of a PsychonautWiki custom substance, as a custom unit's
/// `roaInfos` holds it: the dose tiers and phase durations its owner entered
/// for that route. Every field decodes on its own, since PsychonautWiki's iOS
/// and Android journals and their versions differ in what they write; an
/// element with no route is dropped by the array that holds it.
nonisolated struct PsyLogRoaInfo: Codable, Equatable {
    var id: Int?
    /// Epoch milliseconds.
    var creationDate: Int64?
    /// PsychonautWiki's route name (`"ORAL"`, `"INSUFFLATED"`, …).
    var administrationRoute: String
    var doseInfo: PsyLogRoaDose?
    var durationInfo: PsyLogRoaDuration?

    private enum CodingKeys: String, CodingKey {
        case id
        case creationDate
        case administrationRoute
        case route
        case doseInfo
        case dose
        case durationInfo
        case duration
    }

    init(
        id: Int?,
        creationDate: Int64?,
        administrationRoute: String,
        doseInfo: PsyLogRoaDose?,
        durationInfo: PsyLogRoaDuration?,
    ) {
        self.id = id
        self.creationDate = creationDate
        self.administrationRoute = administrationRoute
        self.doseInfo = doseInfo
        self.durationInfo = durationInfo
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawRoute = (try? c.decodeIfPresent(String.self, forKey: .administrationRoute))
            ?? (try? c.decodeIfPresent(String.self, forKey: .route))
        guard let route = rawRoute?.trimmingCharacters(in: .whitespacesAndNewlines), !route.isEmpty else {
            throw DecodingError.keyNotFound(
                CodingKeys.administrationRoute,
                DecodingError.Context(codingPath: c.codingPath, debugDescription: "A route needs its administrationRoute"),
            )
        }
        administrationRoute = route
        id = try? c.decodeIfPresent(Int.self, forKey: .id)
        creationDate = try? c.decodeIfPresent(Int64.self, forKey: .creationDate)
        doseInfo = (try? c.decodeIfPresent(PsyLogRoaDose.self, forKey: .doseInfo))
            ?? (try? c.decodeIfPresent(PsyLogRoaDose.self, forKey: .dose))
        durationInfo = (try? c.decodeIfPresent(PsyLogRoaDuration.self, forKey: .durationInfo))
            ?? (try? c.decodeIfPresent(PsyLogRoaDuration.self, forKey: .duration))
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encodeIfPresent(creationDate, forKey: .creationDate)
        try c.encode(administrationRoute, forKey: .administrationRoute)
        try c.encodeIfPresent(doseInfo, forKey: .doseInfo)
        if let durationInfo {
            try c.encode(durationInfo, forKey: .durationInfo)
        } else {
            try c.encodeNil(forKey: .durationInfo)
        }
    }
}

/// A route's dose tiers as PsychonautWiki keeps them: where each tier starts,
/// in the custom substance's unit. A tier ends where the next one starts.
nonisolated struct PsyLogRoaDose: Codable, Equatable {
    var lightMin: Double?
    var commonMin: Double?
    var strongMin: Double?
    var heavyMin: Double?
    /// The unit the tiers are in, for a file that names one beside them.
    var units: String?

    private enum CodingKeys: String, CodingKey {
        case lightMin
        case commonMin
        case strongMin
        case heavyMin
        case units
        case unit
    }

    init(lightMin: Double?, commonMin: Double?, strongMin: Double?, heavyMin: Double?, units: String? = nil) {
        self.lightMin = lightMin
        self.commonMin = commonMin
        self.strongMin = strongMin
        self.heavyMin = heavyMin
        self.units = units
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lightMin = try? c.decodeIfPresent(Double.self, forKey: .lightMin)
        commonMin = try? c.decodeIfPresent(Double.self, forKey: .commonMin)
        strongMin = try? c.decodeIfPresent(Double.self, forKey: .strongMin)
        heavyMin = try? c.decodeIfPresent(Double.self, forKey: .heavyMin)
        let rawUnits = (try? c.decodeIfPresent(String.self, forKey: .units))
            ?? (try? c.decodeIfPresent(String.self, forKey: .unit))
        let trimmed = rawUnits?.trimmingCharacters(in: .whitespacesAndNewlines)
        units = trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Writes the four tier starts PsychonautWiki's journals read, and
    /// ``units`` only when set.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(lightMin, forKey: .lightMin)
        try c.encodeIfPresent(commonMin, forKey: .commonMin)
        try c.encodeIfPresent(strongMin, forKey: .strongMin)
        try c.encodeIfPresent(heavyMin, forKey: .heavyMin)
        try c.encodeIfPresent(units, forKey: .units)
    }
}

/// A route's phase durations as PsychonautWiki keeps them, each in its own unit.
nonisolated struct PsyLogRoaDuration: Codable, Equatable {
    var onset: PsyLogDurationRange?
    var comeup: PsyLogDurationRange?
    var peak: PsyLogDurationRange?
    var offset: PsyLogDurationRange?
    var total: PsyLogDurationRange?
    var afterglow: PsyLogDurationRange?

    private enum CodingKeys: String, CodingKey {
        case onset
        case comeup
        case peak
        case offset
        case total
        case afterglow
    }

    init(
        onset: PsyLogDurationRange?,
        comeup: PsyLogDurationRange?,
        peak: PsyLogDurationRange?,
        offset: PsyLogDurationRange?,
        total: PsyLogDurationRange? = nil,
        afterglow: PsyLogDurationRange? = nil,
    ) {
        self.onset = onset
        self.comeup = comeup
        self.peak = peak
        self.offset = offset
        self.total = total
        self.afterglow = afterglow
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        onset = try? c.decodeIfPresent(PsyLogDurationRange.self, forKey: .onset)
        comeup = try? c.decodeIfPresent(PsyLogDurationRange.self, forKey: .comeup)
        peak = try? c.decodeIfPresent(PsyLogDurationRange.self, forKey: .peak)
        offset = try? c.decodeIfPresent(PsyLogDurationRange.self, forKey: .offset)
        total = try? c.decodeIfPresent(PsyLogDurationRange.self, forKey: .total)
        afterglow = try? c.decodeIfPresent(PsyLogDurationRange.self, forKey: .afterglow)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(onset, forKey: .onset)
        try c.encodeIfPresent(comeup, forKey: .comeup)
        try c.encodeIfPresent(peak, forKey: .peak)
        try c.encodeIfPresent(offset, forKey: .offset)
        try c.encodeIfPresent(total, forKey: .total)
        try c.encodeIfPresent(afterglow, forKey: .afterglow)
    }
}

/// One phase's length: `min` to `max` in `units`, which PsychonautWiki's
/// Android journal writes in capitals (`"MINUTES"`) and its iOS journal in
/// lowercase.
nonisolated struct PsyLogDurationRange: Codable, Equatable {
    var min: Double?
    var max: Double?
    var units: String?

    private enum CodingKeys: String, CodingKey {
        case min
        case max
        case units
        case unit
    }

    init(min: Double?, max: Double?, units: String?) {
        self.min = min
        self.max = max
        self.units = units
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        min = try? c.decodeIfPresent(Double.self, forKey: .min)
        max = try? c.decodeIfPresent(Double.self, forKey: .max)
        units = (try? c.decodeIfPresent(String.self, forKey: .units))
            ?? (try? c.decodeIfPresent(String.self, forKey: .unit))
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(min, forKey: .min)
        try c.encodeIfPresent(max, forKey: .max)
        try c.encodeIfPresent(units, forKey: .units)
    }

    /// The bounds in minutes, a missing one taking the other's value; `nil`
    /// with no bound, or a unit this can't convert.
    var minutes: (low: Double, high: Double)? {
        guard let bound = min ?? max,
              let low = Self.toMinutes(bound, units: units),
              let high = Self.toMinutes(max ?? bound, units: units) else { return nil }
        return (low, high)
    }

    /// `value` of `units` in minutes. The unit is seconds, minutes, hours or
    /// days, singular, plural or abbreviated, in any case.
    static func toMinutes(_ value: Double, units: String?) -> Double? {
        switch units?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "seconds", "second", "secs", "sec", "s": value / 60
        case "minutes", "minute", "mins", "min", "m": value
        case "hours", "hour", "hrs", "hr", "h": value * 60
        case "days", "day", "d": value * 1440
        default: nil
        }
    }
}

/// An array element that decodes to `nil` where it can't be read, so one
/// malformed element costs only itself.
nonisolated struct PsyLogLenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

// MARK: - Mapping

/// How a PsychonautWiki custom substance's `roaInfos` become a Piru custom
/// substance, and back: one ``RouteOverride`` per route, built from the same
/// numbers the way the custom substance form builds one
/// (``CustomSubstanceDraft/buildDoses(from:)``,
/// ``CustomSubstanceDraft/buildDuration(from:)``).
enum PsyLogCustomRoutes {
    /// The per-route overrides `roaInfos` carry, and the order their routes
    /// first appear in. The first entry for a route wins; a route Piru has no
    /// case for is skipped. A route whose tiers name a unit other than `unit`
    /// keeps it as its own unit.
    static func overrides(
        from roaInfos: [PsyLogRoaInfo], unit: String,
    ) -> (overrides: [RouteOfAdministration: RouteOverride], order: [RouteOfAdministration]) {
        var overrides: [RouteOfAdministration: RouteOverride] = [:]
        var order: [RouteOfAdministration] = []
        for info in roaInfos {
            let route = RouteOfAdministration.from(string: info.administrationRoute)
            guard route != .other, overrides[route] == nil else { continue }
            let doses = info.doseInfo.flatMap(doseRange)
            let duration = info.durationInfo.flatMap(durationProfile)
            let routeUnit = info.doseInfo?.units.flatMap { $0 == unit ? nil : $0 }
            let override = RouteOverride(unit: doses == nil ? nil : routeUnit, doses: doses, duration: duration)
            guard override.hasAnyValue else { continue }
            overrides[route] = override
            order.append(route)
        }
        return (overrides, order)
    }

    /// The custom substance a PsychonautWiki file defines, shaped as the form
    /// saves one: every route in ``CustomSubstanceEntry/routeOverrides``, and
    /// the default route's doses and durations also on the entry.
    /// `loggedRoute` is the route the file logs it by most; without one the
    /// first route its `roaInfos` describe is the default.
    static func entry(
        name: String,
        unit: String,
        notes: String,
        roaInfos: [PsyLogRoaInfo],
        loggedRoute: RouteOfAdministration?,
    ) -> CustomSubstanceEntry {
        let routes = overrides(from: roaInfos, unit: unit)
        let defaultRoute = loggedRoute ?? routes.order.first ?? .oral
        return CustomSubstanceEntry(
            name: name,
            defaultRoute: defaultRoute,
            unit: unit,
            notes: notes,
            doses: routes.overrides[defaultRoute]?.doses,
            duration: routes.overrides[defaultRoute]?.duration,
            routeOverrides: routes.overrides,
        )
    }

    /// `existing` with each field it leaves empty taken from `imported`: its
    /// notes, and per route its doses (only where both measure the route in
    /// the same unit) and its durations. Nothing `existing` states is
    /// replaced, and no route gains a unit of its own. `nil` when there is
    /// nothing to fill, or `existing` is a combination product.
    static func filling(_ existing: CustomSubstanceEntry, from imported: CustomSubstanceEntry) -> CustomSubstanceEntry? {
        guard !existing.isCombination else { return nil }
        var merged = existing
        var changed = false
        if existing.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !imported.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            merged.notes = imported.notes
            changed = true
        }
        var overrides = existing.effectiveRouteOverrides
        for (route, incoming) in imported.effectiveRouteOverrides {
            let current = overrides[route]
            let existingUnit = current?.unit ?? existing.unit
            let incomingUnit = incoming.unit ?? imported.unit
            let sameUnit = existingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(incomingUnit.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
            let filled = RouteOverride(
                unit: current?.unit,
                doses: current?.doses ?? (sameUnit ? incoming.doses : nil),
                duration: current?.duration ?? incoming.duration,
            )
            guard filled.hasAnyValue, filled != current else { continue }
            overrides[route] = filled
            changed = true
        }
        guard changed else { return nil }
        merged.routeOverrides = overrides
        merged.doses = overrides[merged.defaultRoute]?.doses
        merged.duration = overrides[merged.defaultRoute]?.duration
        return merged
    }

    /// `custom`'s routes as PsychonautWiki `roaInfos`, default route first.
    /// A route goes out only with all four tier starts, in the substance's
    /// own unit: PsychonautWiki's Android journal refuses a whole file whose
    /// route lacks one. Durations go out with all four phases, in minutes.
    /// Each route takes the next of `nextID`.
    ///
    /// Topical goes out as TRANSDERMAL, PsychonautWiki having no topical
    /// route, so it comes last and gives way to a Transdermal route of the
    /// substance's own.
    static func roaInfos(for custom: CustomSubstanceEntry, creationDate: Int64, nextID: inout Int) -> [PsyLogRoaInfo] {
        let overrides = custom.effectiveRouteOverrides
        let ordered = [custom.defaultRoute] + RouteOfAdministration.allCases.filter { $0 != custom.defaultRoute }
        let routes = ordered.filter { $0 != .topical } + ordered.filter { $0 == .topical }
        var written: Set<String> = []
        var infos: [PsyLogRoaInfo] = []
        for route in routes where route != .other {
            guard let override = overrides[route], let doses = override.doses,
                  (override.unit ?? custom.unit).caseInsensitiveCompare(custom.unit) == .orderedSame,
                  let tiers = psyLogDose(doses) else { continue }
            let name = route.psylogName
            guard written.insert(name).inserted else { continue }
            infos.append(PsyLogRoaInfo(
                id: nextID,
                creationDate: creationDate,
                administrationRoute: name,
                doseInfo: tiers,
                durationInfo: override.duration.flatMap(psyLogDuration),
            ))
            nextID += 1
        }
        return infos
    }

    // MARK: Conversions

    private static func doseRange(_ dose: PsyLogRoaDose) -> DoseRange? {
        CustomSubstanceDraft.buildDoses(from: CustomSubstanceDraft.DoseTierFields(
            lightMin: dose.lightMin,
            lightMax: dose.commonMin,
            commonMin: dose.commonMin,
            commonMax: dose.strongMin,
            strongMin: dose.strongMin,
            strongMax: dose.heavyMin,
            heavy: dose.heavyMin,
        ))
    }

    private static func durationProfile(_ duration: PsyLogRoaDuration) -> DurationProfile? {
        let onset = duration.onset?.minutes
        let comeup = duration.comeup?.minutes
        let peak = duration.peak?.minutes
        let offset = duration.offset?.minutes
        let afterglow = duration.afterglow?.minutes
        let total = duration.total?.minutes
        return CustomSubstanceDraft.buildDuration(from: CustomSubstanceDraft.DurationFields(
            hasDuration: true,
            onsetMin: onset?.low,
            onsetMax: onset?.high,
            comeupMin: comeup?.low,
            comeupMax: comeup?.high,
            peakMin: peak?.low,
            peakMax: peak?.high,
            offsetMin: offset?.low,
            offsetMax: offset?.high,
            afterglowMin: afterglow?.low,
            afterglowMax: afterglow?.high,
            totalMin: total?.low,
            totalMax: total?.high,
        ))
    }

    /// A ladder's tier starts. A tier with no range of its own starts where
    /// the one below it ends.
    private static func psyLogDose(_ doses: DoseRange) -> PsyLogRoaDose? {
        guard let light = doses.light?.lowerBound,
              let common = doses.common?.lowerBound ?? doses.light?.upperBound,
              let strong = doses.strong?.lowerBound ?? doses.common?.upperBound,
              let heavy = doses.heavy ?? doses.strong?.upperBound else { return nil }
        return PsyLogRoaDose(lightMin: light, commonMin: common, strongMin: strong, heavyMin: heavy)
    }

    private static func psyLogDuration(_ duration: DurationProfile) -> PsyLogRoaDuration? {
        func range(_ phase: DurationRange?) -> PsyLogDurationRange? {
            // In capitals, as the route names are: a reader strict enough to need
            // "ORAL" decodes the units by the same enum names.
            phase.map { PsyLogDurationRange(min: $0.min, max: $0.max, units: "MINUTES") }
        }
        guard let onset = range(duration.onset), let comeup = range(duration.comeup),
              let peak = range(duration.peak), let offset = range(duration.offset) else { return nil }
        return PsyLogRoaDuration(
            onset: onset, comeup: comeup, peak: peak, offset: offset,
            total: range(duration.total), afterglow: range(duration.afterglow),
        )
    }
}
