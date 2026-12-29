import Foundation
import SwiftData

// MARK: - PsyLog Color Mapping

enum PsyLogColorMap {
    /// PsychonautWiki's `SubstanceColor` palette, by raw value. PW decodes a
    /// color strictly, so one name outside its enum makes it reject the file.
    static let palette: [String: Oklch] = [
        "BLUE": Oklch(l: 0.6028, c: 0.2177, h: 257.42),
        "PURPLE": Oklch(l: 0.6149, c: 0.2129, h: 312.41),
        "PINK": Oklch(l: 0.6497, c: 0.2383, h: 17.90),
        "RED": Oklch(l: 0.6542, c: 0.2321, h: 28.66),
        "ORANGE": Oklch(l: 0.7652, c: 0.1752, h: 62.57),
        "YELLOW": Oklch(l: 0.8652, c: 0.1768, h: 90.38),
        "GREEN": Oklch(l: 0.7303, c: 0.1944, h: 147.44),
        "CYAN": Oklch(l: 0.7291, c: 0.1265, h: 210.82),
        "MINT": Oklch(l: 0.7481, c: 0.1296, h: 189.03),
        "TEAL": Oklch(l: 0.6998, c: 0.1109, h: 212.72),
        "INDIGO": Oklch(l: 0.5295, c: 0.1910, h: 278.34),
        "BROWN": Oklch(l: 0.6322, c: 0.0643, h: 72.82),
        "DEEP_PINK": Oklch(l: 0.6549, c: 0.2613, h: 356.94),
        "MAGENTA": Oklch(l: 0.6062, c: 0.2298, h: 9.63),
        "FUCHSIA": Oklch(l: 0.5592, c: 0.2131, h: 354.74),
        "FIRE_ENGINE_RED": Oklch(l: 0.5482, c: 0.2058, h: 25.52),
        "MAROON": Oklch(l: 0.3767, c: 0.1546, h: 29.23),
        "CINNABAR": Oklch(l: 0.6129, c: 0.2000, h: 29.14),
        "BYZANTIUM": Oklch(l: 0.4062, c: 0.1244, h: 335.43),
        "JAZZBERRY_JAM": Oklch(l: 0.4738, c: 0.1881, h: 356.64),
        "DARK_MAGENTA": Oklch(l: 0.4468, c: 0.2053, h: 328.36),
        "HELIOTROPE": Oklch(l: 0.7324, c: 0.2174, h: 317.96),
        "DEEP_LAVENDER": Oklch(l: 0.7437, c: 0.1161, h: 321.55),
        "LIME_GREEN": Oklch(l: 0.7419, c: 0.2286, h: 142.83),
        "ROYAL_BLUE": Oklch(l: 0.5598, c: 0.1882, h: 266.40),
        "AUBURN": Oklch(l: 0.4806, c: 0.1597, h: 25.56),
        "BLUE_VIOLET": Oklch(l: 0.5338, c: 0.2503, h: 301.37),
        "BRONZE": Oklch(l: 0.6661, c: 0.1315, h: 61.29),
        "CORAL": Oklch(l: 0.7351, c: 0.1680, h: 40.25),
        "DARK_GOLD": Oklch(l: 0.6521, c: 0.1322, h: 81.57),
        "DARK_OLIVE_GREEN": Oklch(l: 0.4955, c: 0.0896, h: 126.19),
        "DARK_ORANGE": Oklch(l: 0.7505, c: 0.1791, h: 58.28),
        "DARK_TURQUOISE": Oklch(l: 0.7719, c: 0.1314, h: 196.64),
        "DARK_VIOLET": Oklch(l: 0.5149, c: 0.2607, h: 309.81),
        "DODGER_BLUE": Oklch(l: 0.6520, c: 0.1901, h: 253.21),
        "FOREST_GREEN": Oklch(l: 0.5578, c: 0.1688, h: 142.89),
        "GOLD": Oklch(l: 0.8868, c: 0.1822, h: 95.33),
        "GRAYISH_MAGENTA": Oklch(l: 0.6262, c: 0.0529, h: 338.44),
        "HOT_PINK": Oklch(l: 0.7283, c: 0.1971, h: 351.99),
        "JUNGLE_GREEN": Oklch(l: 0.6641, c: 0.1218, h: 169.38),
        "KHAKI": Oklch(l: 0.7675, c: 0.0980, h: 104.51),
        "LIGHT_SEA_GREEN": Oklch(l: 0.6912, c: 0.1142, h: 188.96),
        "LIME": Oklch(l: 0.8664, c: 0.2948, h: 142.50),
        "MOSS_GREEN": Oklch(l: 0.6583, c: 0.0883, h: 120.51),
        "OLIVE": Oklch(l: 0.5807, c: 0.1266, h: 109.77),
        "OLIVE_DRAB": Oklch(l: 0.5995, c: 0.1374, h: 126.32),
        "ORANGE_RED": Oklch(l: 0.6602, c: 0.2294, h: 35.40),
        "RUST": Oklch(l: 0.5351, c: 0.1625, h: 39.51),
        "SADDLE_BROWN": Oklch(l: 0.4708, c: 0.1121, h: 50.85),
        "SEA_GREEN": Oklch(l: 0.5685, c: 0.1187, h: 154.95),
        "TOMATO": Oklch(l: 0.6962, c: 0.1955, h: 32.32),
    ]

