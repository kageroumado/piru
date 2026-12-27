import Foundation

// MARK: - Static façade

/// Static façade matching the legacy `SubstanceLibrary` API. Lets every call
/// site keep working with a stable shape while the store underneath is
/// GRDB-backed. Inlined into call sites would be the long-term cleanup, but
/// the façade is zero-cost so a one-line `enum` is the right level of
/// abstraction for the migration to land cleanly.
///
/// ## User-defined overlay
///
/// Single-substance lookups (`lookup`, `lookupByNameOrAlias`) consult
/// ``CustomSubstanceStore`` and overlay any user-defined entry on top of the
/// library result, so the timeline and PK pipeline pick up user-corrected
/// duration profiles where the bundled DB has none. The browse APIs (`all`,
/// `substances(in:)`) list catalog substances only, with any override applied:
/// the Library tab shows custom substances in their own section. Search also
/// ranks the user's own names (``personalSearchKeys(for:)``), so a custom
/// substance is found wherever a catalog one is.
@MainActor
enum SubstanceLibrary {
    static var all: [Substance] {
        overlayAll(SubstanceStore.shared.all)
    }

    /// Apply personal overrides across a browse list.
    ///
    /// The contract this establishes, and the point of it: **a `Substance` that
    /// came from `SubstanceLibrary` already carries the user's name for it.** No
    /// call site needs to re-resolve a personal name, and none can forget to —
    /// which is what left the Library list and Search showing "Mephedrone" while
    /// the detail screen showed "4-MMC".
    ///
    /// Free when the user has no customs, which is the overwhelming case: the
    /// early return skips the whole map rather than doing 1,736 dictionary hits
    /// to change nothing.
    /// Attach any user-defined unit aliases to `substance`, without copying
    /// when the user has none for it.
    private static func attachingCustomUnits(to substance: Substance, from units: CustomUnitStore) -> Substance {
        let aliases = units.aliases(forSubstanceNamed: substance.name)
        guard !aliases.isEmpty else { return substance }
        var copy = substance
        copy.customUnitAliases = aliases
        return copy
    }

    static func overlayAll(_ substances: [Substance]) -> [Substance] {
        let customs = CustomSubstanceStore.current
        let units = CustomUnitStore.current
        guard !customs.all.isEmpty || !units.all.isEmpty else { return substances }
        return substances.map { substance in
            let overridden = customs.first(whereName: substance.name).map { substance.applyingOverride(from: $0) } ?? substance
            return attachingCustomUnits(to: overridden, from: units)
        }
    }
    static var count: Int {
        SubstanceStore.shared.count
    }
    static var nonEmptyCategories: [SubstanceCategory] {
        SubstanceStore.shared.nonEmptyCategories
    }
    static func substances(in category: SubstanceCategory) -> [Substance] {
        overlayAll(SubstanceStore.shared.substances(in: category))
    }

    /// Browse-category histogram (count per browse category) — the cheap path
    /// for the Library cards' counts. See ``SubstanceStore/categorySummary()``.
    static func categorySummary() -> [SubstanceCategory: Int] {
        SubstanceStore.shared.categorySummary()
    }

    /// Browse-surfacing substance count per metadata tag — the tag cards'
    /// counterpart to ``categorySummary()``.
    static func tagSummary() -> [String: Int] {
        SubstanceStore.shared.tagSummary()
    }

    /// Exact-canonical lightweight detail shell from the warm batch cache, or
    /// `nil` (cache cold, or not a canonical substance). See
    /// ``SubstanceStore/shellRow(_:)``. Overlay-aware so a personalized display
    /// name shows on the shell too.
    static func shell(_ name: String) -> Substance? {
        guard let row = SubstanceStore.shared.shellRow(name) else { return nil }
        return overlayCustom(library: row, query: name)
    }

    /// Browsable substances flagged with a metadata `tag` (e.g. `"common"`,
    /// `"research-chemical"`). Unlike ``substances(in:)`` this cuts *across*
    /// categories — the Library's Common card surfaces alcohol, caffeine, and
    /// cannabis side by side regardless of their resolved class.
    static func substances(taggedWith tag: String) -> [Substance] {
        overlayAll(SubstanceStore.shared.all.filter {
            $0.displayClass.surfacesInBrowse && $0.tags.contains(tag)
        })
    }

