import Foundation
import SwiftData

/// What to call a logged dose.
///
/// The one place the title precedence lives.
/// Every in-app surface that renders a dose's name resolves here, so the
/// journal, session detail, entry detail, the Live Activity, and the PDF all
/// answer the same question the same way.
///
/// ```
/// 1. User relabel        — explicit standing intent, always wins
/// 2. Product name        — the user's word at capture ("Concerta", "Vyvanse")
/// 3. Composed form title — the catalog's, for the form the dose recorded
/// 4. displayNameSnapshot — locale-stable anchor, for catalog misses
/// 5. Raw substance       — never dropped
/// ```
///
/// **Not for identity-poor surfaces.** The widgets can't reach the catalog, so
/// they read ``DoseEntry/displayNameSnapshot`` directly instead of resolving
/// here — see `RecentDoseWidget`. In-app the snapshot is a *fallback*, never the
/// source: it is deliberately canonical, region-unresolved, and un-relabeled, so
/// rendering it directly would show "Acetaminophen" to a Paracetamol region and
/// drop the user's relabel.
enum DoseTitle {
    /// The dose's title, resolved live.
    ///
    /// Resolves through ``SubstanceLibrary/lookup(_:)`` — a dict hit over
    /// the warm batch cache — never `lookupByNameOrAlias`, which is ~21 SQL per
    /// substance on a cold cache. Cheap enough for a memoized derive layer;
    /// **not** cheap enough for a row `body`. Call it from `JournalModel.derived`
    /// or a `DayEntryCore` builder, not from a view.
    @MainActor
    static func resolve(for entry: DoseEntry) -> String {
        resolve(
            substance: entry.substance, productName: entry.productName,
            namesForm: entry.namesAForm, isomer: entry.isomer, releaseForm: entry.releaseForm,
            saltForm: entry.saltForm, snapshot: entry.displayNameSnapshot,
        )
    }

    /// The same title from a dose's plain fields, for a dose that is not a
    /// ``DoseEntry`` — a quick-log card, say.
    ///
    /// - Parameters:
    ///   - name: The name or alias the dose was logged under.
    ///   - namesForm: Whether the dose records a form distinct from the default
    ///     (``DoseEntry/namesAForm``); only then does the title compose.
    ///   - esterParentUID: The parent UID the ester check runs against, when the
    ///     caller holds a better one than the catalog lookup's.
    @MainActor
    static func resolve(
        substance name: String,
        productName: String?,
        namesForm: Bool,
        isomer: String?,
        releaseForm: String?,
        saltForm: String?,
        snapshot: String? = nil,
        esterParentUID: String? = nil,
    ) -> String {
        let substance = SubstanceLibrary.lookup(name)
        // Resolve to the canonical name *first*, then ask about a relabel. The
        // relabel table is canonical-name-keyed while the catalog resolves names
        // or aliases, so looking up the raw string would miss the relabel on any
        // dose logged under an alias.
        let canonical = substance?.name ?? name

        // 1. A relabel is a standing "always call this X" and outranks everything,
        //    including regionalization. `displayTitle` resolves the regional
        //    variant ahead of the relabel the overlay injects into `displayName`,
        //    so the order is enforced here, for dose titles only; the library and
        //    inventory keep `displayTitle`'s order.
        if let relabel = CustomSubstanceStore.shared.relabel(forCanonicalName: canonical) {
            return relabel
        }

        // 2. The user's own word. Outranked only by a relabel, because "this dose
        //    was Concerta" is a weaker claim than "always call this X". An
        //    extended-release product taken crushed says so, since it draws the
        //    immediate-release curve rather than the product's own.
        if let product = productName?.trimmingCharacters(in: .whitespaces), !product.isEmpty {
            return productTitle(product, releaseForm: releaseForm)
        }

        // 3. The catalog's title for the form this dose recorded — "Esketamine"
        //    for a picked isomer, "Methylphenidate XR" for a recovered brand.
        //    Safe to render only because an unmodeled form draws no
        //    contradicting curve.
        let base: String = if namesForm, let composed = SubstanceLibrary.formTitle(
            for: canonical, isomer: isomer, release: releaseForm,
        ) {
            composed
        } else if let substance {
            // 4/5. No facets: the catalog's plain (regionalized) title, else the
            //      snapshot for a substance the catalog no longer knows, else the
            //      string the dose was logged under — which is never dropped.
            substance.displayTitle
        } else if let snapshot = snapshot?.trimmingCharacters(in: .whitespaces), !snapshot.isEmpty {
            snapshot
        } else {
            name
        }

        // Fold an injectable ester into the name — "Estradiol Valerate". Only an
        // ester on `saltForm`, not a mineral salt (which stays a chip), and never
        // over a relabel/product name above.
        if SubstanceStore.shared.isEster(saltForm, forParentUID: esterParentUID ?? substance?.substanceUID),
           let ester = saltForm, !base.localizedCaseInsensitiveContains(ester) {
            return "\(base) \(ester)"
        }
        return base
    }