    /// The PsyLog color nearest `tint`, by Oklab distance. PsyLog stores a
    /// name from its fixed palette, so any Piru color exports as the closest
    /// one it has.
    static func name(nearest tint: P3Color) -> String {
        let target = oklab(Oklch(displayP3: tint))
        var closest = "BLUE"
        var minDistance = Double.greatestFiniteMagnitude
        for (name, color) in palette {
            let candidate = oklab(color)
            let distance = pow(target.l - candidate.l, 2) + pow(target.a - candidate.a, 2) + pow(target.b - candidate.b, 2)
            if distance < minDistance { minDistance = distance; closest = name }
        }
        return closest
    }

    private static func oklab(_ color: Oklch) -> (l: Double, a: Double, b: Double) {
        let radians = color.h * .pi / 180
        return (color.l, color.c * cos(radians), color.c * sin(radians))
    }
}

// MARK: - Route Mapping

private extension RouteOfAdministration {
    var psylogName: String {
        switch self {
        case .oral: "ORAL"
        case .sublingual: "SUBLINGUAL"
        // PsychonautWiki's journal `AdministrationRoute` has BUCCAL, so this
        // round-trips rather than degrading to ORAL.
        case .buccal: "BUCCAL"
        case .insufflation: "INSUFFLATED"
        case .inhalation: "INHALED"
        case .intravenous: "INTRAVENOUS"
        case .intramuscular: "INTRAMUSCULAR"
        case .subcutaneous: "SUBCUTANEOUS"
        case .transdermal: "TRANSDERMAL"
        // PsychonautWiki's journal `AdministrationRoute` has no TOPICAL case.
        case .topical: "TRANSDERMAL"
        case .rectal: "RECTAL"
        case .other: "ORAL"
        }
    }
}

// MARK: - PsyLog Codable Types

nonisolated struct PsyLogFile: Codable {
    var experiences: [PsyLogExperience]
    var substanceCompanions: [PsyLogCompanion]
    /// PsychonautWiki 18's custom substances, which its doses name by `id`.
    var customUnits: [PsyLogCustomUnit]
    /// Custom substances as PsychonautWiki 17 and earlier wrote them: the names
    /// its catalog lacks, which it would otherwise read as catalog substances.
    /// Read only: PW 18 reads a file carrying this key as legacy.
    var customSubstances: [PsyLogCustomSubstance]
    /// The richer custom substance objects older Piru PsyLog exports wrote in
    /// the same key. Read only.
    var piruCustomSubstances: [PiruCustomSubstanceData]
    var dailyDoseItems: [PsyLogDailyDoseItem]

    private enum CodingKeys: String, CodingKey {
        case experiences
        case substanceCompanions
        case customUnits
        case customSubstances
        case dailyDoseItems
        case exportSource
        case tags
    }

    /// Stamped on export with the PsychonautWiki Journal version whose file
    /// shape this encoder writes. PW 18 reads a file shaped like its 15.x
    /// exports as "Legacy Data Is Not Compatible".
    static let exportSourceValue = "iOS Journal 18.2"

    init(
        experiences: [PsyLogExperience],
        companions: [PsyLogCompanion],
        dailyDoseItems: [PsyLogDailyDoseItem] = [],
        customUnits: [PsyLogCustomUnit] = [],
    ) {
        self.experiences = experiences
        self.substanceCompanions = companions
        self.customUnits = customUnits
        self.customSubstances = []
        self.piruCustomSubstances = []
        self.dailyDoseItems = dailyDoseItems
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        experiences = try c.decode([PsyLogExperience].self, forKey: .experiences)
        substanceCompanions = try c.decodeIfPresent([PsyLogCompanion].self, forKey: .substanceCompanions) ?? []
        customUnits = try c.decodeIfPresent([PsyLogCustomUnit].self, forKey: .customUnits) ?? []
        dailyDoseItems = try c.decodeIfPresent([PsyLogDailyDoseItem].self, forKey: .dailyDoseItems) ?? []
        // PsychonautWiki writes `{name, units, description}` objects; older
        // Piru exports wrote full custom substance objects in the same key.
        // Decode whichever shape is present (Piru's first: PW's objects lack
        // its required fields); treat anything unparseable as empty so a
        // malformed `customSubstances` field never blocks an import that would
        // otherwise succeed.
        if let piru = try? c.decodeIfPresent([PiruCustomSubstanceData].self, forKey: .customSubstances) {
            piruCustomSubstances = piru
            customSubstances = []
        } else {
            piruCustomSubstances = []
            customSubstances = (try? c.decodeIfPresent([PsyLogCustomSubstance].self, forKey: .customSubstances)) ?? []
        }
    }

    /// Encodes the **exact** PsychonautWiki 18 shape — `exportSource`,
    /// `experiences`, `substanceCompanions`, `customUnits` and an empty `tags`
    /// — and nothing else. Piru-only data
    /// (a custom substance's category, durations and doses, daily-dose items,
    /// per-dose location) is deliberately omitted; full-fidelity round-trips
    /// use the Piru-native format instead. This keeps the file importable by
    /// PsychonautWiki.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.exportSourceValue, forKey: .exportSource)
        try c.encode(experiences, forKey: .experiences)
        try c.encode(substanceCompanions, forKey: .substanceCompanions)
        try c.encode(customUnits, forKey: .customUnits)
        try c.encode([String](), forKey: .tags)
    }
}

