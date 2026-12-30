import Foundation
import GRDB
import os

/// The name, alias, form and family maps ``SubstanceStore`` resolves a logged string through,
/// read once from the bundled database when the store opens.
struct SubstanceIdentityIndex {
    /// All substance canonical names (lowercased) → row id. Built once at
    /// startup so `lookup` / `lookupByNameOrAlias` / `search` don't pay the
    /// full SQL scan tax.
    let nameIndex: [String: Int64]
    /// Normalized alias → the one substance it resolves to. A key several
    /// substances claim ("k": Ketamine and Clonazepam) maps to the claimant the
    /// build chose (`aliases.owns_key`, set by `resolve_alias_owners()`): a
    /// curated popular alias, then data over a stub, then popularity.
    let aliasIndex: [String: Int64]
    /// Row ids the build flagged `is_stub` — no dose, duration, protocol,
    /// half-life or binding data from any source. They stay in the library (their
    /// identifiers and aliases are still worth having) but lose name-resolution
    /// ties to a substance that actually carries data. A tie-break signal about
    /// this catalog, not a verdict on the molecule — the "Limited data" label has
    /// its own gate in `CompoundDisplayClass.mayReportLimitedData`.
    let stubIDs: Set<Int64>
    /// Normalized alias → the alias in its display casing ("concerta" → "Concerta").
    /// `alias_normalized` is the *pipeline's* normalization — Greek-cap folding and
    /// all — which `lowercased()` does not reproduce, so a search hit recovers its
    /// display form through this map rather than by re-deriving it. Read by
    /// ``rankedSearch`` to title a row with the name the user actually typed.
    let aliasDisplayIndex: [String: String]
    /// Normalized alias → isomer code, for the facet-annotated aliases only
    /// ("focalin" → "D", "esketamine" → "S"). Lets a logged brand/enantiomer
    /// string recover its form during the PSID backfill. Built from `aliases.isomer`.
    let aliasIsomerIndex: [String: String]
    /// Normalized alias → release-form code ("concerta"/"adderall xr" → "XR",
    /// "vivitrol" → "DEP"). The release sibling of ``aliasIsomerIndex``, built from
    /// `aliases.release_form`; an alias can carry both ("focalin xr" → D + XR).
    ///
    /// Identity/label only: no source carries a distinct extended-release dose or
    /// duration, so this recovers *which form a logged string named* — it never
    /// selects a dose ladder, and there is deliberately no release picker.
    let aliasReleaseFormIndex: [String: String]
    /// Normalized alias → injectable-ester label ("estradiol valerate" →
    /// "Valerate"), from `aliases.salt_form`. The salt/ester sibling of
    /// ``aliasReleaseFormIndex``: lets a search for "Estradiol Valerate" stage the
    /// dose with the ester pre-set on `saltForm`. Populated only for esters (mineral
    /// salts normalize onto the base and can't be tagged).
    let aliasSaltFormIndex: [String: String]
    /// Composed form titles from `substance_forms` — "Methylphenidate",
    /// "Methylphenidate XR", "Dexmethylphenidate XR" (the cross-axis Focalin XR
    /// form), "Naltrexone Depot". The build composes these once, so the app never
    /// re-implements title assembly (or duplicates the curated `titleSuffix`
    /// vocabulary) and can't drift from the DB.
    ///
    /// Keyed by **row id**, not uid: fold-family siblings that are co-familied but
    /// unfolded (Etiracetam/Levetiracetam) share a uid while having different
    /// titles, so a uid key would collide. Salt is excluded from the key — the
    /// index covers only `salt='0'` rows, which is exhaustive for name resolution
    /// since salt is deliberately never alias-annotated (see `aliases.salt_form`).
    let formTitleIndex: [SubstanceStore.FormKey: String]
    /// Row id → the stereo facet of that row's default form. `"0"` for nearly
    /// every substance; an enantiomer the build keeps as its own row carries its
    /// own (Levetiracetam `"S"`), so a dose that names no isomer still lands on it.
    let defaultStereoIndex: [Int64: String]
    /// Test/diagnostic view over the FAMILY → ids index.
    let uidIndex: [String: [Int64]]
    /// Reverse of the PSID FAMILY → row ids index — row id → its FAMILY, for the
    /// O(1) name→uid path.
    let idToUIDIndex: [Int64: String]
    /// Every canonical name, sorted case-insensitively.
    let allNames: [String]
    /// `source.slug` → `source.display_name`.
    let sourceDisplayNames: [String: String]

