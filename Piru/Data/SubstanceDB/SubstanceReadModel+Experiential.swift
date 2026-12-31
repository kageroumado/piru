import Foundation
import GRDB
import os

/// drug.community experiential reads (the intensity spectrum and the reported
/// effects) plus the offline-generated 2D molecular structure.
extension SubstanceReadModel {
    private struct RawBandEffect: Decodable {
        let name: String
        let freq: Int
    }

    /// The drug.community intensity spectrum for a substance, ordered
    /// Threshold → Overdose. Empty when the substance has no spectrum or the
    /// drug.community source is disabled. Drives the dose-intensity dial.
    func spectrumBands(substanceID: Int64) -> [SpectrumBand] {
        do {
            let decoder = JSONDecoder()
            return try db.read { db in
                let rows = try Row.fetchAll(db, sql: """
                    SELECT sl.band_index, sl.band_name, sl.description,
                           sl.top_effects_json
                      FROM spectrum_levels sl
                      JOIN sources src ON src.id = sl.source_id
                     WHERE sl.substance_id = ?
                       AND src.slug IN (\(enabledSourceListSQL))
                     ORDER BY sl.band_index
                """, arguments: [substanceID])

                let decodedByRow: [[RawBandEffect]] = rows.map { row in
                    guard let json = row["top_effects_json"] as String?,
                          let data = json.data(using: .utf8),
                          let raw = try? decoder.decode([RawBandEffect].self, from: data)
                    else { return [] }
                    return raw
                }

                let localizedNames: [String: String] = if language.isChinese {
                    try Self.chineseSpectrumEffectLabels(
                        db: db,
                        rawNames: Set(decodedByRow.flatMap { $0.map { $0.name.lowercased() } }),
                        language: language,
                    )
                } else {
                    [:]
                }

                return zip(rows, decodedByRow).map { row, rawEffects in
                    let mapped = rawEffects.map { effect in
                        let display = localizedNames[effect.name.lowercased()] ?? effect.name
                        return BandEffect(name: effect.name, displayName: display, frequency: effect.freq)
                    }
                    let topEffects = Self.mergedBandEffects(mapped)
                    return SpectrumBand(
                        bandIndex: row["band_index"],
                        bandKey: row["band_name"],
                        summary: (row["description"] as String?) ?? "",
                        topEffects: topEffects,
                    )
                }
            }
        } catch {
            Logger.substanceStore.error("spectrumBands(substanceID:) failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Resolve raw English drug.community spectrum effect names to localized Chinese
    /// labels through `reported_effects.vocab_id` and `effect_vocab_labels`.
    private static func chineseSpectrumEffectLabels(
        db: Database,
        rawNames: Set<String>,
        language: ContentLanguage,
    ) throws -> [String: String] {
        guard !rawNames.isEmpty,
              try db.tableExists("effect_vocab_labels") else { return [:] }
        let names = Array(rawNames)
        let placeholders = Array(repeating: "?", count: names.count).joined(separator: ", ")
        var labelsByLower: [String: String] = [:]

        var args: [any DatabaseValueConvertible] = [language.rawValue]
        args.append(contentsOf: names)
        let enRows = try Row.fetchAll(db, sql: """
            SELECT LOWER(en.label) AS raw_name,
                   COALESCE(
                       (SELECT lbl.label FROM effect_vocab_labels lbl
                         WHERE lbl.vocab_id = en.vocab_id AND lbl.language = ?),
                       (SELECT lbl.label FROM effect_vocab_labels lbl
                         WHERE lbl.vocab_id = en.vocab_id AND lbl.language LIKE 'zh%' LIMIT 1)
                   ) AS zh_label
              FROM effect_vocab_labels en
             WHERE en.language = 'en'
               AND LOWER(en.label) IN (\(placeholders))
        """, arguments: StatementArguments(args))
        for row in enRows {
            if let key = row["raw_name"] as String?, let label = row["zh_label"] as String?, !label.isEmpty {
                labelsByLower[key] = label
            }
        }

        if try db.tableExists("reported_effects") {
            var reArgs: [any DatabaseValueConvertible] = [language.rawValue]
            reArgs.append(contentsOf: names)
            let reRows = try Row.fetchAll(db, sql: """
                SELECT LOWER(re.name) AS raw_name,
                       COALESCE(
                           (SELECT lbl.label FROM effect_vocab_labels lbl
                             WHERE lbl.vocab_id = re.vocab_id AND lbl.language = ?),
                           (SELECT lbl.label FROM effect_vocab_labels lbl
                             WHERE lbl.vocab_id = re.vocab_id AND lbl.language LIKE 'zh%' LIMIT 1)
                       ) AS zh_label
                  FROM reported_effects re
                 WHERE re.vocab_id IS NOT NULL
                   AND LOWER(re.name) IN (\(placeholders))
            """, arguments: StatementArguments(reArgs))
            for row in reRows {
                if let key = row["raw_name"] as String?,
                   let label = row["zh_label"] as String?,
                   !label.isEmpty,
                   labelsByLower[key] == nil {
                    labelsByLower[key] = label
                }
            }
        }

        return labelsByLower
    }

    /// Collapse duplicate localized labels inside one dose band so synonymous raw
    /// phrasings (e.g. "increased energy" + "stimulation") never render twice.
    private static func mergedBandEffects(_ effects: [BandEffect]) -> [BandEffect] {
        var order: [String] = []
        var byDisplay: [String: BandEffect] = [:]
        for effect in effects {
            let key = effect.displayName.lowercased()
            if let existing = byDisplay[key] {
                byDisplay[key] = BandEffect(
                    name: existing.name,
                    displayName: existing.displayName,
                    frequency: existing.frequency + effect.frequency,
                )
            } else {
                order.append(key)
                byDisplay[key] = effect
            }
        }
        return order.compactMap { byDisplay[$0] }
            .sorted { $0.frequency != $1.frequency ? $0.frequency > $1.frequency : $0.displayName < $1.displayName }
    }

    /// The drug.community reported effects for a substance, frequency-descending.
    /// Empty when the substance has no reported effects or the source is
    /// disabled. Drives the grouped, frequency-barred effects list.
    func reportedEffects(substanceID: Int64) -> [ReportedEffect] {
        do {
            let rows = try db.read { db in
                try Row.fetchAll(db, sql: """
                    SELECT re.name, re.domain, re.report_count, re.emerges_band,
                           COALESCE(
                               (SELECT lbl.label FROM effect_vocab_labels lbl
                                 WHERE lbl.vocab_id = re.vocab_id AND lbl.language = ?),
                               (SELECT lbl.label FROM effect_vocab_labels lbl
                                 WHERE lbl.vocab_id = re.vocab_id AND lbl.language LIKE 'zh%' LIMIT 1)
                           ) AS loc_label,
                           (SELECT lbl.label FROM effect_vocab_labels lbl
                             WHERE lbl.vocab_id = re.vocab_id AND lbl.language = 'en') AS en_label
                      FROM reported_effects re
                      JOIN sources src ON src.id = re.source_id
                     WHERE re.substance_id = ?
                       AND src.slug IN (\(enabledSourceListSQL))
                     ORDER BY re.report_count DESC, re.name COLLATE NOCASE
                """, arguments: [language.rawValue, substanceID])
            }
            return rows.map { row in
                let raw: String = row["name"]
                let localized = row["loc_label"] as String?
                let english = row["en_label"] as String?
                let display: String = if language.isChinese {
                    localized ?? english ?? raw
                } else if let english, english.count <= raw.count {
                    // English keeps its own vocab label only when it isn't longer
                    // than the raw drug.community phrasing (some vocab terms are verbose).
                    english
                } else {
                    raw
                }
                return ReportedEffect(
                    name: raw,
                    displayName: display,
                    domain: EffectDomain(rawValue: row["domain"]) ?? .physical,
                    reportCount: row["report_count"],
                    emergesBand: row["emerges_band"] as Int?,
                )
            }
        } catch {
            Logger.substanceStore.error("reportedEffects(substanceID:) failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private struct RawMoleculeAtom: Decodable {
        let el: String
        let x: Double
        let y: Double
    }

    private struct RawMoleculeBond: Decodable {
        let a: Int
        let b: Int
        let order: Int
    }

    /// The substance's 2D skeletal-structure diagram, if one was generated at
    /// build time (offline, from `smiles` — see `molecule_shapes.py`). `nil`
    /// when the substance has no SMILES or the structure failed to parse.
    /// Purely derived data, so unlike most substance queries it has no
    /// source-priority gating.
    func moleculeStructure(substanceID: Int64) -> MoleculeStructure? {
        do {
            let row = try db.read { db in
                try Row.fetchOne(db, sql: """
                    SELECT atoms_json, bonds_json
                      FROM molecule_shapes
                     WHERE substance_id = ?
                """, arguments: [substanceID])
            }
            guard let row,
                  let atomsJSON = (row["atoms_json"] as String?)?.data(using: .utf8),
                  let bondsJSON = (row["bonds_json"] as String?)?.data(using: .utf8)
            else { return nil }
            let decoder = JSONDecoder()
            let rawAtoms = try decoder.decode([RawMoleculeAtom].self, from: atomsJSON)
            let rawBonds = try decoder.decode([RawMoleculeBond].self, from: bondsJSON)
            guard !rawAtoms.isEmpty else { return nil }
            return MoleculeStructure(
                atoms: rawAtoms.map { MoleculeAtom(element: $0.el, x: $0.x, y: $0.y) },
                bonds: rawBonds.map { MoleculeBond(a: $0.a, b: $0.b, order: $0.order) },
            )
        } catch {
            Logger.substanceStore.error("moleculeStructure(substanceID:) failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

extension SubstanceStore {
    /// Name-keyed entries to the experiential resolvers — the store contributes
    /// only the alias resolution.
    func spectrumBands(forSubstanceName name: String) -> [SpectrumBand] {
        guard let substanceID = substanceID(forNameOrAlias: name) else { return [] }
        return reader.spectrumBands(substanceID: substanceID)
    }

    func reportedEffects(forSubstanceName name: String) -> [ReportedEffect] {
        guard let substanceID = substanceID(forNameOrAlias: name) else { return [] }
        return reader.reportedEffects(substanceID: substanceID)
    }

    func moleculeStructure(forSubstanceName name: String) -> MoleculeStructure? {
        guard let substanceID = substanceID(forNameOrAlias: name) else { return nil }
        return reader.moleculeStructure(substanceID: substanceID)
    }
}