/// PsychonautWiki's custom substance (`CustomSubstance` in its journal): a
/// name its catalog lacks, the unit it is dosed in, and a free-text
/// description. Its importer reads every ingestion naming one as custom.
nonisolated struct PsyLogCustomSubstance: Codable, Equatable {
    var name: String
    var units: String
    var description: String

    init(name: String, units: String, description: String) {
        self.name = name
        self.units = units
        self.description = description
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case units
        case description
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        units = try c.decodeIfPresent(String.self, forKey: .units) ?? "mg"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}

/// A place attached to an experience (and, as a Piru extension, to an
/// individual ingestion). Matches PsyLog's `{name, latitude, longitude}` shape.
/// Coordinates are optional to mirror PsychonautWiki's `LocationCodable` —
/// its users can name a location without attaching coordinates, and such
/// files must still import.
nonisolated struct PsyLogLocation: Codable {
    var name: String
    var latitude: Double?
    var longitude: Double?
}

/// PsychonautWiki's timed note (`TimedNoteCodable`): a free-text note pinned to a
/// moment inside an experience. `color` is one of PW's named substance colors and
/// `isPartOfTimeline` whether PW draws it on its graph; Piru writes `BLUE` and
/// `true` and reads neither back.
nonisolated struct PsyLogTimedNote: Codable {
    var creationDate: Int64
    var time: Int64
    var note: String
    var color: String
    var isPartOfTimeline: Bool

    init(time: Int64, note: String, creationDate: Int64? = nil) {
        self.time = time
        self.note = note
        self.creationDate = creationDate ?? time
        color = "BLUE"
        isPartOfTimeline = true
    }

    private enum CodingKeys: String, CodingKey {
        case creationDate
        case time
        case note
        case color
        case isPartOfTimeline
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = try c.decode(Int64.self, forKey: .time)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        creationDate = try c.decodeIfPresent(Int64.self, forKey: .creationDate) ?? time
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "BLUE"
        isPartOfTimeline = try c.decodeIfPresent(Bool.self, forKey: .isPartOfTimeline) ?? true
    }
}

/// PsychonautWiki's Shulgin rating (`RatingCodable`): an intensity rating
/// pinned to a moment in the experience (`time` set) or recorded as the
/// experience's overall rating (`time == nil`).
nonisolated struct PsyLogRating: Codable, Equatable {
    var creationDate: Int64
    /// Moment in the experience (epoch milliseconds), or `nil` for an overall
    /// experience rating.
    var time: Int64?
    /// PsychonautWiki's `ShulginRatingOption` raw value (`PLUS_MINUS`, `PLUS`,
    /// `TWO_PLUS`, `THREE_PLUS`, `FOUR_PLUS`, `MINUS`).
    var option: String

    init(time: Int64?, option: String, creationDate: Int64? = nil) {
        self.time = time
        self.option = option
        self.creationDate = creationDate ?? time ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case creationDate
        case time
        case option
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        option = try c.decode(String.self, forKey: .option)
        time = (try? c.decodeIfPresent(Int64.self, forKey: .time)) ?? nil
        creationDate = (try? c.decodeIfPresent(Int64.self, forKey: .creationDate)) ?? time ?? 0
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(creationDate, forKey: .creationDate)
        if let time {
            try c.encode(time, forKey: .time)
        } else {
            try c.encodeNil(forKey: .time)
        }
        try c.encode(option, forKey: .option)
    }

    /// Maps PsychonautWiki's `ShulginRatingOption` (or Shulgin glyph) onto
    /// Piru's `SessionNote.shulgin` scale (`0...4` for `±`...`++++`). Returns
    /// `nil` for `MINUS` or unrecognized values.
    var shulginLevel: Int? {
        switch option.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "PLUS_MINUS", "±": 0
        case "PLUS", "+": 1
        case "TWO_PLUS", "++": 2
        case "THREE_PLUS", "+++": 3
        case "FOUR_PLUS", "++++": 4
        default: nil
        }
    }

    /// PsychonautWiki's `ShulginRatingOption` raw value for a Piru Shulgin
    /// rating (`0...4`).
    static func option(forShulgin level: Int) -> String? {
        switch level {
        case 0: "PLUS_MINUS"
        case 1: "PLUS"
        case 2: "TWO_PLUS"
        case 3: "THREE_PLUS"
        case 4: "FOUR_PLUS"
        default: nil
        }
    }
}

nonisolated struct PsyLogExperience: Codable {
    var title: String
    var isFavorite: Bool
    var creationDate: Int64
    var sortDate: Int64
    var text: String
    var location: PsyLogLocation?
    var ingestions: [PsyLogIngestion]
    var ratings: [PsyLogRating]
    var timedNotes: [PsyLogTimedNote]

    private enum CodingKeys: String, CodingKey {
        case title
        case isFavorite
        case creationDate
        case sortDate
        case text
        case ingestions
        case ratings
        case location
        case timedNotes
    }

    init(
        title: String,
        text: String = "",
        creationDate: Int64,
        sortDate: Int64,
        location: PsyLogLocation? = nil,
        ingestions: [PsyLogIngestion],
        ratings: [PsyLogRating] = [],
        timedNotes: [PsyLogTimedNote] = [],
    ) {
        self.title = title
        self.isFavorite = false
        self.creationDate = creationDate
        self.sortDate = sortDate
        self.text = text
        self.location = location
        self.ingestions = ingestions
        self.ratings = ratings
        self.timedNotes = timedNotes
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        location = try c.decodeIfPresent(PsyLogLocation.self, forKey: .location)
        ingestions = try c.decodeIfPresent([PsyLogIngestion].self, forKey: .ingestions) ?? []
        // Older Piru exports wrote `ratings: []` as a string-array placeholder;
        // anything that isn't PW's rating-object shape reads as no ratings.
        ratings = (try? c.decodeIfPresent([PsyLogRating].self, forKey: .ratings)) ?? []
        // Older Piru exports wrote `timedNotes: []` as a string-array placeholder;
        // anything that isn't PW's object shape reads as no notes.
        timedNotes = (try? c.decodeIfPresent([PsyLogTimedNote].self, forKey: .timedNotes)) ?? []
        // PsychonautWiki writes `sortDate: null` for experiences that never had
        // one, and its own importer falls back to the earliest ingestion — so
        // must we. Both dates are lenient: a missing one falls back to the
        // other, then to the earliest ingestion time.
        let decodedCreation = try c.decodeIfPresent(Int64.self, forKey: .creationDate)
        let decodedSort = try c.decodeIfPresent(Int64.self, forKey: .sortDate)
        let earliestIngestion = ingestions.map(\.time).min()
        creationDate = decodedCreation ?? decodedSort ?? earliestIngestion ?? 0
        sortDate = decodedSort ?? earliestIngestion ?? creationDate
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ratings, forKey: .ratings)
        try c.encode(title, forKey: .title)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(creationDate, forKey: .creationDate)
        try c.encode(location, forKey: .location)
        try c.encode(sortDate, forKey: .sortDate)
        try c.encode(text, forKey: .text)
        try c.encode(timedNotes, forKey: .timedNotes)
        try c.encode(ingestions, forKey: .ingestions)
    }
}