    /// The complementary brand or generic subtitle for a displayed title on
    /// non-Medical surfaces (My Meds, Inventory, Quick Log). Never overrides a
    /// user relabel: when the user relabeled the substance, returns `nil` so
    /// their chosen title stands alone. When the title is generic/canonical,
    /// returns the user's regional flagship brand ("Doliprane" in FR under
    /// "Paracetamol"); when the title is a brand ("Concerta"), returns the
    /// generic title ("Methylphenidate").
    @MainActor
    static func localBrandSubtitle(
        forSubstance name: String,
        displayedTitle: String,
        region: String? = Locale.current.region?.identifier,
        language: ContentLanguage = .current,
    ) -> String? {
        let substance = SubstanceLibrary.lookup(name)
        let canonical = substance?.name ?? name
        if CustomSubstanceStore.shared.relabel(forCanonicalName: canonical) != nil {
            return nil
        }
        let displayedKey = Substance.aliasKey(displayedTitle)
        let regionalGeneric = RegionalSubstanceName.resolve(canonicalName: canonical, region: region) ?? canonical
        let localizedGeneric = LocalizedSubstanceName.resolve(
            canonicalName: canonical,
            language: LocalizedSubstanceName.language(for: language),
        )
        let genericKeys: Set<String> = Set(
            [canonical, regionalGeneric, localizedGeneric, substance?.genericDisplayTitle]
                .compactMap { $0.map(Substance.aliasKey) },
        )
        if !genericKeys.contains(displayedKey) {
            let shown = LocalizedSubstanceName.usesEnglishNames ? nil : localizedGeneric
            return shown ?? regionalGeneric
        }
        if let localBrand = LocalBrandName.resolve(
            canonicalName: canonical,
            region: region,
            language: language,
            active: true,
        ), Substance.aliasKey(localBrand) != displayedKey {
            return localBrand
        }
        return nil
    }

    /// A dose titled by its product: the product's name, which says "crushed"
    /// when an extended-release product was taken as immediate release.
    @MainActor
    static func productTitle(_ product: String, releaseForm: String?) -> String {
        if DoseEntry.isCrushedExtendedRelease(productName: product, releaseForm: releaseForm) {
            return String(localized: "\(product) · crushed", comment: "Dose title: an extended-release product taken crushed, as immediate release")
        }
        return product
    }

