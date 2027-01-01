import Foundation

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
    /// `experiences`, `substanceCompanions`, `customUnits` (with each custom
    /// substance's doses and durations as `roaInfos`) and an empty `tags` —
    /// and nothing else. Piru-only data (a custom substance's category and
    /// half-life, daily-dose items, per-dose location) is deliberately
    /// omitted; full-fidelity round-trips use the Piru-native format instead.
    /// This keeps the file importable by PsychonautWiki.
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
    /// The doses and durations per route, from a PsychonautWiki 18 custom
    /// unit. PW 17 and earlier wrote none, and a file that does is read.
    var roaInfos: [PsyLogRoaInfo]

    init(name: String, units: String, description: String, roaInfos: [PsyLogRoaInfo] = []) {
        self.name = name
        self.units = units
        self.description = description
        self.roaInfos = roaInfos
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case units
        case description
        case roaInfos
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        units = try c.decodeIfPresent(String.self, forKey: .units) ?? "mg"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        roaInfos = PsyLogCustomUnit.decodeRoaInfos(from: c, forKey: .roaInfos)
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
    /// A PW 18 custom substance's doses and durations, one per route.
    var roaInfos: [PsyLogRoaInfo]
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
    init(id: Int, name: String, unit: String, color: String, note: String, creationDate: Int64, roaInfos: [PsyLogRoaInfo] = []) {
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
        self.roaInfos = roaInfos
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
        roaInfos = Self.decodeRoaInfos(from: c, forKey: .roaInfos)
        creationDate = (try? c.decodeIfPresent(Int64.self, forKey: .creationDate)) ?? 0
    }

    /// The readable routes under `key`: an element that can't be read is
    /// dropped, and a value that isn't an array reads as none.
    static func decodeRoaInfos<Key: CodingKey>(from container: KeyedDecodingContainer<Key>, forKey key: Key) -> [PsyLogRoaInfo] {
        let elements = try? container.decodeIfPresent([PsyLogLenient<PsyLogRoaInfo>].self, forKey: key)
        return elements?.compactMap(\.value) ?? []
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
        try c.encode(roaInfos, forKey: .roaInfos)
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