nonisolated struct PsyLogIngestion: Codable {
    var substanceName: String?
    var customUnitId: Int?
    var dose: Double?
    var time: Int64
    /// When consumption finished (epoch milliseconds), for a PsychonautWiki
    /// Journal time-range ingestion. `nil` for a point-in-time dose.
    var endTime: Int64?
    var administrationRoute: String
    var notes: String
    var units: String
    /// Who took the dose: `nil` for the file's owner, otherwise the name the
    /// journal gave that person. Whitespace-only names read as the owner.
    var consumerName: String?
    /// PsychonautWiki's estimate pair: the dose is eyeballed, and optionally by
    /// how much it may be off, in ``units``. Piru's ``DoseEntry/isApproximate``
    /// and ``DoseEntry/amountDeviation``.
    var isDoseAnEstimate = false
    var estimatedDoseStandardDeviation: Double?
    /// Piru extension: per-ingestion location. PsyLog stores location only at
    /// the experience level, so this key is absent in cross-app files and is
    /// encoded only when set — letting a Piru→Piru round-trip preserve a
    /// dose's own location even when its session spans multiple places.
    var location: PsyLogLocation?

    private enum CodingKeys: String, CodingKey {
        case substanceName
        case dose
        case time
        case administrationRoute
        case notes
        case units
        case customUnitId
        case creationDate
        case consumerName
        case estimatedDoseStandardDeviation
        case isDoseAnEstimate
        case stomachFullness
        case endTime
        case location
        case isHiddenInTimeline
        case isUnconfirmed
    }

    init(
        substanceName: String?,
        customUnitId: Int? = nil,
        dose: Double?,
        time: Int64,
        endTime: Int64? = nil,
        route: String,
        notes: String,
        units: String,
        consumerName: String? = nil,
        isDoseAnEstimate: Bool = false,
        estimatedDoseStandardDeviation: Double? = nil,
        location: PsyLogLocation? = nil,
    ) {
        self.substanceName = substanceName
        self.customUnitId = customUnitId
        self.dose = dose
        self.time = time
        self.endTime = endTime
        self.administrationRoute = route
        self.notes = notes
        self.units = units
        self.consumerName = consumerName
        self.isDoseAnEstimate = isDoseAnEstimate
        self.estimatedDoseStandardDeviation = estimatedDoseStandardDeviation
        self.location = location
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        substanceName = try c.decodeIfPresent(String.self, forKey: .substanceName)
        customUnitId = try c.decodeIfPresent(Int.self, forKey: .customUnitId)
        dose = try c.decodeIfPresent(Double.self, forKey: .dose)
        time = try c.decode(Int64.self, forKey: .time)
        endTime = (try? c.decodeIfPresent(Int64.self, forKey: .endTime)) ?? nil
        administrationRoute = try c.decodeIfPresent(String.self, forKey: .administrationRoute) ?? "ORAL"
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        units = try c.decodeIfPresent(String.self, forKey: .units) ?? "mg"
        let consumer = (try? c.decodeIfPresent(String.self, forKey: .consumerName))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        consumerName = consumer?.isEmpty == false ? consumer : nil
        // Lenient: a malformed estimate must not cost the user the whole file.
        isDoseAnEstimate = (try? c.decodeIfPresent(Bool.self, forKey: .isDoseAnEstimate)) ?? false
        estimatedDoseStandardDeviation = (try? c.decodeIfPresent(Double.self, forKey: .estimatedDoseStandardDeviation)) ?? nil
        location = try c.decodeIfPresent(PsyLogLocation.self, forKey: .location)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let customUnitId {
            try c.encode(customUnitId, forKey: .customUnitId)
        } else {
            try c.encodeNil(forKey: .customUnitId)
        }
        try c.encode(time, forKey: .creationDate)
        if let consumerName {
            try c.encode(consumerName, forKey: .consumerName)
        } else {
            try c.encodeNil(forKey: .consumerName)
        }
        try c.encode(substanceName, forKey: .substanceName)
        if let estimatedDoseStandardDeviation {
            try c.encode(estimatedDoseStandardDeviation, forKey: .estimatedDoseStandardDeviation)
        } else {
            try c.encodeNil(forKey: .estimatedDoseStandardDeviation)
        }
        try c.encode(isDoseAnEstimate, forKey: .isDoseAnEstimate)
        try c.encodeNil(forKey: .stomachFullness)
        try c.encode(dose, forKey: .dose)
        if let endTime {
            try c.encode(endTime, forKey: .endTime)
        } else {
            try c.encodeNil(forKey: .endTime)
        }
        try c.encode(time, forKey: .time)
        try c.encode(administrationRoute, forKey: .administrationRoute)
        try c.encode(notes, forKey: .notes)
        try c.encode(units, forKey: .units)
        // PsychonautWiki 18 writes both flags on every ingestion. Per-dose
        // location stays out: PsyLog keeps location at the experience level.
        try c.encode(false, forKey: .isHiddenInTimeline)
        try c.encode(false, forKey: .isUnconfirmed)
    }
}

