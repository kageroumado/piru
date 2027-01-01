import Foundation

/// `piru_lookup_substance`: what the bundled catalog knows about one
/// substance. Reads nothing from the journal.
@MainActor
enum AgentLookupSubstance {
    private enum Limits {
        static let queryLength = 120
        static let countryCodeLength = 8
        static let aliases = 12
        static let bindings = 40
    }

    nonisolated struct Input: Codable, Equatable, Sendable {
        var query: String
        var includeDeepPharmacology: Bool?
        var countryCode: String?
    }

    nonisolated struct Span: Codable, Equatable, Sendable {
        let min: Double
        let max: Double

        static let schema = AgentSchema.object([.required("min", .anyNumber), .required("max", .anyNumber)])
    }

    nonisolated struct Ladder: Codable, Equatable, Sendable {
        let threshold: Double?
        let light: Span?
        let common: Span?
        let strong: Span?
        let heavy: Double?
    }

    nonisolated struct Duration: Codable, Equatable, Sendable {
        let onset: Span?
        let comeup: Span?
        let peak: Span?
        let offset: Span?
        let afterglow: Span?
        let total: Span?
    }

    nonisolated struct Route: Codable, Equatable, Sendable {
        let route: String
        let unit: String
        /// `therapeutic`, `recreational` or `unknown`: the setting the ladder's source describes.
        let doseContext: String
        let doseLadder: Ladder?
        let durationMinutes: Duration?
    }

    nonisolated struct Binding: Codable, Equatable, Sendable {
        let target: String
        let action: String
        /// `weak`, `significant` or `primary`.
        let affinity: String
    }

    nonisolated struct Pharmacology: Codable, Equatable, Sendable {
        let summary: String?
        let description: String?
        let primaryTargets: [String]
        let bindings: [Binding]
    }

    nonisolated struct Reference: Codable, Equatable, Sendable {
        let title: String?
        let doi: String?
        let pmid: Int?
        let url: String?
        /// `refutes`, `retractedSource` or `dataset`.
        let role: String
        /// The source was retracted: it is cited to show where the belief came from.
        let isRetracted: Bool
        let note: String?
    }

    nonisolated struct Misconception: Codable, Equatable, Sendable {
        /// A belief that is wrong.
        let mistakenBelief: String
        let correction: String
        let citations: [Reference]
    }

    nonisolated struct RegulatoryStatus: Codable, Equatable, Sendable {
        let countryCode: String
        let legalStatus: String?
        let dispensingStatus: String?
        let status: String
        let schedule: String?
        let approvedGenericName: String?
        let legalNote: String?
        let sources: [String]
    }

    nonisolated struct Output: Codable, Equatable, Sendable {
        let name: String
        let displayName: String?
        /// The product or form the query named, when it named one.
        let productName: String?
        let saltForm: String?
        let aliases: [String]
        let category: String
        let defaultRoute: String
        let routes: [Route]
        let halfLifeMinutes: Double?
        let halfLifeRangeMinutes: Span?
        let regulatory: RegulatoryStatus?
        let pharmacology: Pharmacology?
        let misconceptions: [Misconception]?
    }

