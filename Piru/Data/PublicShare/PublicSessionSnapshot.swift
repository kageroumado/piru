import CryptoKit
import Foundation

/// What a public link shows: one session, already resolved on the owner's device, in the
/// `piru-public-session` version 1 shape. The page that opens a link draws this and fetches
/// nothing else, so every name, curve and sentence here is final.
///
/// Times are whole seconds from the session's first published dose. An optional value is
/// written as `null`, never left out, so a reader finds every key it knows.
nonisolated struct PublicSessionSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1
    static let kind = "piru-public-session"

    /// The most entries of each array a reader accepts.
    nonisolated enum Limit {
        static let doses = 200
        static let lanes = 100
        static let eliminations = 100
        static let classWarnings = 200
        static let pkFindings = 200
        static let notes = 500
        static let descriptorsPerNote = 40
        static let samples = 256
        /// The characters of a string a reader shows.
        static let textCharacters = 4000
    }

    var v = PublicSessionSnapshot.currentVersion
    var kind = PublicSessionSnapshot.kind
    /// The app version that built the snapshot.
    var app: String
    /// The app language its text was built in.
    var lang: String
    var timeMode: PublishedShare.TimeMode
    /// When the first published dose was taken, in clock mode. `nil` in relative mode, where
    /// no dose carries a date of its own.
    var startEpoch: Int?
    /// The hour the snapshot was sealed in, as the start of that UTC hour. Present in both modes:
    /// the viewer says how fresh a link is and when a live one stops being polled, so a live
    /// link in relative mode still places its doses within about an hour of the clock.
    var publishedHourEpoch: Int
    var isLive: Bool
    /// Whether the owner's device replaces the snapshot as the session changes.
    var autoUpdate: Bool
    var title: String?
    var summary: String?
    var doses: [Dose]
    var lanes: [Lane]
    var eliminations: [Elimination]
    var classWarnings: [ClassWarning]
    var pkFindings: [PKFinding]
    var notes: [Note]

    nonisolated struct Dose: Codable, Equatable, Sendable {
        /// The dose's title as the owner's own screen shows it.
        var name: String
        /// `nil` for a dose taken without knowing how much.
        var amount: Double?
        var unit: String
        var amountText: String
        var unknown: Bool
        var approximate: Bool
        var route: String
        var routeText: String
        var tSec: Int
        /// When a dose taken over a while ended.
        var endSec: Int?
        var color: P3Color
        var background: Bool
        /// Whether the dose's end is drawn as sleep: the substance is in a wake-promoting
        /// category, so its end is where the app speaks of bedtime
        /// (``DosePhaseGlyph/end(affectsSleep:)``).
        var endsInSleep: Bool
        /// `nil` for a dose the app draws no curve for.
        var phases: Phases?
        var curve: Curve?
    }

    /// Where each phase ends, in seconds after the dose.
    nonisolated struct Phases: Codable, Equatable, Sendable {
        var onsetEnd: Int
        var comeupEnd: Int
        var peakEnd: Int
        var offsetEnd: Int
        var afterEnd: Int
    }

    /// One dose's effect over `durSec` from its own start, as heights 0…255 on the graph's
    /// one y-axis.
    nonisolated struct Curve: Codable, Equatable, Sendable {
        var durSec: Int
        /// Whether the height says nothing about the amount.
        var shapeOnly: Bool
        var samples: [Int]
    }

    /// Every dose of one substance by one route, drawn as one stacked curve.
    nonisolated struct Lane: Codable, Equatable, Sendable {
        var name: String
        var color: P3Color
        var doseCount: Int
        var startSec: Int
        var durSec: Int
        var samples: [Int]
    }

    /// How one substance clears, all its doses together.
    nonisolated struct Elimination: Codable, Equatable, Sendable {
        /// How the substance clears: a fixed fraction per unit of time, a fixed amount per unit
        /// of time, or in a way the app has no numbers for.
        nonisolated enum Kinetics: String, Codable, Sendable {
            case firstOrder
            case zeroOrder
            case unknown
        }

        var name: String
        var color: P3Color
        var doseCount: Int
        var model: Kinetics
        var halfLifeMin: Double?
        var unit: String
        var startSec: Int
        var durSec: Int
        /// The most in the body at once, in `unit`. `samples` are fractions of it.
        var peakAmount: Double?
        /// The three clearance times, in seconds from the session's first published dose. Each
        /// is a fraction of the total amount dosed in this group (the sum of its doses in
        /// `unit`), not of ``peakAmount``.
        ///
        /// - First order: from the moment the modeled amount in the body peaks, the first time
        ///   it is at or below 50 % (`t50Sec`), 10 % (`t90Sec`) and 3 % (`clearedSec`) of the
        ///   total dosed, searched in steps of a minute or more.
        /// - Zero order (alcohol): after the last dose starts, the first time the amount still
        ///   to clear (in the gut, still being drunk and in the blood, as grams of dose) is at
        ///   or below 50 %, 10 % and 2 % of the total dosed.
        ///
        /// A level the model does not reach within its horizon (20 half-lives after the last
        /// dose's release ends, or the last drink's end plus the time to burn off everything
        /// dosed and three hours) reads as that horizon. `nil` for ``Kinetics/unknown``.
        var t50Sec: Int?
        /// See ``t50Sec``.
        var t90Sec: Int?
        /// See ``t50Sec``. ``durSec`` runs from ``startSec`` to this moment.
        var clearedSec: Int?
        /// The amount in the body from ``startSec`` over ``durSec``, as 0…255 of
        /// ``peakAmount``.
        var samples: [Int]?
    }

    /// A class-level combination warning.
    nonisolated struct ClassWarning: Codable, Equatable, Sendable {
        var severity: String
        var a: String
        var b: String
        var detail: String
    }

    /// A measured pharmacokinetic interaction, as its source words it. It carries no severity:
    /// its sources assign none.
    nonisolated struct PKFinding: Codable, Equatable, Sendable {
        nonisolated struct Source: Codable, Equatable, Sendable {
            var label: String
            var url: String?

            /// The link as a reader sees it, its escapes undone, so a name it carries reads as
            /// the name. Every check for a hidden name reads this, never ``url``.
            var readableURL: String? {
                url.map { $0.removingPercentEncoding ?? $0 }
            }
        }

        var subject: String
        var with: String
        var mechanism: String?
        /// What was measured.
        var effect: String
        var source: Source?
    }

    nonisolated struct Note: Codable, Equatable, Sendable {
        nonisolated struct Descriptor: Codable, Equatable, Sendable {
            var name: String
            var domain: String
        }

        var tSec: Int
        var kind: String
        /// `nil` for a note with ratings or descriptors and no words.
        var text: String?
        var shulgin: Int?
        var mood: Int?
        var energy: Int?
        var social: Int?
        var worked: Int?
        var descriptors: [Descriptor]
        var heartRate: Int?
    }
}