nonisolated struct PsyLogCompanion: Codable {
    var color: String
    var substanceName: String

    private enum CodingKeys: String, CodingKey {
        case color
        case substanceName
        case tags
        case isHiddenInTimeline
    }

    init(color: String, substanceName: String) {
        self.color = color
        self.substanceName = substanceName
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decode(String.self, forKey: .color)
        substanceName = try c.decode(String.self, forKey: .substanceName)
    }

    /// PsychonautWiki 18's companion shape: its tags and timeline flag are
    /// written empty and visible.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode([String](), forKey: .tags)
        try c.encode(false, forKey: .isHiddenInTimeline)
        try c.encode(substanceName, forKey: .substanceName)
        try c.encode(color, forKey: .color)
    }
}

nonisolated struct PsyLogDailyDoseItem: Codable {
    var substance: String
    var amount: Double
    var unit: String
    var route: String
    var sortOrder: Int
}

/// One substance inside a PsychonautWiki 18 product custom unit's `doseComponents`.
nonisolated struct PsyLogCustomUnitComponent: Equatable, Decodable {
    /// Catalog substance name, or `nil` when the component names another custom
    /// unit by ``customUnitId``.
    var substanceName: String?
    /// Referenced custom unit id when the component itself is a custom unit.
    var customUnitId: Int?
    var dose: Double?
    var unit: String
    var administrationRoute: String?
    var isEstimate: Bool
    var estimatedDoseStandardDeviation: Double?

    private enum CodingKeys: String, CodingKey {
        case substanceName
        case customUnitId
        case subcomponentCustomUnitId
        case dose
        case dosePerUnit
        case amount
        case unit
        case units
        case originalUnit
        case administrationRoute
        case route
        case isEstimate
        case isDoseAnEstimate
        case estimatedDoseStandardDeviation
    }

    init(
        substanceName: String?,
        customUnitId: Int? = nil,
        dose: Double?,
        unit: String,
        administrationRoute: String? = nil,
        isEstimate: Bool = false,
        estimatedDoseStandardDeviation: Double? = nil,
    ) {
        self.substanceName = substanceName
        self.customUnitId = customUnitId
        self.dose = dose
        self.unit = unit
        self.administrationRoute = administrationRoute
        self.isEstimate = isEstimate
        self.estimatedDoseStandardDeviation = estimatedDoseStandardDeviation
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawName = (try? c.decodeIfPresent(String.self, forKey: .substanceName))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        substanceName = rawName?.isEmpty == false ? rawName : nil
        customUnitId = (try? c.decodeIfPresent(Int.self, forKey: .customUnitId))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .subcomponentCustomUnitId))
        guard substanceName != nil || customUnitId != nil else {
            throw DecodingError.keyNotFound(
                CodingKeys.substanceName,
                DecodingError.Context(codingPath: c.codingPath, debugDescription: "Component needs substanceName or customUnitId"),
            )
        }
        dose = (try? c.decodeIfPresent(Double.self, forKey: .dose))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .dosePerUnit))
            ?? (try? c.decodeIfPresent(Double.self, forKey: .amount))
        let decodedUnit = (try? c.decodeIfPresent(String.self, forKey: .unit))
            ?? (try? c.decodeIfPresent(String.self, forKey: .units))
            ?? (try? c.decodeIfPresent(String.self, forKey: .originalUnit))
            ?? "mg"
        unit = decodedUnit.isEmpty ? "mg" : decodedUnit
        let rawRoute = (try? c.decodeIfPresent(String.self, forKey: .administrationRoute))
            ?? (try? c.decodeIfPresent(String.self, forKey: .route))
        administrationRoute = rawRoute?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? rawRoute : nil
        isEstimate = (try? c.decodeIfPresent(Bool.self, forKey: .isEstimate))
            ?? (try? c.decodeIfPresent(Bool.self, forKey: .isDoseAnEstimate))
            ?? false
        estimatedDoseStandardDeviation = (try? c.decodeIfPresent(Double.self, forKey: .estimatedDoseStandardDeviation)) ?? nil
    }

    /// Resolves the component's substance name directly or through a referenced
    /// custom unit.
    func resolvedSubstanceName(customUnits: [Int: PsyLogCustomUnit]) -> String? {
        if let substanceName, !substanceName.isEmpty { return substanceName }
        guard let customUnitId, let referenced = customUnits[customUnitId] else { return nil }
        let name = (referenced.substanceName ?? referenced.name).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

/// PsychonautWiki's custom unit. From PW 18 it is how PW stores a custom
/// substance or component-backed product: doses name it by `id` and leave
/// `substanceName` null. In PW 17 and earlier it was a unit for a catalog
/// substance, named in ``substanceName``, carrying `dose` in `originalUnit`
/// per 1 `unit`.
nonisolated struct PsyLogCustomUnit: Codable {
    var id: Int
    var name: String
    var unit: String
    var color: String?
    var note: String
    /// The catalog substance a PW 17 unit measured; `nil` for a PW 18 custom
    /// substance or product.
    var substanceName: String?
    /// Route recorded on the custom unit definition, when present.
    var administrationRoute: String?
    /// PW 17 dose per 1 custom unit (in ``originalUnit``); `nil` for unquantified
    /// units like "puff" or PW 18 custom substances.
    var dose: Double?
    /// PW 17 base unit that ``dose`` is measured in (e.g. `"mg"`, `"µg"`).
    var originalUnit: String?
    /// PW 17 estimate flag and standard deviation for ``dose``.
    var isEstimate: Bool
    var estimatedDoseStandardDeviation: Double?
    /// PW 18 product components (e.g. a drink containing Alcohol or a pill
    /// containing catalog substances).
    var doseComponents: [PsyLogCustomUnitComponent]
    /// Whether the file declared components on this unit, even if they were
    /// unparseable — keeps a component-backed product from being mistaken for
    /// a standalone custom substance.
    var hasDoseComponents: Bool
    var creationDate: Int64

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case unit
        case unitPlural
        case originalUnit
        case dose
        case isEstimate
        case estimatedDoseStandardDeviation
        case color
        case note
        case substanceName
        case administrationRoute
        case route
        case creationDate
        case tags
        case primaryTagID
        case halfToleranceInDays
        case zeroToleranceInDays
        case roaInfos
        case doseComponents
        case components
        case isArchived
        case isHiddenInTimeline
        case areTimelinesOfSubcomponentsShown
        case areTolerancesOfSubcomponentsShown
    }

    /// A custom substance in PW 18's shape.
    init(id: Int, name: String, unit: String, color: String, note: String, creationDate: Int64) {
        self.id = id
        self.name = name
        self.unit = unit
        self.color = color
        self.note = note
        self.substanceName = nil
        self.administrationRoute = nil
        self.dose = nil
        self.originalUnit = nil
        self.isEstimate = false
        self.estimatedDoseStandardDeviation = nil
        self.doseComponents = []
        self.hasDoseComponents = false
        self.creationDate = creationDate
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? "mg"
        color = try c.decodeIfPresent(String.self, forKey: .color)
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        substanceName = try? c.decodeIfPresent(String.self, forKey: .substanceName)
        let rawRoute = (try? c.decodeIfPresent(String.self, forKey: .administrationRoute))
            ?? (try? c.decodeIfPresent(String.self, forKey: .route))
        administrationRoute = rawRoute?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? rawRoute : nil
        dose = (try? c.decodeIfPresent(Double.self, forKey: .dose)) ?? nil
        originalUnit = (try? c.decodeIfPresent(String.self, forKey: .originalUnit)) ?? nil
        isEstimate = (try? c.decodeIfPresent(Bool.self, forKey: .isEstimate)) ?? false
        estimatedDoseStandardDeviation = (try? c.decodeIfPresent(Double.self, forKey: .estimatedDoseStandardDeviation)) ?? nil
        let decodedDoseComponents = (try? c.decodeIfPresent([PsyLogCustomUnitComponent].self, forKey: .doseComponents)) ?? []
        let decodedComponents = decodedDoseComponents.isEmpty
            ? ((try? c.decodeIfPresent([PsyLogCustomUnitComponent].self, forKey: .components)) ?? [])
            : decodedDoseComponents
        doseComponents = decodedComponents
        let rawDoseComponentsCount = (try? c.nestedUnkeyedContainer(forKey: .doseComponents))?.count ?? 0
        let rawComponentsCount = (try? c.nestedUnkeyedContainer(forKey: .components))?.count ?? 0
        hasDoseComponents = !doseComponents.isEmpty || rawDoseComponentsCount > 0 || rawComponentsCount > 0
        creationDate = (try? c.decodeIfPresent(Int64.self, forKey: .creationDate)) ?? 0
    }

    /// Every key PW 18 writes, with `null` where Piru has no value: PW reads
    /// both a null and an absent tag, tolerance or plural.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(unit, forKey: .unit)
        try c.encodeNil(forKey: .unitPlural)
        try c.encode(color ?? "BLUE", forKey: .color)
        try c.encode(note, forKey: .note)
        try c.encode(creationDate, forKey: .creationDate)
        try c.encode([String](), forKey: .tags)
        try c.encodeNil(forKey: .primaryTagID)
        try c.encodeNil(forKey: .halfToleranceInDays)
        try c.encodeNil(forKey: .zeroToleranceInDays)
        try c.encode([String](), forKey: .roaInfos)
        try c.encode([String](), forKey: .doseComponents)
        try c.encode(false, forKey: .isArchived)
        try c.encode(false, forKey: .isHiddenInTimeline)
        try c.encode(false, forKey: .areTimelinesOfSubcomponentsShown)
        try c.encode(false, forKey: .areTolerancesOfSubcomponentsShown)
    }

    /// A stable id for a custom substance, so re-exporting the same journal
    /// names it the same way: FNV-1a over the lowercased name, kept negative
    /// like the ids PW gives its own.
    static func id(forName name: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in name.lowercased().utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return -Int(hash & 0x7FFF_FFFF) - 1
    }
}

