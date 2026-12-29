import Foundation
import GRDB

/// Every substance in its lightweight batch form, read with ~12 SQL queries instead of ~21k
/// (12 per-substance × 1785). Each query picks the highest-priority source per (substance, field)
/// with `ROW_NUMBER() OVER (PARTITION BY …)`, and the rows are grouped in memory.
///
/// Built from the enabled-source order alone, so the whole read runs off the main actor (the
/// launch prewarm). Mechanism, subjective effects and tolerance are left out: they pull in
/// 20-row binding lists and are resolved per substance when a detail page opens.
nonisolated struct CatalogBatchRead {
    private let order: [String]
    private let priorityCaseSQL: String
    private let enabledSourceListSQL: String

    /// The SQL fragments are built once here, so the read closure captures plain strings.
    init(order: [String]) {
        self.order = order
        priorityCaseSQL = SubstanceReadModel.priorityCaseSQL(order)
        enabledSourceListSQL = SubstanceReadModel.enabledSourceListSQL(order)
    }

    /// Reads and assembles the catalog, in canonical-name order.
    func substances(_ db: Database) throws -> [Substance] {
        let shells = try Shells(db)
        let aliasesByID = try aliases(db)
        let editorial = try EditorialColumns(db)
        let curatedBrandsByID = try SubstanceReadModel.curatedBrands(db)
        let categoryByID = try categories(db)
        let extraCategoriesByID = try extraCategories(db)
        let tagsByID = try tags(db)
        // Routes (dose / duration / protocol / duration-of-action) —
        // resolved set-based through the single shared resolver. One
        // windowed query per table over the full id set; per-salt
        // ladders fold into `SubstanceRoute.saltForms`, and duration-/
        // protocol-/DOA-only routes are surfaced too.
        let routesByID = try SubstanceReadModel.resolveRoutes(db: db, substanceIDs: Set(shells.ids), order: order)
        let halfLifeByID = try halfLives(db)
        let effectsByID = try effects(db)
        let sourcesByID = try citedSources(db)

        return shells.ids.compactMap { sid in
            guard let name = shells.names[sid] else { return nil }
            let aliases = aliasesByID[sid] ?? []
            let tags = tagsByID[sid] ?? []
            var routes = routesByID[sid] ?? []
            // Sort by RouteOfAdministration.allCases order so the
            // default route is the most-common ROA (oral first,
            // then sublingual / insufflation / inhalation /
            // intravenous / etc.). Without this the dict iteration
            // is undefined and substances like Diazepam would
            // default to IV instead of oral.
            routes.sort { SubstanceReadModel.routeRank($0.route) < SubstanceReadModel.routeRank($1.route) }
            let defaultRoute = SubstanceReadModel.defaultRoute(curated: editorial.curatedDefaultRoute[sid], routes: routes, tags: tags)
            return Substance(
                name: name, displayName: shells.displayName[sid], aliases: aliases,
                category: categoryByID[sid] ?? .other,
                extraBrowseCategories: extraCategoriesByID[sid] ?? [],
                defaultRoute: defaultRoute, routes: routes,
                effects: effectsByID[sid] ?? [],
                subjectiveEffects: [],
                toleranceInfo: nil,
                halfLifeMinutes: halfLifeByID[sid]?.representative,
                halfLifeRangeMinutes: halfLifeByID[sid]?.rangeMinutes,
                sources: sourcesByID[sid] ?? [],
                mechanismOfAction: nil,
                tags: tags,
                displayClass: shells.displayClass[sid] ?? .recreational,
                regulatoryStatus: shells.regulatory[sid],
                durationImplausible: shells.durationImplausible[sid] ?? false,
                substanceUID: shells.substanceUID[sid],
                cas: shells.cas[sid],
                inchikey: shells.inchikey[sid],
                formula: shells.formula[sid],
                pubchemCID: shells.pubchemCID[sid],
                popularity: shells.popularity[sid] ?? 0,
                isStub: shells.isStub[sid] ?? false,
                molarMass: shells.molarMass[sid],
                smiles: shells.smiles[sid],
                iupacName: shells.iupacName[sid],
                popularAliases: editorial.popularAliases[sid] ?? [],
                curatedBrands: curatedBrandsByID[sid] ?? [],
                isApprovedMedicine: editorial.isApprovedMedicine[sid] ?? false,
                medicalCategory: editorial.medicalCategory[sid],
                atcPrimary: editorial.atcPrimary[sid],
                whoEssential: editorial.whoEssential[sid] ?? false,
            )
        }
    }

    /// The `substances` row of every substance: identity, display policy and chemistry.
    private nonisolated struct Shells {
        private(set) var ids: [Int64] = []
        private(set) var names: [Int64: String] = [:]
        /// Display-name overrides — browse rows show this as the title when set.
        private(set) var displayName: [Int64: String] = [:]
        /// Curated popularity scores — drives the category-browse sort.
        private(set) var popularity: [Int64: Double] = [:]
        /// Display-policy fields — loaded in the cheap batch path because
        /// every browse row needs the class for filtering + dose gating.
        private(set) var displayClass: [Int64: CompoundDisplayClass] = [:]
        private(set) var regulatory: [Int64: String] = [:]
        private(set) var durationImplausible: [Int64: Bool] = [:]
        private(set) var isStub: [Int64: Bool] = [:]
        private(set) var substanceUID: [Int64: String] = [:]
        /// Chemical identity — see the SELECT below.
        private(set) var cas: [Int64: String] = [:]
        private(set) var inchikey: [Int64: String] = [:]
        private(set) var formula: [Int64: String] = [:]
        private(set) var pubchemCID: [Int64: Int] = [:]
        private(set) var molarMass: [Int64: Double] = [:]
        private(set) var smiles: [Int64: String] = [:]
        private(set) var iupacName: [Int64: String] = [:]

        init(_ db: Database) throws {
            let allRows = try Row.fetchAll(
                db,
                sql: """
                SELECT id, canonical_name, display_name, display_class, regulatory_status,
                       duration_implausible, popularity, is_stub, substance_uid,
                       -- Chemical identity travels with the shell. Without it a screen served
                       -- from this prewarm has no formula, mass, CAS, SMILES or InChIKey, and
                       -- the Chemistry card renders an empty grid.
                       cas, inchikey, formula, pubchem_cid, molecular_weight, smiles, iupac_name
                  FROM substances ORDER BY canonical_name COLLATE NOCASE
                """,
            )
            ids = allRows.map { $0["id"] }
            names = Dictionary(
                uniqueKeysWithValues: allRows.map { ($0["id"], $0["canonical_name"] as String) },
            )
            for row in allRows {
                let sid: Int64 = row["id"]
                if let raw: String = row["display_class"], let cls = CompoundDisplayClass(rawValue: raw) {
                    displayClass[sid] = cls
                }
                if let reg: String = row["regulatory_status"] { regulatory[sid] = reg }
                durationImplausible[sid] = (row["duration_implausible"] as Int64? ?? 0) != 0
                if let dn: String = row["display_name"] { displayName[sid] = dn }
                popularity[sid] = row["popularity"] as Double? ?? 0
                isStub[sid] = (row["is_stub"] as Int64? ?? 0) != 0
                if let uid: String = row["substance_uid"] { substanceUID[sid] = uid }
                if let v: String = row["cas"] { cas[sid] = v }
                if let v: String = row["inchikey"] { inchikey[sid] = v }
                if let v: String = row["formula"] { formula[sid] = v }
                if let v = row["pubchem_cid"] as Int64? { pubchemCID[sid] = Int(v) }
                if let v = row["molecular_weight"] as Double? { molarMass[sid] = v }
                if let v: String = row["smiles"] { smiles[sid] = v }
                if let v: String = row["iupac_name"] { iupacName[sid] = v }
            }
        }
    }

    /// The curated editorial columns of `substances`, each probed per DB: a fixture database may
    /// predate any of them.
    private nonisolated struct EditorialColumns {
        /// Curated popular aliases — the only aliases a row's secondary line may show
        /// (`Substance.secondaryLine`), and search results are served from this batch.
        private(set) var popularAliases: [Int64: [String]] = [:]
        private(set) var curatedDefaultRoute: [Int64: String] = [:]
        private(set) var isApprovedMedicine: [Int64: Bool] = [:]
        private(set) var medicalCategory: [Int64: String] = [:]
        private(set) var atcPrimary: [Int64: String] = [:]
        private(set) var whoEssential: [Int64: Bool] = [:]

        init(_ db: Database) throws {
            let substanceColumns = try Row.fetchAll(db, sql: "PRAGMA table_info(substances)")
                .compactMap { $0["name"] as String? }
            if substanceColumns.contains("popular_aliases") {
                for row in try Row.fetchAll(
                    db, sql: "SELECT id, popular_aliases FROM substances WHERE popular_aliases IS NOT NULL",
                ) {
                    guard let raw: String = row["popular_aliases"],
                          let list = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)),
                          !list.isEmpty else { continue }
                    popularAliases[row["id"]] = list
                }
            }
            if substanceColumns.contains("default_route") {
                for row in try Row.fetchAll(db, sql: "SELECT id, default_route FROM substances WHERE default_route IS NOT NULL") {
                    curatedDefaultRoute[row["id"]] = row["default_route"]
                }
            }
            if substanceColumns.contains("is_approved_medicine") {
                for row in try Row.fetchAll(db, sql: "SELECT id FROM substances WHERE is_approved_medicine = 1") {
                    isApprovedMedicine[row["id"]] = true
                }
            }
            if substanceColumns.contains("medical_category") {
                for row in try Row.fetchAll(db, sql: "SELECT id, medical_category FROM substances WHERE medical_category IS NOT NULL") {
                    medicalCategory[row["id"]] = row["medical_category"]
                }
            }
            if substanceColumns.contains("atc_primary") {
                for row in try Row.fetchAll(db, sql: "SELECT id, atc_primary FROM substances WHERE atc_primary IS NOT NULL") {
                    atcPrimary[row["id"]] = row["atc_primary"]
                }
            }
            if substanceColumns.contains("who_essential") {
                for row in try Row.fetchAll(db, sql: "SELECT id FROM substances WHERE who_essential = 1") {
                    whoEssential[row["id"]] = true
                }
            }
        }
    }

    /// Aliases — union across sources.
    private func aliases(_ db: Database) throws -> [Int64: [String]] {
        var aliasesByID: [Int64: [String]] = [:]
        for row in try Row.fetchAll(
            db,
            sql:
            // Brand names first (D.1.7), curated flagships (brand_rank 0,
            // e.g. Ritalin) ahead of auto-derived form brands (rank 1, e.g.
            // Concerta), then everything else alphabetical — so the "Also
            // known as" subtitle leads with the names people know, not the
            // alphabetically-first synonym. Findability is unaffected
            // (search uses the normalized index).
            "SELECT substance_id, alias FROM aliases ORDER BY COALESCE(brand_rank, 9), alias",
        ) {
            let sid: Int64 = row["substance_id"]
            aliasesByID[sid, default: []].append(row["alias"])
        }
        return aliasesByID
    }

    /// Category — priority-resolved, with the non-informative "Other"
    /// sunk below any specific category (mirrors `resolvedCategory`).
    private func categories(_ db: Database) throws -> [Int64: SubstanceCategory] {
        let categoryRows = try Row.fetchAll(db, sql: """
            SELECT substance_id, category FROM (
                SELECT c.substance_id, c.category,
                       ROW_NUMBER() OVER (PARTITION BY c.substance_id
                                          ORDER BY (c.category = 'Other'
                                                    AND src.slug != 'piru-curated') ASC,
                                                   \(priorityCaseSQL) ASC) AS rn
                  FROM categories c
                  JOIN sources src ON src.id = c.source_id
                 WHERE src.slug IN (\(enabledSourceListSQL))
            ) WHERE rn = 1
        """)
        var categoryByID: [Int64: SubstanceCategory] = [:]
        for row in categoryRows {
            let raw: String = row["category"]
            let cat = SubstanceCategory(rawValue: raw) ?? SubstanceCategory.from(tripSitCategory: raw)
            categoryByID[row["substance_id"]] = cat
        }
        return categoryByID
    }

    /// Additional browse homes (curated multi-class compounds).
    private func extraCategories(_ db: Database) throws -> [Int64: [SubstanceCategory]] {
        var extraCategoriesByID: [Int64: [SubstanceCategory]] = [:]
        for row in try Row.fetchAll(
            db, sql: "SELECT substance_id, category FROM browse_extra_categories",
        ) {
            let raw: String = row["category"]
            guard let cat = SubstanceCategory(rawValue: raw) else { continue }
            extraCategoriesByID[row["substance_id"], default: []].append(cat)
        }
        return extraCategoriesByID
    }

    /// Tags — union across enabled sources, excluding engine-consumed hidden tags.
    private func tags(_ db: Database) throws -> [Int64: [String]] {
        var tagsByID: [Int64: [String]] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT DISTINCT t.substance_id, t.tag
              FROM tags t
              JOIN sources src ON src.id = t.source_id
             WHERE src.slug IN (\(enabledSourceListSQL))
               AND t.hidden = 0
             ORDER BY t.tag
        """) {
            tagsByID[row["substance_id"], default: []].append(row["tag"])
        }
        return tagsByID
    }

    /// Half-life — priority-resolved.
    private func halfLives(_ db: Database) throws -> [Int64: HalfLife] {
        var halfLifeByID: [Int64: HalfLife] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT substance_id, half_life_minutes,
                   half_life_min_minutes, half_life_max_minutes FROM (
                SELECT h.substance_id, h.half_life_minutes,
                       h.half_life_min_minutes, h.half_life_max_minutes,
                       ROW_NUMBER() OVER (PARTITION BY h.substance_id
                                          ORDER BY \(priorityCaseSQL) ASC) AS rn
                  FROM half_lives h
                  JOIN sources src ON src.id = h.source_id
                 WHERE src.slug IN (\(enabledSourceListSQL))
            ) WHERE rn = 1
        """) {
            halfLifeByID[row["substance_id"]] = HalfLife(
                minutes: row["half_life_minutes"],
                lower: row["half_life_min_minutes"],
                upper: row["half_life_max_minutes"],
            )
        }
        return halfLifeByID
    }

    /// Effects — union, localized via the controlled vocabulary so a
    /// zh user sees translated labels even on English-only-source
    /// substances. DISTINCT on the resolved label folds orthography
    /// variants that share a vocab_id into one entry.
    private func effects(_ db: Database) throws -> [Int64: [String]] {
        var effectsByID: [Int64: [String]] = [:]
        let effectLabelSQL = SubstanceReadModel.localizedEffectLabelSQL(SubstanceReadModel.contentLanguage)
        for row in try Row.fetchAll(db, sql: """
            SELECT DISTINCT e.substance_id, \(effectLabelSQL) AS text
              FROM effects e
              JOIN sources src ON src.id = e.source_id
             WHERE src.slug IN (\(enabledSourceListSQL))
             ORDER BY text
        """) {
            effectsByID[row["substance_id"], default: []].append(row["text"])
        }
        return effectsByID
    }

    /// Cited sources — distinct slugs touching any per-substance row.
    private func citedSources(_ db: Database) throws -> [Int64: [String]] {
        var sourcesByID: [Int64: [String]] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT DISTINCT uses.substance_id, src.slug FROM (
                SELECT substance_id, source_id FROM categories
                UNION SELECT substance_id, source_id FROM dose_ranges
                UNION SELECT substance_id, source_id FROM durations
                UNION SELECT substance_id, source_id FROM half_lives
                UNION SELECT substance_id, source_id FROM mechanisms_summary
                UNION SELECT substance_id, source_id FROM bindings
            ) uses
            JOIN sources src ON src.id = uses.source_id
            WHERE src.slug IN (\(enabledSourceListSQL))
            ORDER BY src.slug
        """) {
            sourcesByID[row["substance_id"], default: []].append(row["slug"])
        }
        return sourcesByID
    }
}