    /// The locale-stable identity anchor to persist on a dose —
    /// ``DoseEntry/displayNameSnapshot``.
    ///
    /// Deliberately **canonical**: never region-resolved (Acetaminophen, not
    /// Paracetamol) and never relabeled. It is what the identity-poor surfaces
    /// read (widgets, which can't reach the catalog) and what in-app rendering
    /// falls back to when the catalog no longer knows a substance. Regionalizing
    /// it would also be impossible to undo later — `RegionalSubstanceName` keys on
    /// a canonical substance name, and "Methylphenidate XR" is not one.
    ///
    /// Every write site must call this: composing the answer independently per
    /// call site risks inconsistent snapshots for the same substance — e.g. one
    /// path capturing only the isomer's name while another captures the full
    /// composed title for the same Concerta dose.
    @MainActor
    static func snapshot(canonicalName: String, isomer: String?, releaseForm: String?) -> String? {
        SubstanceLibrary.formTitle(for: canonicalName, isomer: isomer, release: releaseForm)
            ?? SubstanceLibrary.lookup(canonicalName)?.name
    }
}

extension DoseEntry {
    /// A dose of the med `item`, logged in the app: its full identity plus the
    /// ``DoseTitle/snapshot(canonicalName:isomer:releaseForm:)`` every write site
    /// records. `slotMinutes` is the reminder slot it was checked off for.
    /// Converts a med saved in a colloquial or user-defined alias unit (e.g.
    /// `"capsule"` = 30 mg) into its canonical mass unit so curves, totals,
    /// tolerance, and inventory read the real amount.
    @MainActor
    static func medication(_ item: DailyDoseItem, at timestamp: Date, slotMinutes: Int? = nil) -> DoseEntry {
        let substance = SubstanceLibrary.lookup(item.substance)
        let alias = CustomUnitStore.shared
            .mergedAliases(for: substance, named: item.substance)
            .first { $0.label.caseInsensitiveCompare(item.unit) == .orderedSame }
        let entry = DoseEntry(
            medication: item, timestamp: timestamp, slotMinutes: slotMinutes,
            displayNameSnapshot: DoseTitle.snapshot(canonicalName: item.substance, isomer: item.isomer, releaseForm: item.releaseForm),
        )
        if let alias {
            entry.amount = item.amount * alias.amountPerUnit
            entry.unit = alias.unit
        }
        return entry
    }

    /// Every dose entry produced by logging the med `item`: when `item` names a
    /// combination product (liquid solution, topical cream, or compounded
    /// tablets), expands into one component entry per ingredient with
    /// `combinationName` (and `volumeML`/`abv` for liquids) matching Quick Log,
    /// so inventory deduction, curves, and adherence stay consistent across all
    /// surfaces. Plain single-compound meds return `[medication(...)]`.
    @MainActor
    static func medicationEntries(
        _ item: DailyDoseItem,
        at timestamp: Date,
        slotMinutes: Int? = nil,
        customs: [CustomSubstanceEntry]? = nil,
    ) -> [DoseEntry] {
        let combination: CustomSubstanceEntry? = if let customs {
            CustomSubstanceStore.combination(named: item.substance, in: customs)
        } else if let live = CustomSubstanceStore.shared.combination(named: item.substance) {
            live
        } else if let ctx = item.modelContext,
                  let records = try? ctx.fetch(FetchDescriptor<CustomSubstanceRecord>()) {
            CustomSubstanceStore.combination(named: item.substance, in: records.map(\.asEntry))
        } else {
            nil
        }
        guard let combination else {
            return [medication(item, at: timestamp, slotMinutes: slotMinutes)]
        }
        let tray = DoseTrayModel()
        tray.stage(product: combination, amount: item.amount)
        let expanded = tray.staged.map { row -> DoseEntry in
            let entry = row.makeEntry(timestamp: timestamp)
            entry.isBackgroundMed = item.isBackgroundMed
            entry.medSlotMinutes = slotMinutes
            return entry
        }
        return expanded.isEmpty ? [medication(item, at: timestamp, slotMinutes: slotMinutes)] : expanded
    }

    /// Whether this dose records a form distinct from the substance's default —
    /// a picked isomer or a named release form. Drives whether a title composes
    /// (``DoseTitle``) rather than reading the plain catalog title.
    nonisolated var namesAForm: Bool {
        let namesIsomer = (isomer?.isEmpty == false) && isomer != "0"
        return namesIsomer || namesUnmodeledForm
    }
}