    /// The FULL per-field record — mechanism, bindings, chemistry identifiers,
    /// subjective effects — by canonical name **or any alias**, with the user's
    /// overrides applied. **Detail screens only**: uncached, this runs ~21 SQL
    /// on the main actor per substance, and ``SubstanceStore/ensureAllLoaded()``
    /// never warms its cache. Everything that reads name/category/routes/dose
    /// ladders/durations/half-life belongs on ``lookup(_:)`` — the name is heavy
    /// on purpose, so reaching for it is a deliberate act.
    ///
    /// Canonical-then-alias precedence, so a name that *is* canonical resolves
    /// exactly as before; the alias arm only runs when the canonical one misses.
    static func resolveFull(_ nameOrAlias: String) -> Substance? {
        #if DEBUG && !os(Android)
            PerfProbe.count("resolveFull")
        #endif
        return overlayCustom(library: SubstanceStore.shared.lookupByNameOrAlias(nameOrAlias), query: nameOrAlias)
    }

    /// The canonical name of the substance a dose.wiki article slug names
    /// (`psilocybin-mushrooms` → "Psilocybin"), for links from dose.wiki.
    ///
    /// The build-time `dosewiki_slug` decides first, because a slug is not a
    /// name: the hyphenated form matches no name, and dose.wiki's article
    /// grouping can differ from Piru's ("Psilocybin mushrooms" is its own
    /// substance here). A slug the catalog does not record falls back to the
    /// name and alias search, as written and with hyphens read as spaces.
    /// Await ``SubstanceStore/ensureAllLoaded()`` first.
    static func name(forDosewikiSlug slug: String) -> String? {
        if let canonical = SubstanceStore.shared.canonicalName(forDosewikiSlug: slug),
           let substance = lookup(canonical) {
            return substance.name
        }
        let spaced = slug.replacingOccurrences(of: "-", with: " ")
        return (lookup(slug) ?? lookup(spaced))?.name
    }

    /// The default overlay-aware resolve. A dict hit over the lightweight batch
    /// cache (``SubstanceStore/timelineRow(_:)``) — name, category, routes,
    /// dose ranges (per-salt ladders included), durations, half-life — then any
    /// custom override. Falls back to the full heavy resolve when the batch
    /// cache hasn't matched (cold cache, or a custom-only substance with no
    /// library row), so it never silently drops an override or a custom. Await
    /// ``SubstanceStore/ensureAllLoaded()`` on the path first so the fallback
    /// never fires cold; reach for ``resolveFull(_:)`` only when a detail
    /// screen needs mechanism/bindings/chemistry.
    static func lookup(_ nameOrAlias: String) -> Substance? {
        #if DEBUG && !os(Android)
            PerfProbe.count("lookup")
        #endif
        if let row = SubstanceStore.shared.timelineRow(nameOrAlias) {
            return overlayCustom(library: row, query: nameOrAlias)
        }
        #if DEBUG && !os(Android)
            PerfProbe.count("lookup.batchMiss")
        #endif
        return overlayCustom(library: SubstanceStore.shared.lookupByNameOrAlias(nameOrAlias), query: nameOrAlias)
    }

    // MARK: - PSID (substance_uid) resolution

    /// The PSID FAMILY (`substance_uid`) for the substance named or aliased
    /// `nameOrAlias`, or `nil` when it doesn't resolve. The forward name→uid map
    /// the dose backfill uses. Name resolution runs alongside it.
    static func substanceUID(for nameOrAlias: String) -> String? {
        SubstanceStore.shared.substanceUID(forNameOrAlias: nameOrAlias)
    }

    /// The dose.wiki page slug for a library substance named or aliased
    /// `nameOrAlias`; `nil` for a custom-only substance or one dose.wiki lacks.
    static func dosewikiSlug(for nameOrAlias: String) -> String? {
        SubstanceStore.shared.dosewikiSlug(forNameOrAlias: nameOrAlias)
    }

    /// The PSID of the default form a name or alias resolves to.
    static func defaultPSID(for nameOrAlias: String) -> String? {
        SubstanceStore.shared.defaultPSID(forNameOrAlias: nameOrAlias)
    }

    /// The isomer form-code a logged name/alias names ("Focalin" → `"D"`), from
    /// the facet-annotated alias table, or `nil` for the racemic/unspecified form.
    /// Used by the PSID backfill to recover the form a legacy string logged.
    static func isomer(for nameOrAlias: String) -> String? {
        SubstanceStore.shared.isomer(forNameOrAlias: nameOrAlias)
    }

