import Foundation
import GRDB

/// The fixed tablet/capsule strengths a branded product ships in (Concerta →
/// 18/27/36/54 mg), from the bundled `product_strengths` table.
///
/// **Display/entry convenience only** — the strengths let a logged brand be
/// entered as a *pill* (a chip sets the dose `amount`), exactly as the alcohol
/// logger lets a drink be entered by volume. They drive no pharmacology, no PSID
/// identity, no dose ladder, and no curve.
struct ProductStrengths: Equatable {
    /// Available per-unit strengths in milligrams, ascending.
    let strengths: [Double]
    /// Dosage form — `"tablet"` or `"capsule"` (drives the count noun).
    let form: String
}

/// PSID (Piru Substance ID) resolution — the forward name/alias → FAMILY + form
/// maps the Stage 0.3 dose backfill and identity-keyed features read. The
/// reverse `uid → substances` lookups live on the main type.
extension SubstanceStore {
    /// The tablet/capsule strengths a logged product name ships in ("Concerta" →
    /// 18/27/36/54 mg tablets), or `nil` when the name isn't a known branded
    /// product — in which case the dose stays free-form milligrams.
    ///
    /// **Raw library value**, keyed by a plain lowercased product name (matching
    /// the pipeline's simple key, which deliberately keeps "Ritalin LA" distinct
    /// from "Ritalin"). Display/entry only — see ``ProductStrengths``.
    func productStrengths(forProduct name: String) -> ProductStrengths? {
        productStrengthIndex[name.lowercased().trimmingCharacters(in: .whitespaces)]
    }

    /// Cited route-specific time-to-peak (`pk_routes.tmax_min`) in minutes,
    /// preferring human study rows. `nil` when no positive Tmax exists for
    /// that substance and route.
    func pkRouteTmaxMinutes(forSubstanceName name: String, route: RouteOfAdministration) -> Double? {
        guard !route.isLocalOnly, let sid = substanceID(forNameOrAlias: name) else { return nil }
        return pkRouteTmaxIndex[PKRouteKey(substanceID: sid, route: route)]
    }

