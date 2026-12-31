import Foundation

// MARK: - TripSit JSON Schema (subset)

private struct RawTripSitDrug: Decodable {
    let aliases: [String]?
    let categories: [String]?
    let formattedDose: [String: [String: String]]?
    let formattedDuration: RawTiming?
    let formattedOnset: RawTiming?
    let formattedAftereffects: RawTiming?
    let properties: RawProperties?
    let pweffects: [String: String]?

    enum CodingKeys: String, CodingKey {
        case aliases
        case categories
        case properties
        case pweffects
        case formattedDose = "formatted_dose"
        case formattedDuration = "formatted_duration"
        case formattedOnset = "formatted_onset"
        case formattedAftereffects = "formatted_aftereffects"
    }
}

private struct DynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

/// TripSit timing objects come in two shapes:
///   flat:      `{ "value": "3-5", "_unit": "hours" }`
///   per-route: `{ "Oral": "3-5", "Insufflated": "1-2", "_unit": "hours" }`
private struct RawTiming: Decodable {
    let unit: String?
    let flatValue: String?
    let byRoute: [String: String]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicCodingKey.self)
        var unit: String?
        var flatValue: String?
        var byRoute: [String: String] = [:]
        for key in container.allKeys {
            guard let str = try? container.decode(String.self, forKey: key) else { continue }
            switch key.stringValue {
            case "_unit": unit = str
            case "value": flatValue = str
            default: byRoute[key.stringValue] = str
            }
        }
        self.unit = unit
        self.flatValue = flatValue
        self.byRoute = byRoute
    }

    /// Map a TripSit timing route key (e.g. "Insufflated_IR", "Oral_MAOI") to a
    /// canonical route name. Non-route keys like "Parent" / "Metabolites" map to "other".
    static func mapRouteKey(_ key: String) -> String {
        let direct = RouteMapper.map(key)
        if direct != "other" { return direct }
        let base = key.lowercased().split(separator: "_").first.map(String.init) ?? key
        return RouteMapper.map(base)
    }

    func value(forRawRoute rawRoute: String, mappedRoute: String) -> String? {
        if let flatValue { return flatValue }
        let lowerRaw = rawRoute.lowercased()
        let sortedKeys = byRoute.keys.sorted()
        if let exact = sortedKeys.first(where: { $0.lowercased() == lowerRaw }) {
            return byRoute[exact]
        }
        // Prefer immediate-release / plain keys over extended-release variants when
        // collapsing multiple timing keys onto one canonical route.
        let matching = sortedKeys.filter { Self.mapRouteKey($0) == mappedRoute }
        if let preferred = matching.first(where: {
            let l = $0.lowercased()
            return !l.hasSuffix("_er") && !l.hasSuffix("_xr") && !l.hasSuffix("_maoi")
        }) {
            return byRoute[preferred]
        }
        if let first = matching.first {
            return byRoute[first]
        }
        return nil
    }
}

private struct RawProperties: Decodable {
    let summary: String?
    let halfLife: String?
    let bioavailability: String?
    enum CodingKeys: String, CodingKey {
        case summary
        case bioavailability
        case halfLife = "half-life"
    }
}

// MARK: - Source

/// Fetches and converts the TripSit `drugs.json` snapshot.
struct TripSitSource {
    let cache: HTTPCache
    private let url = URL(string: "https://raw.githubusercontent.com/TripSit/drugs/master/drugs.json")!