    /// The release form-code a logged name/alias names ("Concerta" → `"XR"`), or
    /// `nil` for the standard/unspecified form. Used by the PSID backfill to
    /// recover the form a legacy brand string logged.
    static func releaseForm(for nameOrAlias: String) -> String? {
        SubstanceStore.shared.releaseForm(forNameOrAlias: nameOrAlias)
    }

    /// The injectable-ester label a name/alias names ("Estradiol Valerate" →
    /// `"Valerate"`), or `nil`. Lets a search stage the dose with the ester
    /// pre-selected on `saltForm`.
    static func saltForm(for nameOrAlias: String) -> String? {
        SubstanceStore.shared.saltForm(forNameOrAlias: nameOrAlias)
    }

    /// The composed display title for the form a name/alias names ("Concerta" →
    /// "Methylphenidate XR"), or `nil` when it resolves to no enumerated form.
    /// Used by the PSID backfill to snapshot a resolved dose's title.
    static func formTitle(for nameOrAlias: String) -> String? {
        SubstanceStore.shared.formTitle(forNameOrAlias: nameOrAlias)
    }

    /// The tablet/capsule strengths a logged product name ships in ("Concerta" →
    /// 18/27/36/54 mg), or `nil` when the name isn't a known branded product.
    /// Lets the quick-log editor offer a *pill* picker instead of raw milligrams —
    /// display/entry only (see ``ProductStrengths``).
    static func productStrengths(for name: String) -> ProductStrengths? {
        SubstanceStore.shared.productStrengths(forProduct: name)
    }

    /// Cited route-specific time-to-peak (`pk_routes.tmax_min`) in minutes,
    /// or `nil` when `pk_routes` carries none for that substance and route.
    static func pkRouteTmaxMinutes(for nameOrAlias: String, route: RouteOfAdministration) -> Double? {
        SubstanceStore.shared.pkRouteTmaxMinutes(forSubstanceName: nameOrAlias, route: route)
    }

    /// The duration-of-effect envelope for a logged product name ("Concerta" →
    /// ~12 h), or `nil` for a name that isn't an authored extended-release
    /// formulation. Lets the timeline draw an ER brand's own curve rather than the
    /// parent's immediate-release one — see ``SubstanceStore/productDuration(forProduct:)``.
    static func productDuration(for name: String) -> DurationProfile? {
        SubstanceStore.shared.productDuration(forProduct: name)
    }

    /// How a logged product name releases its dose, or `nil` when none is authored —
    /// see ``SubstanceStore/productRelease(forProduct:)``.
    static func productRelease(for name: String) -> ProductRelease? {
        SubstanceStore.shared.productRelease(forProduct: name)
    }

    /// The measured effect points for a logged product name, or `nil` when none is
    /// authored — see ``SubstanceStore/productEffectCourse(forProduct:)``.
    static func productEffectCourse(for name: String) -> [EffectCourse.Point]? {
        SubstanceStore.shared.productEffectCourse(forProduct: name)
    }

    /// How a full meal moves an oral dose of `nameOrAlias` — see
    /// ``SubstanceStore/foodEffect(forSubstanceName:product:)``.
    static func foodEffect(for nameOrAlias: String, product: String?) -> FoodEffect? {
        SubstanceStore.shared.foodEffect(forSubstanceName: nameOrAlias, product: product)
    }

    /// ``formTitle(for:)`` with the facets a logged dose recorded, rather than the
    /// ones its name implies — see ``SubstanceStore/formTitle(forNameOrAlias:isomer:release:)``.
    static func formTitle(for nameOrAlias: String, isomer: String?, release: String?) -> String? {
        SubstanceStore.shared.formTitle(forNameOrAlias: nameOrAlias, isomer: isomer, release: release)
    }

    /// The branded products a substance ships under ("Concerta", "Ritalin LA",
    /// or enantiomer-scoped "Dexedrine", "Zenzedi"), keyed by PSID FAMILY `uid`
    /// and filtered by `isomer`, for the QuickLog brand picker. Raw library value.
    /// See ``SubstanceStore/brandProducts(forUID:isomer:)``.
    static func brandProducts(forUID uid: String, isomer: String? = nil) -> [SubstanceStore.BrandProduct] {
        SubstanceStore.shared.brandProducts(forUID: uid, isomer: isomer)
    }