// MARK: - Bytes

nonisolated extension PublicSessionSnapshot {
    /// The snapshot as the JSON that is sealed: keys sorted, so the same snapshot is the same
    /// bytes on every device.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// SHA-256 of the snapshot with its publication hour set aside, so two snapshots that show
    /// the same thing share a digest whenever they were built.
    func contentDigest() throws -> Data {
        var content = self
        content.publishedHourEpoch = 0
        return try Data(SHA256.hash(data: content.encoded()))
    }

    /// Every substance name the snapshot publishes, once, in the order a reader meets them:
    /// what a screen lists before the owner creates the link.
    var publishedNames: [String] {
        var seen: Set<String> = []
        return (doses.map(\.name) + lanes.map(\.name) + eliminations.map(\.name)).filter { seen.insert($0).inserted }
    }

    /// The snapshot `json` holds, `nil` unless it is a version this build reads.
    static func decode(_ json: Data) -> PublicSessionSnapshot? {
        guard let snapshot = try? JSONDecoder().decode(PublicSessionSnapshot.self, from: json),
              snapshot.v == currentVersion, snapshot.kind == kind
        else { return nil }
        return snapshot
    }
}

// MARK: - Explicit nulls

private nonisolated extension KeyedEncodingContainer {
    /// Writes `value`, or `null` when there is none.
    mutating func encodeOrNull(_ value: (some Encodable)?, forKey key: Key) throws {
        if let value {
            try encode(value, forKey: key)
        } else {
            try encodeNil(forKey: key)
        }
    }
}