// MARK: - PsyLog Export

/// One journal in a PsyLog export, and the `consumerName` its doses carry:
/// `nil` for the profile exporting, the person's name for anyone else.
struct PsyLogPerson {
    let name: String?
    let context: ModelContext
    /// The journal's custom substances; those its doses name export as
    /// PsychonautWiki custom substances.
    var customSubstances: [CustomSubstanceEntry] = []
}

/// One PsyLog experience being assembled: a session, a day of session-less
/// doses, or, across people, every session sharing one `sharedExperienceID`.
private struct PsyLogExportGroup {
    /// The first participating session's title; `nil` titles it by its date.
    var title: String?
    var note: String
    /// Overall Shulgin rating attached to the session's summary note, if any.
    var summaryShulgin: (level: Int, timestamp: Date)?
    var start: Date
    var doses: [(entry: DoseEntry, consumer: String?)]
    var notes: [SessionNote]

    mutating func merge(_ other: PsyLogExportGroup) {
        title = title ?? other.title
        if note.isEmpty { note = other.note }
        summaryShulgin = summaryShulgin ?? other.summaryShulgin
        start = min(start, other.start)
        doses += other.doses
        notes += other.notes
    }
}

extension DataExportImport {
    /// This profile's journal as a PsychonautWiki file, every dose unnamed.
    @MainActor
    static func makePsyLogFile(context: ModelContext, customStore: CustomSubstanceStore = .shared) throws -> PsyLogFile {
        try makePsyLogFile(people: [PsyLogPerson(name: nil, context: context, customSubstances: customStore.all)])
    }