    /// Accept only products belonging to this substance, including products with
    /// package strengths and no authored timeline.
    static func catalogBrand(_ brand: String?, substanceUID: String?) -> SubstanceStore.BrandProduct? {
        guard let brand, let substanceUID else { return nil }
        return allBrandProducts(forUID: substanceUID)
            .first { $0.name.caseInsensitiveCompare(brand) == .orderedSame }
    }

    /// Every branded product across all isomers of a PSID FAMILY `uid`.
    /// See ``SubstanceStore/allBrandProducts(forUID:)``.
    static func allBrandProducts(forUID uid: String) -> [SubstanceStore.BrandProduct] {
        SubstanceStore.shared.allBrandProducts(forUID: uid)
    }

    /// The substances sharing a PSID FAMILY `uid` (a fold family — a racemate and
    /// its enantiomers, or IR and XR), each overlaid with any custom edit. Empty
    /// when the uid is unknown.
    static func substances(uid: String) -> [Substance] {
        SubstanceStore.shared.substances(uid: uid).map {
            overlayCustom(library: $0, query: $0.name) ?? $0
        }
    }

    /// Whether the substance has at least one active metabolite whose elimination
    /// may outlast the parent — used by the body-load readout to qualify "fully
    /// eliminated" with a metabolite caveat.
    static func hasActiveMetabolite(_ canonicalName: String) -> Bool {
        SubstanceStore.shared.hasActiveMetabolite(canonicalName)
    }

    /// The heart-valve warning for a substance: its own 5-HT2B bindings, an
    /// active metabolite's, or a declaration by its class. `nil` when none holds.
    /// See ``ValvularWarning``.
    static func valvularWarning(for nameOrAlias: String) -> ValvularWarning? {
        let store = SubstanceStore.shared
        return ValvularWarning.resolve(
            bindings: store.bindings(forSubstanceName: nameOrAlias),
            metabolites: store.activeMetaboliteBindings(forSubstanceName: nameOrAlias),
            classWarnings: store.classWarnings(forSubstanceName: nameOrAlias),
        )
    }

    static func search(_ query: String, limit: Int = 50, mode: LibraryMode? = nil) -> [Substance] {
        searchMatches(query, limit: limit, mode: mode).map(\.substance)
    }

    /// The user's own names as search keys: each custom substance and
    /// combination product by name and label, each relabel by its label. A name
    /// that resolves to a catalog row keys that row; a custom-only entry keys
    /// itself under a negative id. Free when the user has no customs.
    static func personalSearchKeys(for customs: [CustomSubstanceEntry]) -> PersonalSearchKeys {
        guard !customs.isEmpty else { return .empty }
        let store = SubstanceStore.shared
        var keys = PersonalSearchKeys()
        for (offset, entry) in customs.enumerated() {
            let id: Int64
            if let row = store.timelineRow(entry.name), let catalogID = store.nameIndex[row.name.lowercased()] {
                id = catalogID
            } else {
                id = -Int64(offset + 1)
                var substance = entry.asSubstance
                substance.customUnitAliases = CustomUnitStore.current.aliases(forSubstanceNamed: substance.name)
                keys.substances[id] = substance
            }
            for name in [entry.name, entry.displayName ?? ""] {
                let key = SubstanceStore.searchKey(name)
                if !key.isEmpty, keys.names[key] == nil { keys.names[key] = id }
            }
        }
        return keys
    }