    static let tool = AgentTool(
        "piru_lookup_substance",
        title: "Look up a substance",
        description: """
        What the bundled catalog records about a substance: names, category, routes, the dose ladder and \
        duration its sources state for each route, half-life, and per-country legal and dispensing status \
        (Rx/OTC and controlled-substance schedule). With includeDeepPharmacology: mechanism, \
        receptor bindings, and common misconceptions with the work that corrects them. A reference, not \
        medical or legal advice and not a recommendation to take any amount. Reads nothing from the journal.
        """,
        scopes: [.reference],
        input: [
            .required("query", .text(Limits.queryLength), "A substance, by any name the catalog knows."),
            .optional("includeDeepPharmacology", .boolean, "Default false."),
            .optional("countryCode", .text(Limits.countryCodeLength), "ISO 3166-1 alpha-2 country code (e.g. US, GB, FR, JP). Defaults to the device region."),
        ],
        output: [
            .required("name", .anyString),
            .optional("displayName", .anyString),
            .optional("productName", .anyString),
            .optional("saltForm", .anyString),
            .required("aliases", .list(.anyString)),
            .required("category", .anyString),
            .required("defaultRoute", .anyString),
            .required("routes", .list(.object([
                .required("route", .anyString),
                .required("unit", .anyString),
                .required("doseContext", .anyString, "The setting the ladder's source describes: therapeutic, recreational or unknown."),
                .optional("doseLadder", .object([
                    .optional("threshold", .anyNumber),
                    .optional("light", Span.schema),
                    .optional("common", Span.schema),
                    .optional("strong", Span.schema),
                    .optional("heavy", .anyNumber),
                ]), "The ranges the catalog's sources state, in this route's unit."),
                .optional("durationMinutes", .object([
                    .optional("onset", Span.schema),
                    .optional("comeup", Span.schema),
                    .optional("peak", Span.schema),
                    .optional("offset", Span.schema),
                    .optional("afterglow", Span.schema),
                    .optional("total", Span.schema),
                ])),
            ]))),
            .optional("halfLifeMinutes", .anyNumber),
            .optional("halfLifeRangeMinutes", Span.schema),
            .optional("regulatory", .object([
                .required("countryCode", .anyString),
                .optional("legalStatus", .anyString, "Controlled-substance status: legal, controlled, decriminalized, precursor_controlled, analog_covered, prohibited, or restricted."),
                .optional("dispensingStatus", .anyString, "Dispensing status: otc, pharmacy_only, rx_otc_dependent, rx, approved_unspecified, or none."),
                .required("status", .anyString, "Summary regulatory status token."),
                .optional("schedule", .anyString),
                .optional("approvedGenericName", .anyString),
                .optional("legalNote", .anyString),
                .required("sources", .list(.anyString)),
            ]), "Legal and dispensing status for the requested country (or device region when omitted), if indexed."),
            .optional("pharmacology", .object([
                .optional("summary", .anyString),
                .optional("description", .anyString),
                .required("primaryTargets", .list(.anyString)),
                .required("bindings", .list(.object([
                    .required("target", .anyString),
                    .required("action", .anyString),
                    .required("affinity", .oneOf(["weak", "significant", "primary"])),
                ]))),
            ])),
            .optional("misconceptions", .list(.object([
                .required("mistakenBelief", .anyString, "A belief that is wrong."),
                .required("correction", .anyString),
                .required("citations", .list(.object([
                    .optional("title", .anyString),
                    .optional("doi", .anyString),
                    .optional("pmid", .anyInteger),
                    .optional("url", .anyString),
                    .required("role", .anyString),
                    .required("isRetracted", .boolean, "A retracted source, cited to show where the belief came from."),
                    .optional("note", .anyString),
                ]))),
            ]))),
        ],
        run: run,
    )