    /// Build the PsychonautWiki modern file. Doses are grouped by **session** so
    /// a Piru session becomes a PsyLog "experience" carrying its title and note;
    /// session-less doses (defensive) fall back to one experience per day.
    ///
    /// With more than one person, each dose names its taker (``PsyLogPerson``),
    /// and sessions that share a `sharedExperienceID` become one experience
    /// holding everyone's doses, titled by the first of them that has a title.
    ///
    /// Every custom substance a dose names, and the library lacks, goes into
    /// `customUnits` with its color, and its doses name it by id: PW 18's
    /// shape for a custom substance.
    @MainActor
    static func makePsyLogFile(people: [PsyLogPerson]) throws -> PsyLogFile {
        var groups: [PsyLogExportGroup] = []
        var sharedGroups: [UUID: Int] = [:]
        var companions: [PsyLogCompanion] = []
        var companionNames: Set<String> = []
        var customUnits: [PsyLogCustomUnit] = []
        var customUnitIDs: [String: Int] = [:]
        var usedIDs: Set<Int> = []
        for person in people {
            let personGroups = try psyLogGroups(for: person)
            let dosed = personGroups.lazy.flatMap(\.group.doses).map(\.entry)
            let dosedNames = Set(dosed.map { $0.substance.lowercased() })
            for custom in person.customSubstances where dosedNames.contains(custom.name.lowercased())
                && SubstanceStore.shared.timelineRow(custom.name) == nil
                && customUnitIDs[custom.name.lowercased()] == nil {
                var id = PsyLogCustomUnit.id(forName: custom.name)
                while !usedIDs.insert(id).inserted {
                    id = id == Int(Int32.min) ? -1 : id - 1
                }
                customUnitIDs[custom.name.lowercased()] = id
                let firstDose = dosed.filter { $0.substance.lowercased() == custom.name.lowercased() }.map(\.timestamp).min()
                customUnits.append(PsyLogCustomUnit(
                    id: id, name: custom.name, unit: custom.unit, color: "BLUE", note: custom.notes,
                    creationDate: (firstDose ?? Date(timeIntervalSince1970: 0)).msSince1970,
                ))
            }
            for group in personGroups {
                if people.count > 1, let shared = group.shared {
                    if let index = sharedGroups[shared] {
                        groups[index].merge(group.group)
                        continue
                    }
                    sharedGroups[shared] = groups.count
                }
                groups.append(group.group)
            }
        }
        // After every person's custom units are known, so a name one person
        // has custom never also goes out as another's companion.
        for person in people {
            for color in try person.context.fetch(FetchDescriptor<SubstanceColor>())
                where companionNames.insert(color.substance.lowercased()).inserted {
                let name = PsyLogColorMap.name(nearest: color.tint)
                // A custom substance carries its color on its unit; PW lists
                // only catalog substances as companions.
                if let id = customUnitIDs[color.substance.lowercased()],
                   let index = customUnits.firstIndex(where: { $0.id == id }) {
                    customUnits[index].color = name
                    continue
                }
                companions.append(PsyLogCompanion(color: name, substanceName: color.substance))
            }
        }
        groups.sort { $0.start < $1.start }

        let titleFormatter = DateFormatter()
        titleFormatter.dateFormat = "d MMM yyyy"
        titleFormatter.locale = Locale(identifier: "en_US")
        return PsyLogFile(
            experiences: groups.map {
                psyLogExperience(
                    for: $0, title: $0.title ?? titleFormatter.string(from: $0.start), customUnitIDs: customUnitIDs,
                )
            },
            companions: companions,
            customUnits: customUnits,
        )
    }

    /// One person's doses grouped into experiences, each with the shared
    /// experience its session belongs to.
    @MainActor
    private static func psyLogGroups(for person: PsyLogPerson) throws -> [(group: PsyLogExportGroup, shared: UUID?)] {
        let calendar = Calendar.current
        let entries = try person.context.fetch(FetchDescriptor<DoseEntry>())
        var groups: [(group: PsyLogExportGroup, shared: UUID?)] = []
        for (session, doses) in Dictionary(grouping: entries, by: { $0.session }) {
            let sorted = doses.sorted { $0.timestamp < $1.timestamp }
            if let session {
                let summaryShulgin = SessionNoteService.summaryNote(of: session).flatMap { summary in
                    summary.shulgin.map { ($0, summary.timestamp) }
                }
                groups.append((PsyLogExportGroup(
                    title: session.title,
                    note: session.note ?? "",
                    summaryShulgin: summaryShulgin,
                    start: session.startDate,
                    doses: sorted.map { ($0, person.name) },
                    // The summary already rides in `text`; PW's timed notes carry the
                    // rest of the timeline.
                    notes: session.orderedNotes.filter { $0.kind != .summary },
                ), session.sharedExperienceID))
            } else {
                for (day, dayDoses) in Dictionary(grouping: sorted, by: { calendar.sessionDayStart(for: $0.timestamp) }) {
                    groups.append((
                        PsyLogExportGroup(
                            title: nil, note: "", summaryShulgin: nil, start: day,
                            doses: dayDoses.map { ($0, person.name) }, notes: [],
                        ),
                        nil,
                    ))
                }
            }
        }
        return groups
    }