    /// The one place search results meet the personal overlay.
    ///
    /// Two things the raw store search cannot do, and every surface needs both:
    ///
    /// 1. **Carry the personal name.** A row for a relabeled substance was
    ///    titled with the catalog name, so the Library list and Search showed
    ///    "Mephedrone" while the detail screen showed "4-MMC".
    /// 2. **List a spelling only the batch projection keys.** The ranked search
    ///    reads the search indexes, which leave out some names the batch
    ///    projection resolves; an exact one is put first here.
    ///
    /// The personal names themselves are ranked by the store search
    /// (``personalSearchKeys(for:)``), so "joi" finds the THC relabeled "joint"
    /// and "tinct" finds a custom tincture.
    static func overlaySearch(_ matches: [SubstanceMatch], query: String, medicalOnly: Bool = false) -> [SubstanceMatch] {
        let customs = CustomSubstanceStore.current
        let units = CustomUnitStore.current
        var out = matches.map { match in
            let overridden = customs.first(whereName: match.substance.name)
                .map { match.substance.applyingOverride(from: $0) } ?? match.substance
            let withUnits = attachingCustomUnits(to: overridden, from: units)
            return SubstanceMatch(
                substance: withUnits,
                matchedAlias: match.matchedAlias,
                aliasSpelledOut: match.aliasSpelledOut,
            )
        }
        // Only worth the lookup when the store found nothing under the query: a
        // hit means the search indexes already answered. A dict hit over the batch
        // projection, never ``lookup(_:)`` on the query, which runs on the main
        // actor every keystroke and for any key the projection lacks (every
        // localized title, "ketamina" in an English app) falls back to the
        // ~21-statement per-field resolve the ranked search already holds.
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, !out.contains(where: { $0.substance.displayTitle.localizedCaseInsensitiveContains(trimmed) }),
           let row = SubstanceStore.shared.timelineRow(trimmed),
           let exact = overlayCustom(library: row, query: trimmed),
           !medicalOnly || exact.isVisibleInMedicalSearch || customs.first(whereName: exact.name) != nil,
           !out.contains(where: { $0.substance.name == exact.name }) {
            out.insert(SubstanceMatch(substance: exact, matchedAlias: nil), at: 0)
        }
        return out
    }

    /// ``search(_:limit:mode:)``, keeping the alias each hit matched so the
    /// caller can title a row with the name the user typed ("Concerta") rather
    /// than the one the catalog resolved to ("Methylphenidate").
    static func searchMatches(_ query: String, limit: Int = 50, mode: LibraryMode? = nil) -> [SubstanceMatch] {
        let medicalOnly = (mode ?? UserProfileStore.shared.libraryMode) == .medical
        let personal = personalSearchKeys(for: CustomSubstanceStore.current.all)
        return overlaySearch(
            SubstanceStore.shared.searchMatches(query, limit: limit, personal: personal, medicalOnly: medicalOnly),
            query: query,
            medicalOnly: medicalOnly,
        )
    }

    /// Off-main ranked search for the interactive search field: ranks and resolves
    /// on a background task so typing never stalls the keyboard, keeping the
    /// matched alias on each hit.
    static func searchMatchesAsync(_ query: String, limit: Int = 50, mode: LibraryMode? = nil) async -> [SubstanceMatch] {
        // Warm before the keys are built: a custom keys its catalog row through
        // the batch projection.
        await SubstanceStore.shared.ensureAllLoaded()
        let medicalOnly = (mode ?? UserProfileStore.shared.libraryMode) == .medical
        let personal = personalSearchKeys(for: CustomSubstanceStore.current.all)
        return await overlaySearch(
            SubstanceStore.shared.searchMatchesAsync(query, limit: limit, personal: personal, medicalOnly: medicalOnly),
            query: query,
            medicalOnly: medicalOnly,
        )
    }

    /// Resolve the user-defined entry that should overlay (or replace) the
    /// library result, then apply it. Looks up the custom by the library's
    /// canonical name first — the canonical match is what the user is most
    /// likely to recognize as "their" substance — and falls back to the raw
    /// query so a custom-only entry (no library row at all) still resolves.
    private static func overlayCustom(library: Substance?, query: String) -> Substance? {
        guard var result = resolveCustomOverride(library: library, query: query) else { return nil }
        // Fold the user's own units ("1 capsule = 30 mg") onto whichever record
        // resolved — every substance passes through here, so this is the one place
        // custom units reach the unit picker and the log-time unit→mass conversion.
        result.customUnitAliases = CustomUnitStore.current.aliases(forSubstanceNamed: result.name)
        return result
    }

    private static func resolveCustomOverride(library: Substance?, query: String) -> Substance? {
        let customs = CustomSubstanceStore.current

        if let library {
            let custom = customs.first(whereName: library.name)
            return custom.map { library.applyingOverride(from: $0) } ?? library
        }

        // No library row matched the query. Try a custom by its canonical name,
        // then by its personal display name — so a relabeled substance is
        // resolvable by the name the user gave it ("joint" → the THC override).
        guard let custom = customs.first(whereName: query) ?? customs.first(whereDisplayName: query) else {
            return nil
        }
        // A personal override of a library substance still has that substance's
        // canonical name; re-resolve and overlay so dose/duration come through.
        if let underlying = SubstanceStore.shared.lookupByNameOrAlias(custom.name) {
            return underlying.applyingOverride(from: custom)
        }
        return custom.asSubstance
    }
}