    func fetch() async throws -> [SourcedSubstance] {
        Log.info("TripSit: fetching \(url.absoluteString)")
        let data = try await cache.fetch(url: url, scope: "tripsit")
        Log.info("TripSit: \(data.count / 1_024) KB downloaded/cached")

        let dict = try JSONDecoder().decode([String: RawTripSitDrug].self, from: data)
        Log.info("TripSit: \(dict.count) raw entries")

        var out: [SourcedSubstance] = []
        out.reserveCapacity(dict.count)
        for rawName in dict.keys.sorted() {
            let raw = dict[rawName]!
            // TripSit includes pseudo-entries with no actual data and bookkeeping
            // keys like "categories". Skip ones with no aliases/categories/dose.
            let hasAnyData = (raw.aliases?.isEmpty == false)
                || (raw.categories?.isEmpty == false)
                || (raw.formattedDose?.isEmpty == false)
                || raw.formattedDuration != nil
                || raw.formattedOnset != nil
                || raw.formattedAftereffects != nil
                || (raw.properties?.summary != nil)
            guard hasAnyData else { continue }

            // Skip TripSit's internal keys (no compound named "categories" exists).
            let lname = rawName.lowercased()
            if ["categories", "drug name", "tripsit"].contains(lname) { continue }

            let name = displayName(rawName)
            let aliases = (raw.aliases ?? []).filter { !$0.isEmpty }

            // Route → DoseRange + per-route timings. TripSit gives us dose by named tier
            // in mg/g/µg and timings either flat or keyed by route.
            // Iterate routes in sorted order so output is deterministic.
            var routes: [JSONRoute] = []
            var seenMappedRoutes = Set<String>()
            if let doseByRoute = raw.formattedDose {
                for rawRoute in doseByRoute.keys.sorted() {
                    let levels = doseByRoute[rawRoute]!
                    let route = RouteMapper.map(rawRoute)
                    seenMappedRoutes.insert(route)
                    var dose = JSONDoseRange()
                    var unit = "mg"
                    // Sort level keys so the final `unit` value (last write
                    // wins) is deterministic.
                    for level in levels.keys.sorted() {
                        let str = levels[level]!
                        guard let p = DoseParser.parse(str) else { continue }
                        unit = p.unit
                        let range: JSONRange? = (p.max.map { JSONRange(p.min, $0) })
                        switch level.lowercased() {
                        case "threshold": dose.threshold = p.min
                        case "light": dose.light = range ?? JSONRange(p.min, p.min)
                        case "common": dose.common = range ?? JSONRange(p.min, p.min)
                        case "strong": dose.strong = range ?? JSONRange(p.min, p.min)
                        case "heavy": dose.heavy = p.min
                        default: break
                        }
                    }
                    let duration = parseDuration(
                        rawRoute: rawRoute,
                        mappedRoute: route,
                        value: raw.formattedDuration,
                        onset: raw.formattedOnset,
                        after: raw.formattedAftereffects,
                    )
                    routes.append(JSONRoute(
                        route: route, unit: unit, doses: dose, duration: duration,
                    ))
                }
            }

            // Recover per-route timings for routes that have no formatted_dose entry,
            // plus flat timings when formatted_dose is absent.
            let timingRouteKeys = Set(
                (raw.formattedDuration?.byRoute.keys.map(\.self) ?? [])
                    + (raw.formattedOnset?.byRoute.keys.map(\.self) ?? [])
                    + (raw.formattedAftereffects?.byRoute.keys.map(\.self) ?? []),
            )
            var extraByMapped: [String: String] = [:]
            for rawKey in timingRouteKeys.sorted() {
                let mapped = RawTiming.mapRouteKey(rawKey)
                guard mapped != "other", !seenMappedRoutes.contains(mapped) else { continue }
                if extraByMapped[mapped] == nil {
                    extraByMapped[mapped] = rawKey
                }
            }
            for mapped in extraByMapped.keys.sorted() {
                let rawKey = extraByMapped[mapped]!
                if let duration = parseDuration(
                    rawRoute: rawKey,
                    mappedRoute: mapped,
                    value: raw.formattedDuration,
                    onset: raw.formattedOnset,
                    after: raw.formattedAftereffects,
                ) {
                    routes.append(JSONRoute(
                        route: mapped, unit: "mg", doses: JSONDoseRange(), duration: duration,
                    ))
                    seenMappedRoutes.insert(mapped)
                }
            }
            if routes.isEmpty {
                if let duration = parseDuration(
                    rawRoute: "Oral",
                    mappedRoute: "oral",
                    value: raw.formattedDuration,
                    onset: raw.formattedOnset,
                    after: raw.formattedAftereffects,
                ) {
                    routes.append(JSONRoute(
                        route: "oral", unit: "mg", doses: JSONDoseRange(), duration: duration,
                    ))
                }
            }

            let category = CategoryMapper.map(labels: raw.categories ?? [], name: name)
            let halfLifeMinutes = parseHalfLifeMinutes(raw.properties?.halfLife)
            let defaultRoute = routes.first?.route ?? "oral"

            var effects = extractEffects(raw.pweffects)
            // Append the TripSit summary as a synthetic effect-style note if
            // we have nothing else — keeps the detail view from looking empty.
            if effects.isEmpty, let s = raw.properties?.summary, !s.isEmpty {
                effects.append(s)
            }

            var tags = Tagger.tags(for: name, sourceClasses: raw.categories ?? [])
            // Carry TripSit's modifier flags through as tags.
            for cat in raw.categories ?? [] {
                let l = cat.lowercased().trimmingCharacters(in: .whitespaces)
                if CategoryMapper.modifierLabels.contains(l) { tags.append(l) }
            }
            tags = Tagger.merge(tags)

            let warnings = SafetyWarnings.warnings(for: name, tags: tags)
            effects.append(contentsOf: warnings)

            let sub = BundledSubstance(
                name: name,
                aliases: aliases,
                category: category,
                defaultRoute: defaultRoute,
                routes: routes,
                effects: effects,
                halfLifeMinutes: halfLifeMinutes,
                sources: ["TripSit drugs.json: https://github.com/TripSit/drugs"],
                tags: tags,
            )
            out.append(SourcedSubstance(
                substance: sub,
                provenance: .tripSit,
                inchiKey: nil, pubchemCID: nil, cas: nil,
            ))
        }
        Log.info("TripSit: emitted \(out.count) sourced entries")
        return out
    }