    /// The index of a store that has read nothing.
    init() {
        nameIndex = [:]
        aliasIndex = [:]
        stubIDs = []
        aliasDisplayIndex = [:]
        aliasIsomerIndex = [:]
        aliasReleaseFormIndex = [:]
        aliasSaltFormIndex = [:]
        formTitleIndex = [:]
        defaultStereoIndex = [:]
        uidIndex = [:]
        idToUIDIndex = [:]
        allNames = []
        sourceDisplayNames = [:]
    }

    /// Reads the identity tables from `db`; `nil`, logged, when the read fails.
    init?(db: DatabaseQueue) {
        let rows: Rows
        do {
            rows = try db.read { db in try Rows(db) }
        } catch {
            Logger.substanceStore.error("Failed to build indexes: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        stubIDs = rows.stubs
        allNames = rows.names.map(\.0)
        // `uniquingKeysWith` (not `uniqueKeysWithValues:`) so a duplicate
        // lowercased canonical name (`MDMA`/`mdma` from an imported DB, or an
        // unmerged custom) collapses to the first row instead of *trapping* at
        // launch — a trap here is an uncatchable cold-start crash.
        nameIndex = Dictionary(rows.names.map { ($0.2, $0.1) }, uniquingKeysWith: { first, _ in first })
        let collapsed = rows.names.count - nameIndex.count
        if collapsed != 0 {
            Logger.substanceStore.warning("buildIndexes: collapsed \(collapsed) duplicate lowercased canonical name(s) in nameIndex")
        }
        var ax: [String: Int64] = [:]
        for (alias, sid) in rows.aliases where ax[alias] == nil {
            ax[alias] = sid
        }
        aliasIndex = ax
        // First-wins, matching `aliasIndex`: two aliases normalizing to the same
        // key ("Biphentin"/"biphentin") resolve to one substance, so they must
        // resolve to one display form too.
        var adx: [String: String] = [:]
        for (normalized, display) in rows.aliasDisplay where adx[normalized] == nil {
            adx[normalized] = display
        }
        aliasDisplayIndex = adx
        // First-wins per facet; every row read here belongs to the key's one owner.
        var aix: [String: String] = [:]
        var arx: [String: String] = [:]
        var asx: [String: String] = [:]
        for (alias, iso, release, salt) in rows.aliasFacets {
            if let iso, aix[alias] == nil { aix[alias] = iso }
            if let release, arx[alias] == nil { arx[alias] = release }
            if let salt, asx[alias] == nil { asx[alias] = salt }
        }
        aliasIsomerIndex = aix
        aliasReleaseFormIndex = arx
        aliasSaltFormIndex = asx
        // `substance_forms`' PK already makes these unique; uniquing defensively
        // rather than trapping at launch, matching `nameIndex` above.
        formTitleIndex = Dictionary(rows.formTitles, uniquingKeysWith: { first, _ in first })
        defaultStereoIndex = Dictionary(rows.defaultStereos, uniquingKeysWith: { first, _ in first })
        // PSID FAMILY → its member row ids. One-to-many for co-familied-but-
        // unfolded rows (Etiracetam/Levetiracetam), else one row per uid.
        var ux: [String: [Int64]] = [:]
        var idux: [Int64: String] = [:]
        for (sid, uid) in rows.uids {
            ux[uid, default: []].append(sid)
            idux[sid] = uid
        }
        uidIndex = ux
        idToUIDIndex = idux
        sourceDisplayNames = Dictionary(rows.displayNames, uniquingKeysWith: { first, _ in first })
    }

    /// The rows the index is built from, read in one transaction.
    private struct Rows {
        let names: [(String, Int64, String)]
        let aliases: [(String, Int64)]
        let aliasDisplay: [(String, String)]
        let aliasFacets: [(String, String?, String?, String?)]
        let displayNames: [(String, String)]
        let uids: [(Int64, String)]
        let formTitles: [(SubstanceStore.FormKey, String)]
        let defaultStereos: [(Int64, String)]
        let stubs: Set<Int64>

        init(_ db: Database) throws {
            let nameRows = try Row.fetchAll(db, sql: "SELECT id, canonical_name, substance_uid, is_stub FROM substances ORDER BY canonical_name COLLATE NOCASE")
            names = nameRows.map { ($0["canonical_name"] as String, $0["id"] as Int64, ($0["canonical_name"] as String).lowercased()) }
            // Rows the build flagged as carrying no dose data at all. Kept
            // so their identifiers/aliases stay reachable, but demoted in
            // name resolution (see `substanceID(forNameOrAlias:)`).
            stubs = Set(nameRows.compactMap { row -> Int64? in
                (row["is_stub"] as Int64? ?? 0) != 0 ? row["id"] as Int64 : nil
            })
            uids = nameRows.compactMap { row -> (Int64, String)? in
                guard let uid = row["substance_uid"] as String? else { return nil }
                return (row["id"] as Int64, uid)
            }
            // Only the rows whose substance a key resolves to: a contested key's other
            // claimants keep their rows for display and search, never for resolution.
            let aliasRows = try Row.fetchAll(db, sql: "SELECT substance_id, alias, alias_normalized, isomer, release_form, salt_form FROM aliases WHERE owns_key = 1")
            // Localized titles (Ketamina, 氯胺酮) are searchable in every app language, so
            // they join the search keys — after the aliases, so first-wins leaves every
            // existing alias with its owner. They are kept out of the `aliases` table,
            // which is what the header lists under the title. A DB built before
            // `localized_names` existed fails this query and adds nothing.
            let localizedRows = (try? Row.fetchAll(db, sql: "SELECT substance_id, name, name_normalized FROM localized_names")) ?? []
            let japaneseNames = names.compactMap { row -> (key: String, name: String, id: Int64)? in
                guard let japanese = JapaneseSubstanceNames.names[row.2] else { return nil }
                return (SubstanceStore.searchKey(japanese), japanese, row.1)
            }
            aliases = aliasRows.map { ($0["alias_normalized"] as String, $0["substance_id"] as Int64) }
                + localizedRows.map { ($0["name_normalized"] as String, $0["substance_id"] as Int64) }
                + japaneseNames.map { ($0.key, $0.id) }
            aliasDisplay = aliasRows.map { ($0["alias_normalized"] as String, $0["alias"] as String) }
                + localizedRows.map { ($0["name_normalized"] as String, $0["name"] as String) }
                + japaneseNames.map { ($0.key, $0.name) }
            // Only the facet-bearing rows — the vast majority of aliases name
            // the plain/unspecified form and would just bloat both indexes.
            aliasFacets = aliasRows.compactMap { row -> (String, String?, String?, String?)? in
                let iso = row["isomer"] as String?
                let release = row["release_form"] as String?
                let salt = row["salt_form"] as String?
                guard iso != nil || release != nil || salt != nil else { return nil }
                return (row["alias_normalized"] as String, iso, release, salt)
            }
            let sourceRows = try Row.fetchAll(db, sql: "SELECT slug, display_name FROM sources")
            displayNames = sourceRows.map { ($0["slug"] as String, $0["display_name"] as String) }
            let formRows = try Row.fetchAll(db, sql: "SELECT substance_id, stereo, release, display_name, is_default FROM substance_forms WHERE salt = '0'")
            defaultStereos = formRows.compactMap { row -> (Int64, String)? in
                (row["is_default"] as Int) == 1 ? (row["substance_id"] as Int64, row["stereo"] as String) : nil
            }
            formTitles = formRows.map { row in
                (
                    SubstanceStore.FormKey(
                        substanceID: row["substance_id"] as Int64,
                        stereo: row["stereo"] as String,
                        release: row["release"] as String,
                    ),
                    row["display_name"] as String,
                )
            }
        }
    }
}