    /// Cited route-specific `tmax_min` index (`pk_routes`), preferring human
    /// study rows, behind ``SubstanceStore/pkRouteTmaxIndex``.
    nonisolated static func loadPKRouteTmax(_ db: Database) throws -> [PKRouteKey: Double] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT substance_id, route, tmax_min
          FROM pk_routes
         WHERE tmax_min IS NOT NULL AND tmax_min > 0
         ORDER BY CASE WHEN species IS NULL OR lower(species) = 'human' THEN 0 ELSE 1 END, id ASC
        """)
        var index: [PKRouteKey: Double] = [:]
        for row in rows {
            let sid: Int64 = row["substance_id"]
            let route = RouteOfAdministration.from(string: row["route"] as String)
            guard !route.isLocalOnly else { continue }
            let key = PKRouteKey(substanceID: sid, route: route)
            if index[key] == nil, let tmax = row["tmax_min"] as Double?, tmax > 0 {
                index[key] = tmax
            }
        }
        return index
    }

    /// The duration-of-effect envelope for a named product ("Concerta" → ~12 h),
    /// or `nil` when the product isn't an authored extended-release formulation.
    /// Keyed by the plain lowercased product name (Concerta ≠ Ritalin LA ≠ Adderall
    /// XR, even though all are "XR"). Lets an ER brand draw a real curve instead of
    /// the parent's IR curve — see `product_durations`.
    func productDuration(forProduct name: String) -> DurationProfile? {
        productDurationIndex[name.lowercased().trimmingCharacters(in: .whitespaces)]
    }

    /// How a named product releases its dose ("Concerta" → a 22% overcoat plus a 78%
    /// osmotic core), or `nil` when no release profile is authored for it. Keyed like
    /// ``productDuration(forProduct:)`` — see `product_release`.
    func productRelease(forProduct name: String) -> ProductRelease? {
        productReleaseIndex[name.lowercased().trimmingCharacters(in: .whitespaces)]
    }

    /// The measured time course of effect for a named product ("Concerta" → rising to
    /// its 6 h peak), as points relative to its own peak, or `nil` when no classroom
    /// study's course is authored for it. Keyed like ``productDuration(forProduct:)``
    /// — see `product_effect_course`.
    func productEffectCourse(forProduct name: String) -> [EffectCourse.Point]? {
        productEffectCourseIndex[name.lowercased().trimmingCharacters(in: .whitespaces)]
    }

    /// Every authored effect course (`product_effect_course`), its points in order,
    /// keyed by lowercased product name — the read behind ``productEffectCourseIndex``.
    nonisolated static func loadEffectCourses(_ db: Database) throws -> [String: [EffectCourse.Point]] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT product_normalized, minutes, effect
          FROM product_effect_course
         ORDER BY product_normalized, point_index
        """)
        var points: [String: [EffectCourse.Point]] = [:]
        for row in rows {
            points[row["product_normalized"] as String, default: []].append(EffectCourse.Point(
                minutes: row["minutes"] as Double,
                effect: row["effect"] as Double,
            ))
        }
        return points
    }
    /// The PSID FAMILY (`substance_uid`) for a substance named or aliased
    /// `nameOrAlias`, or `nil` when the name doesn't resolve or the row has no uid.
    ///
    /// **Raw library value** — bypasses the custom overlay; app code resolves
    /// through ``SubstanceLibrary/substanceUID(for:)``.
    func substanceUID(forNameOrAlias nameOrAlias: String) -> String? {
        guard let id = substanceID(forNameOrAlias: nameOrAlias) else { return nil }
        return idToUIDIndex[id]
    }

    /// The isomer form-code a logged name/alias names ("Focalin" → `"D"`), from
    /// the facet-annotated alias table, or `nil` for the racemic/unspecified form.
    /// Lets the PSID backfill recover the form a legacy string logged.
    func isomer(forNameOrAlias nameOrAlias: String) -> String? {
        aliasIsomerIndex[nameOrAlias.lowercased()]
    }

    /// The release form-code a logged name/alias names ("Concerta"/"Adderall XR" →
    /// `"XR"`, "Vivitrol" → `"DEP"`), or `nil` for the standard/unspecified form.
    /// The release sibling of ``isomer(forNameOrAlias:)``; a brand can name both
    /// axes at once ("Focalin XR" → isomer `"D"` + release `"XR"`).
    func releaseForm(forNameOrAlias nameOrAlias: String) -> String? {
        aliasReleaseFormIndex[nameOrAlias.lowercased()]
    }

    /// The injectable-ester label a logged name/alias names ("Estradiol Valerate" →
    /// `"Valerate"`), or `nil` for a name that doesn't name an ester. The salt/ester
    /// sibling of ``releaseForm(forNameOrAlias:)``; lets a search stage the dose with
    /// the ester pre-selected on `saltForm`.
    func saltForm(forNameOrAlias nameOrAlias: String) -> String? {
        aliasSaltFormIndex[nameOrAlias.lowercased()]
    }

    /// Row ids sharing the PSID FAMILY `uid`, in canonical-name order; empty when
    /// unknown. Usually one row, several for co-familied-but-unfolded pairs.
    func substanceIDs(forUID uid: String) -> [Int64] {
        uidToID[uid] ?? []
    }

    /// Identifies one `substance_forms` row for a substance. See
    /// ``SubstanceStore/formTitleIndex`` for why this keys on the row id and omits
    /// salt. `stereo`/`release` use the PSID facet codes, where `"0"` is the
    /// racemic/standard sentinel.
    struct FormKey: Hashable {
        let substanceID: Int64
        let stereo: String
        let release: String
    }

    /// A branded product of a substance for the QuickLog brand picker — "Concerta",
    /// "Ritalin LA", "Adderall XR", or an enantiomer-specific brand such as
    /// "Dexedrine", "Zenzedi", or "Focalin XR". Carries the isomer and release
    /// facets the brand names so the picker filters to brands matching the
    /// active stereoisomer, plus optional Schema v7 country/regulatory metadata.
    nonisolated struct BrandProduct: Hashable, Sendable {
        let name: String
        let isomer: String?
        let releaseForm: String?
        let brandRank: Int?
        let hasCurve: Bool
        let hasStrengths: Bool
        let countryCodes: [String]
        let rxOTCStatus: String?

        init(
            name: String,
            isomer: String? = nil,
            releaseForm: String?,
            brandRank: Int?,
            hasCurve: Bool,
            hasStrengths: Bool = false,
            countryCodes: [String] = [],
            rxOTCStatus: String? = nil,
        ) {
            self.name = name
            self.isomer = isomer
            self.releaseForm = releaseForm
            self.brandRank = brandRank
            self.hasCurve = hasCurve
            self.hasStrengths = hasStrengths
            self.countryCodes = countryCodes
            self.rxOTCStatus = rxOTCStatus
        }

        /// A brand leads the menu (rather than hiding under "More…") when it draws a
        /// real curve, ships curated strengths, or is a curated flagship — the ones
        /// a person is likely to take.
        var isFlagship: Bool {
            hasCurve || hasStrengths || brandRank != nil
        }
        /// Extended-release when the brand names the XR facet; immediate/unspecified
        /// otherwise (the "Regular" path, which draws the base curve).
        var isExtendedRelease: Bool {
            releaseForm != nil && releaseForm != PSID.unspecifiedFacet
        }

        /// Concise country-aware legal badge (`Rx`, `OTC`, `POM`, `P`, `GSL`, schedule)
        /// for this brand, preferring the brand's own `rx_otc_status` when applicable
        /// to `countryCode` and falling back to the base substance's country record.
        func legalBadge(
            countryCode: String?,
            fallbackRegulatory: SubstanceRegulatoryEntry?,
        ) -> String? {
            let code = countryCode?.uppercased()
            let matchesRegion = countryCodes.isEmpty || (code.map(countryCodes.contains) ?? true)
            if matchesRegion, let status = rxOTCStatus,
               let badge = SubstanceRegulatoryStatusFormatter.shortBadge(status: status, countryCode: code) {
                return badge
            }
            return fallbackRegulatory?.shortBadge
        }
    }

    /// The branded products matching a substance's PSID FAMILY `uid` and active
    /// `isomer` (`nil` for the racemic/mixed-salt parent, `"D"` for dextro-isomer
    /// products such as Dexedrine / Zenzedi / Focalin XR), flagships first then
    /// niche, each group alphabetical.
    func brandProducts(forUID uid: String, isomer: String? = nil) -> [BrandProduct] {
        let normalizedIsomer = isomer.flatMap { $0.isEmpty || $0 == PSID.unspecifiedFacet ? nil : $0 }
        return (brandProductsByUID[uid] ?? []).filter { $0.isomer == normalizedIsomer }
    }

    /// Every branded product across all isomers of a PSID FAMILY `uid`. Used when
    /// matching a searched brand name regardless of whether it names a racemate or
    /// an enantiomer.
    func allBrandProducts(forUID uid: String) -> [BrandProduct] {
        brandProductsByUID[uid] ?? []
    }

    /// The composed display title for the form a logged name/alias names —
    /// "Dexmethylphenidate XR" for `"Focalin XR"`, "Methylphenidate XR" for
    /// `"Concerta"`, "Methylphenidate" for a plain one. `nil` when the name doesn't
    /// resolve or names no enumerated form, so callers fall back to the canonical
    /// name.
    ///
    /// Titles come straight from the build's `substance_forms`, so composition
    /// (which facet leads, how a suffix reads) is decided once, in the pipeline.
    func formTitle(forNameOrAlias nameOrAlias: String) -> String? {
        formTitle(
            forNameOrAlias: nameOrAlias,
            isomer: isomer(forNameOrAlias: nameOrAlias),
            release: releaseForm(forNameOrAlias: nameOrAlias),
        )
    }

    /// ``formTitle(forNameOrAlias:)`` with the facets supplied rather than
    /// recovered from the name — the form a *logged dose* records.
    ///
    /// A dose's facets don't always come from its name: an isomer can be picked
    /// ("Ketamine" + `S` = Esketamine, where the string names no enantiomer), and
    /// the name a dose is stored under is canonical anyway, so asking it about
    /// facets would answer for the base form. Titling a dose therefore has to pass
    /// what the *entry* holds.
    ///
    /// A `nil` isomer selects the substance's default stereo and a `nil` release
    /// the standard one, so a plain dose composes its plain title — including on
    /// an enantiomer kept as its own row, whose default form is not `"0"`.
    func formTitle(forNameOrAlias nameOrAlias: String, isomer: String?, release: String?) -> String? {
        guard let id = substanceID(forNameOrAlias: nameOrAlias) else { return nil }
        return formTitleIndex[FormKey(
            substanceID: id,
            stereo: isomer.flatMap { $0.isEmpty ? nil : $0 } ?? defaultStereo(forSubstanceID: id),
            release: release.flatMap { $0.isEmpty ? nil : $0 } ?? PSID.unspecifiedFacet,
        )]
    }

    /// The stereo facet of a row's default form: `"0"` unless the row is itself
    /// an enantiomer (Levetiracetam → `"S"`).
    func defaultStereo(forSubstanceID id: Int64) -> String {
        defaultStereoIndex[id] ?? PSID.unspecifiedFacet
    }

    /// The PSID of the default form a name or alias resolves to — the one a box
    /// or label that names no form identifies. Co-familied rows share a FAMILY,
    /// so this differs from composing the FAMILY alone exactly when the row is an
    /// enantiomer of its own.
    func defaultPSID(forNameOrAlias nameOrAlias: String) -> String? {
        guard let id = substanceID(forNameOrAlias: nameOrAlias), let uid = idToUIDIndex[id] else { return nil }
        return PSID.compose(family: uid, stereo: defaultStereo(forSubstanceID: id))
    }
}