    // MARK: - Helpers

    private static let canonicalAcronyms: [String: String] = {
        let names = [
            "LSD",
            "MDMA",
            "MDA",
            "DMT",
            "PCP",
            "2C-B",
            "2C-E",
            "2C-I",
            "2C-T-7",
            "DOI",
            "DOM",
            "DOB",
            "DOC",
            "JWH",
            "JWH-018",
            "NBOMe",
            "5-MeO-DMT",
            "5-MeO-DiPT",
            "GHB",
            "GBL",
            "MXE",
            "DXM",
            "AMT",
            "DPT",
            "DiPT",
        ]
        return Dictionary(uniqueKeysWithValues: names.map { ($0.uppercased(), $0) })
    }()

    private func displayName(_ raw: String) -> String {
        // TripSit names are usually lowercase ("2c-b"). Title-case but preserve
        // recognizable acronyms with their exact chemistry casing.
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return s }
        if let canonical = Self.canonicalAcronyms[s.uppercased()] { return canonical }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private func parseHalfLifeMinutes(_ raw: String?) -> Double? {
        guard let raw = raw?.lowercased() else { return nil }
        // Examples: "3-5 hours", "12-15 hours", "30-60 minutes"
        let r = NSRange(raw.startIndex ..< raw.endIndex, in: raw)
        let pat = try! NSRegularExpression(pattern: #"([0-9]+(?:\.[0-9]+)?)\s*(?:[-–]\s*([0-9]+(?:\.[0-9]+)?))?\s*(hour|hr|h|minute|min|m|day|d)"#)
        guard let m = pat.firstMatch(in: raw, range: r),
              let r0 = Range(m.range(at: 1), in: raw),
              let lo = Double(raw[r0]) else { return nil }
        var hi = lo
        if m.range(at: 2).location != NSNotFound, let r1 = Range(m.range(at: 2), in: raw), let v = Double(raw[r1]) { hi = v }
        guard let r2 = Range(m.range(at: 3), in: raw) else { return nil }
        let unit = String(raw[r2])
        let midpoint = (lo + hi) / 2
        switch unit {
        case "hour", "hr", "h": return midpoint * 60
        case "minute", "min", "m": return midpoint
        case "day", "d": return midpoint * 60 * 24
        default: return nil
        }
    }

    private func extractEffects(_ map: [String: String]?) -> [String] {
        guard let map else { return [] }
        var out: [String] = []
        for key in map.keys {
            // PsychonautWiki URLs: extract the path component.
            if key.contains("/wiki/"), let last = key.components(separatedBy: "/wiki/").last {
                let pretty = last.replacingOccurrences(of: "_", with: " ").removingPercentEncoding ?? last
                if !pretty.isEmpty { out.append(pretty) }
            } else if !key.isEmpty {
                out.append(key)
            }
        }
        return out.sorted()
    }

    private func parseDuration(
        rawRoute: String,
        mappedRoute: String,
        value: RawTiming?,
        onset: RawTiming?,
        after: RawTiming?,
    ) -> JSONDurationProfile? {
        /// Convert "{value: '3-5', _unit: 'hours'}" or per-route map → JSONDurationRange in minutes.
        func toMinutes(_ t: RawTiming?) -> JSONDurationRange? {
            guard let t,
                  let v = t.value(forRawRoute: rawRoute, mappedRoute: mappedRoute),
                  let rawUnit = t.unit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !rawUnit.isEmpty else { return nil }
            let parts = v.replacingOccurrences(of: "+", with: "")
                .components(separatedBy: CharacterSet(charactersIn: "-–—"))
            guard let lo = Double(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
            let hi = parts.count > 1 ? (Double(parts[1].trimmingCharacters(in: .whitespaces)) ?? lo) : lo
            let factor: Double
            switch rawUnit {
            case "h", "hr", "hrs", "hour", "hours": factor = 60
            case "m", "min", "mins", "minute", "minutes": factor = 1
            case "s", "sec", "secs", "second", "seconds": factor = 1.0 / 60.0
            case "d", "day", "days": factor = 1_440
            default: return nil
            }
            return JSONDurationRange(min: lo * factor, max: hi * factor)
        }
        let p = JSONDurationProfile(
            onset: toMinutes(onset),
            comeup: nil, peak: nil, offset: nil,
            afterglow: toMinutes(after),
            total: toMinutes(value),
        )
        return p.isEmpty ? nil : p
    }
}