nonisolated extension PublicSessionSnapshot {
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(v, forKey: .v)
        try container.encode(kind, forKey: .kind)
        try container.encode(app, forKey: .app)
        try container.encode(lang, forKey: .lang)
        try container.encode(timeMode, forKey: .timeMode)
        try container.encodeOrNull(startEpoch, forKey: .startEpoch)
        try container.encode(publishedHourEpoch, forKey: .publishedHourEpoch)
        try container.encode(isLive, forKey: .isLive)
        try container.encode(autoUpdate, forKey: .autoUpdate)
        try container.encodeOrNull(title, forKey: .title)
        try container.encodeOrNull(summary, forKey: .summary)
        try container.encode(doses, forKey: .doses)
        try container.encode(lanes, forKey: .lanes)
        try container.encode(eliminations, forKey: .eliminations)
        try container.encode(classWarnings, forKey: .classWarnings)
        try container.encode(pkFindings, forKey: .pkFindings)
        try container.encode(notes, forKey: .notes)
    }
}

nonisolated extension PublicSessionSnapshot.Dose {
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeOrNull(amount, forKey: .amount)
        try container.encode(unit, forKey: .unit)
        try container.encode(amountText, forKey: .amountText)
        try container.encode(unknown, forKey: .unknown)
        try container.encode(approximate, forKey: .approximate)
        try container.encode(route, forKey: .route)
        try container.encode(routeText, forKey: .routeText)
        try container.encode(tSec, forKey: .tSec)
        try container.encodeOrNull(endSec, forKey: .endSec)
        try container.encode(color, forKey: .color)
        try container.encode(background, forKey: .background)
        try container.encode(endsInSleep, forKey: .endsInSleep)
        try container.encodeOrNull(phases, forKey: .phases)
        try container.encodeOrNull(curve, forKey: .curve)
    }
}

nonisolated extension PublicSessionSnapshot.Elimination {
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(color, forKey: .color)
        try container.encode(doseCount, forKey: .doseCount)
        try container.encode(model, forKey: .model)
        try container.encodeOrNull(halfLifeMin, forKey: .halfLifeMin)
        try container.encode(unit, forKey: .unit)
        try container.encode(startSec, forKey: .startSec)
        try container.encode(durSec, forKey: .durSec)
        try container.encodeOrNull(peakAmount, forKey: .peakAmount)
        try container.encodeOrNull(t50Sec, forKey: .t50Sec)
        try container.encodeOrNull(t90Sec, forKey: .t90Sec)
        try container.encodeOrNull(clearedSec, forKey: .clearedSec)
        try container.encodeOrNull(samples, forKey: .samples)
    }
}

nonisolated extension PublicSessionSnapshot.PKFinding {
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(subject, forKey: .subject)
        try container.encode(with, forKey: .with)
        try container.encodeOrNull(mechanism, forKey: .mechanism)
        try container.encode(effect, forKey: .effect)
        try container.encodeOrNull(source, forKey: .source)
    }
}

nonisolated extension PublicSessionSnapshot.PKFinding.Source {
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
        try container.encodeOrNull(url, forKey: .url)
    }
}

nonisolated extension PublicSessionSnapshot.Note {
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tSec, forKey: .tSec)
        try container.encode(kind, forKey: .kind)
        try container.encodeOrNull(text, forKey: .text)
        try container.encodeOrNull(shulgin, forKey: .shulgin)
        try container.encodeOrNull(mood, forKey: .mood)
        try container.encodeOrNull(energy, forKey: .energy)
        try container.encodeOrNull(social, forKey: .social)
        try container.encodeOrNull(worked, forKey: .worked)
        try container.encode(descriptors, forKey: .descriptors)
        try container.encodeOrNull(heartRate, forKey: .heartRate)
    }
}
