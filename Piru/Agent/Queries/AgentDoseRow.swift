import Foundation
import SwiftData

/// One logged dose as an agent reads it. The members a scope guards are set
/// only when the grant holds that scope; without it the value is never read
/// off the entry.
nonisolated struct AgentDoseRow: Codable, Equatable, Sendable {
    let id: UUID
    /// The substance's catalog name.
    let substance: String
    let productName: String?
    let saltForm: String?
    /// `nil` for a dose logged with its amount unknown.
    let amount: Double?
    let unit: String
    let isApproximate: Bool
    let route: String
    let time: Date
    let endTime: Date?
    /// Where the amount falls on the substance's dose ladder for this route.
    let doseTier: String?
    let sessionId: UUID?
    let note: String?
    let tags: [String]?
    let place: AgentPlace?
}

/// Where a dose was logged.
nonisolated struct AgentPlace: Codable, Equatable, Sendable {
    let name: String?
    let latitude: Double?
    let longitude: Double?

    static let schema = AgentSchema.object([
        .optional("name", .anyString),
        .optional("latitude", .anyNumber),
        .optional("longitude", .anyNumber),
    ])
}

@MainActor
extension AgentDoseRow {
    static let schema = AgentSchema.object([
        .required("id", .anyString),
        .required("substance", .anyString),
        .optional("productName", .anyString),
        .optional("saltForm", .anyString),
        .optional("amount", .anyNumber, "Absent when the dose was logged with its amount unknown."),
        .required("unit", .anyString),
        .required("isApproximate", .boolean),
        .required("route", .anyString),
        .required("time", .dateTime),
        .optional("endTime", .dateTime),
        .optional("doseTier", .oneOf(DoseLevel.allCases.map(\.rawValue)), "Where the amount falls on the substance's dose ladder."),
        .optional("sessionId", .anyString),
        .optional("note", .anyString, "Needs the notes scope."),
        .optional("tags", .list(.anyString), "Needs the notes scope."),
        .optional("place", AgentPlace.schema, "Needs the locations scope."),
    ])

    /// The row for `entry`, with notes and tags only when `notes` is set and
    /// the place only when `places` is. The catalog must be loaded.
    @MainActor
    init(_ entry: DoseEntry, notes: Bool, places: Bool) {
        let substance = SubstanceLibrary.lookup(entry.substance)
        id = entry.id
        self.substance = substance?.name ?? entry.substance
        productName = entry.productName
        saltForm = entry.saltForm
        amount = entry.isUnknownDose ? nil : entry.amount.agentValue
        unit = entry.unit
        isApproximate = entry.isApproximate
        route = entry.route.rawValue
        time = entry.timestamp
        endTime = entry.endTime
        doseTier = substance.flatMap { entry.doseLevel(on: $0) }?.rawValue
        sessionId = entry.session?.id
        if notes {
            note = entry.notes?.trimmingCharacters(in: .whitespacesAndNewlines).agentNonEmpty
            let entryTags = entry.tags
            tags = entryTags.isEmpty ? nil : entryTags
        } else {
            note = nil
            tags = nil
        }
        if places, entry.locationName != nil || entry.latitude != nil {
            place = AgentPlace(name: entry.locationName, latitude: entry.latitude, longitude: entry.longitude)
        } else {
            place = nil
        }
    }
}

nonisolated extension Double {
    /// The number as a result carries it: `nil` when it is not finite, else
    /// rounded to four decimals, which is finer than any figure Piru shows.
    var agentValue: Double? {
        guard isFinite else { return nil }
        return (self * 10_000).rounded() / 10_000
    }

    /// ``agentValue``, with 0 standing in for a number that is not finite.
    var agentNumber: Double {
        agentValue ?? 0
    }
}

nonisolated extension String {
    var agentNonEmpty: String? {
        isEmpty ? nil : self
    }
}

extension AgentCall {
    /// Whether rows of this call carry notes and tags.
    func includesNotes() -> Bool {
        includes(.notes, redacting: .notes)
    }

    /// Whether rows of this call carry places.
    func includesPlaces() -> Bool {
        includes(.locations, redacting: .locations)
    }

    /// The route an argument names, by its raw value.
    static func route(named name: String?) throws -> RouteOfAdministration? {
        guard let name else { return nil }
        guard let route = RouteOfAdministration(rawValue: name) else {
            throw AgentError.invalid("arguments.route must be one of: \(RouteOfAdministration.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return route
    }

    static let routeSchema = AgentSchema.oneOf(RouteOfAdministration.allCases.map(\.rawValue))

    /// The catalog or custom substance `name` resolves to, as the journal
    /// stores it; refused when nothing is called that.
    func resolve(_ name: String) async throws -> NamedSubstance {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let named = await SubstanceLibrary.resolveNamed(trimmed) else {
            throw AgentError.unknownSubstance(name)
        }
        return named
    }
}