    static func run(_ call: AgentCall, _ input: Input) async throws -> Output {
        let named = try await call.resolve(input.query)
        try call.checkpoint()
        let deep = input.includeDeepPharmacology ?? false
        // Mechanism, bindings and misconceptions are on the full record alone.
        let substance = deep ? SubstanceLibrary.resolveFull(named.substance.name) ?? named.substance : named.substance
        let aliases = substance.popularAliases.isEmpty ? substance.aliases : substance.popularAliases
        let requestedCountry = input.countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let targetCountry = (requestedCountry?.isEmpty == false ? requestedCountry : nil)
            ?? Locale.current.region?.identifier.uppercased()
        let regulatoryEntry = targetCountry.flatMap {
            SubstanceStore.shared.regulatoryEntry(forSubstanceName: substance.name, countryCode: $0)
        }
        return Output(
            name: substance.name,
            displayName: substance.displayName,
            productName: named.productName,
            saltForm: named.saltForm,
            aliases: Array(aliases.prefix(Limits.aliases)),
            category: substance.category.rawValue,
            defaultRoute: substance.defaultRoute.rawValue,
            routes: substance.routes.map { route in
                Route(
                    route: route.route.rawValue,
                    unit: route.unit,
                    doseContext: route.doseContext.rawValue,
                    doseLadder: ladder(route.doses),
                    durationMinutes: route.duration.map(duration),
                )
            },
            halfLifeMinutes: substance.halfLifeMinutes?.agentValue,
            halfLifeRangeMinutes: substance.halfLifeRangeMinutes.flatMap(span),
            regulatory: regulatoryEntry.map(regulatory),
            pharmacology: deep ? substance.mechanismOfAction.map(pharmacology) : nil,
            misconceptions: deep ? substance.misconceptions.map(misconception).agentNonEmpty : nil,
        )
    }

    private static func regulatory(_ entry: SubstanceRegulatoryEntry) -> RegulatoryStatus {
        RegulatoryStatus(
            countryCode: entry.countryCode,
            legalStatus: entry.effectiveLegalStatus?.rawValue,
            dispensingStatus: entry.effectiveDispensingStatus?.rawValue,
            status: entry.status,
            schedule: entry.trimmedSchedule,
            approvedGenericName: entry.approvedGenericName?.agentNonEmpty,
            legalNote: entry.legalNote?.agentNonEmpty,
            sources: entry.sourceDisplayNames,
        )
    }

    private static func span(_ range: ClosedRange<Double>) -> Span? {
        guard let min = range.lowerBound.agentValue, let max = range.upperBound.agentValue else { return nil }
        return Span(min: min, max: max)
    }

    private static func phase(_ range: DurationRange?) -> Span? {
        guard let range, let min = range.min.agentValue, let max = range.max.agentValue else { return nil }
        return Span(min: min, max: max)
    }

    private static func ladder(_ doses: DoseRange) -> Ladder? {
        let ladder = Ladder(
            threshold: doses.threshold?.agentValue, light: doses.light.flatMap(span), common: doses.common.flatMap(span),
            strong: doses.strong.flatMap(span), heavy: doses.heavy?.agentValue,
        )
        let isEmpty = ladder.threshold == nil && ladder.light == nil && ladder.common == nil && ladder.strong == nil && ladder.heavy == nil
        return isEmpty ? nil : ladder
    }

    private static func duration(_ profile: DurationProfile) -> Duration {
        Duration(
            onset: phase(profile.onset), comeup: phase(profile.comeup), peak: phase(profile.peak),
            offset: phase(profile.offset), afterglow: phase(profile.afterglow), total: phase(profile.total),
        )
    }

    private static func pharmacology(_ mechanism: MechanismOfAction) -> Pharmacology {
        Pharmacology(
            summary: mechanism.summary.agentNonEmpty,
            description: mechanism.description.agentNonEmpty,
            primaryTargets: mechanism.primaryTargets,
            bindings: mechanism.bindings.prefix(Limits.bindings).map { binding in
                Binding(target: binding.target, action: binding.action.rawValue, affinity: name(of: binding.affinity))
            },
        )
    }

    private static func misconception(_ myth: MythBust) -> Misconception {
        Misconception(
            mistakenBelief: myth.claim,
            correction: myth.correction,
            citations: myth.citations.map { cited in
                Reference(
                    title: cited.citation.title, doi: cited.citation.doi, pmid: cited.citation.pmid, url: cited.citation.url,
                    role: cited.role.rawValue, isRetracted: cited.role == .retractedSource, note: cited.note,
                )
            },
        )
    }

    private static func name(of affinity: BindingAffinity) -> String {
        switch affinity {
        case .weak: "weak"
        case .significant: "significant"
        case .primary: "primary"
        }
    }
}