    @MainActor
    private static func psyLogExperience(
        for group: PsyLogExportGroup,
        title: String,
        customUnitIDs: [String: Int],
    ) -> PsyLogExperience {
        let doses = group.doses.sorted { $0.entry.timestamp < $1.entry.timestamp }
        let ingestions = doses.map { dose -> PsyLogIngestion in
            let entry = dose.entry
            var noteText = entry.notes ?? ""
            if !entry.tags.isEmpty {
                let tagStr = entry.tags.map { "#\($0)" }.joined(separator: " ")
                noteText = noteText.isEmpty ? tagStr : "\(noteText) \(tagStr)"
            }
            let customUnitId = customUnitIDs[entry.substance.lowercased()]
            return PsyLogIngestion(
                substanceName: customUnitId == nil ? entry.substance : nil,
                customUnitId: customUnitId,
                // PW's own shape for a dose taken without knowing how much.
                dose: entry.isUnknownDose ? nil : entry.amount,
                time: entry.timestamp.msSince1970,
                endTime: entry.endTime.flatMap { $0 > entry.timestamp ? $0.msSince1970 : nil },
                route: entry.route.psylogName,
                notes: noteText,
                units: entry.unit,
                consumerName: dose.consumer,
                isDoseAnEstimate: entry.isApproximate,
                estimatedDoseStandardDeviation: entry.amountDeviation,
            )
        }
        let startMs = (doses.first?.entry.timestamp ?? group.start).msSince1970
        let sortedNotes = group.notes.sorted { $0.timestamp < $1.timestamp }
        var ratings: [PsyLogRating] = []
        if let summary = group.summaryShulgin,
           let option = PsyLogRating.option(forShulgin: summary.level) {
            ratings.append(PsyLogRating(time: nil, option: option, creationDate: summary.timestamp.msSince1970))
        }
        var timedNotes: [PsyLogTimedNote] = []
        for note in sortedNotes {
            let ms = note.timestamp.msSince1970
            if let shulgin = note.shulgin, let option = PsyLogRating.option(forShulgin: shulgin) {
                ratings.append(PsyLogRating(time: ms, option: option, creationDate: ms))
            }
            let hasOtherContent = !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || note.mood != nil || note.energy != nil || note.social != nil
                || note.worked != nil || !note.descriptors.isEmpty || note.heartRate != nil
            guard hasOtherContent else { continue }
            // PW has one text field per note, so the structure (rating, mood,
            // energy, descriptors) is flattened into the line — the native
            // format keeps the fields.
            timedNotes.append(PsyLogTimedNote(time: ms, note: TripReport.flattenedLine(for: note)))
        }
        return PsyLogExperience(
            title: title,
            text: group.note,
            creationDate: startMs,
            sortDate: startMs,
            location: doses.lazy.compactMap { psyLogLocation(for: $0.entry) }.first,
            ingestions: ingestions,
            ratings: ratings,
            timedNotes: timedNotes,
        )
    }

    /// A dose's location as the exportable shape, or `nil` if it has no name.
    /// Coordinates are carried when present; a name-only location still
    /// round-trips (PsychonautWiki's shape allows coordinate-less locations).
    private static func psyLogLocation(for entry: DoseEntry) -> PsyLogLocation? {
        guard let name = entry.locationName else { return nil }
        return PsyLogLocation(name: name, latitude: entry.latitude, longitude: entry.longitude)
    }
}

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
            .map { PsyLogCustomSubstance(name: $0.name, units: $0.unit, description: $0.note) }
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
    /// substance of that name for, taking its unit and description, and the
    /// route of the first dose of it in the file. A name the library knows is
    /// left to the library: a custom entry under it would override the library
    /// record with an uncategorized one.
    @MainActor
    @discardableResult
    private static func importPsyLogCustomSubstances(
        _ list: [PsyLogCustomSubstance],
        routeFrom experiences: [PsyLogExperience],
        customUnits: [Int: PsyLogCustomUnit],
        into customStore: CustomSubstanceStore,
    ) -> Int {
        guard !list.isEmpty else { return 0 }
        var added = 0
        var routes: [String: RouteOfAdministration] = [:]
        for ingestion in experiences.lazy.flatMap(\.ingestions) {
            let named = ingestion.substanceName ?? ingestion.customUnitId.flatMap { customUnits[$0]?.name }
            guard let name = named?.lowercased(), routes[name] == nil else { continue }
            routes[name] = RouteOfAdministration.from(string: ingestion.administrationRoute)
        }
        for custom in list {
            let name = custom.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !customStore.contains(name: name),
                  SubstanceStore.shared.timelineRow(name) == nil else { continue }
            customStore.add(CustomSubstanceEntry(
                name: name,
                defaultRoute: routes[name.lowercased()] ?? .oral,
                unit: custom.units.isEmpty ? "mg" : custom.units,
                notes: custom.description,
            ))
            added += 1
        }
        return added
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
