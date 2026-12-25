import Foundation
import GRDB
import os

// MARK: - Nervewing Models

/// One Nervewing field report linked to a substance, stored offline in the bundled SQLite DB.
nonisolated struct NervewingReport: Identifiable, Hashable, Sendable {
    let id: String
    let index: Int
    let slug: String
    let title: String
    let publishedDate: String
    let url: String
    let postKind: String
    let wordCount: Int
    let isSeriesExcerpt: Bool
    let oneLiner: String
    let cardSummary: String
    let doseTags: [String]
    let hasHighTolerance: Bool
    let isCombinationConfounded: Bool
    let chemistryNotes: String?
    let caveats: [String]
    let bodyMarkdown: String

    var sourceURL: URL? {
        URL(string: url)
    }

    var formattedDate: String {
        let parts = publishedDate.split(separator: "-")
        guard parts.count >= 2 else { return publishedDate }
        let months = ["", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let monthIdx = Int(parts[1]) ?? 0
        let month = (1 ... 12).contains(monthIdx) ? months[monthIdx] : String(parts[1])
        return "\(month) \(parts[0])"
    }

    var readTimeMinutes: Int {
        max(1, Int((Double(wordCount) / 230.0).rounded()))
    }
}

/// Isolated n=1 anecdotal dose fallback estimate for a rare compound lacking standard dose ranges.
/// Never enters `DoseRange`, `DoseLadder`, or PK calculators.
nonisolated struct NervewingDoseEstimate: Codable, Hashable, Sendable {
    let route: String?
    let summary: String
    let toleranceCaveated: Bool
    let notes: String?
    let sourceUrl: String?
    let sourceTitle: String?

    struct TierItem: Identifiable, Hashable, Sendable {
        let id: Int
        let label: String
        let value: String
    }

    var parsedTiers: [TierItem] {
        let chunks = summary.components(separatedBy: "·")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var out: [TierItem] = []
        for (idx, chunk) in chunks.enumerated() {
            if let colon = chunk.firstIndex(of: ":") {
                let label = String(chunk[..<colon]).trimmingCharacters(in: .whitespaces)
                let val = String(chunk[chunk.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if !label.isEmpty, !val.isEmpty {
                    out.append(TierItem(id: idx, label: label, value: val))
                }
            }
        }
        return out
    }
}

/// Isolated n=1 anecdotal duration fallback estimate for a rare compound lacking standard durations.
/// Never enters `DurationProfile`, `TimelineCurveModel`, or PK calculators.
nonisolated struct NervewingDurationEstimate: Codable, Hashable, Sendable {
    let route: String?
    let summary: String
    let isCombinationConfounded: Bool
    let notes: String?
    let sourceUrl: String?
    let sourceTitle: String?

    struct PhaseMetric: Identifiable, Hashable, Sendable {
        let id: String
        let label: String
        let value: String
    }

    var headlinePhases: [PhaseMetric] {
        let chunks = summary.components(separatedBy: "·")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var all: [PhaseMetric] = []
        for chunk in chunks {
            guard let colon = chunk.firstIndex(of: ":") else { continue }
            let label = String(chunk[..<colon]).trimmingCharacters(in: .whitespaces)
            let val = String(chunk[chunk.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !label.isEmpty, !val.isEmpty {
                all.append(PhaseMetric(id: label.lowercased(), label: label, value: val))
            }
        }
        let preferred = ["onset", "peak", "total"]
        let picked = preferred.compactMap { key in all.first { $0.id == key } }
        return picked.isEmpty ? Array(all.prefix(3)) : picked
    }
}

/// Bundled Nervewing field reports and optional anecdotal n=1 estimates for one substance.
nonisolated struct NervewingSubstanceData: Hashable, Sendable {
    let leadArticleURL: URL?
    let fallbackDose: NervewingDoseEstimate?
    let fallbackDuration: NervewingDurationEstimate?
    let reports: [NervewingReport]

    var leadReport: NervewingReport? {
        reports.first { !$0.isSeriesExcerpt } ?? reports.first
    }

    var hasFallbackDoseOrDuration: Bool {
        fallbackDose != nil || fallbackDuration != nil
    }
}

// MARK: - GRDB Read Model

extension SubstanceReadModel {
    /// Load Nervewing field reports and isolated anecdotal n=1 fallback estimates for `substanceID`.
    /// Honors `enabledSourceListSQL` so disabling the Nervewing source hides its reports cleanly.
    func nervewingData(substanceID: Int64) -> NervewingSubstanceData? {
        do {
            return try db.read { db in
                guard try db.tableExists("nervewing_substance_reports"),
                      try db.tableExists("nervewing_articles") else {
                    return nil
                }

                let reportRows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT r.report_index, r.is_series_excerpt, r.one_liner, r.card_summary,
                           r.dose_tags_json, r.has_high_tolerance, r.is_combination_confounded,
                           r.chemistry_notes, r.caveats_json,
                           a.slug, a.url, a.title, a.published_date, a.post_kind,
                           a.word_count, a.body_markdown
                    FROM nervewing_substance_reports r
                    JOIN nervewing_articles a ON a.id = r.article_id
                    JOIN sources src ON src.id = r.source_id
                    WHERE r.substance_id = ? AND src.slug IN (\(enabledSourceListSQL))
                    ORDER BY r.display_order ASC
                    """,
                    arguments: [substanceID],
                )

                let decoder = JSONDecoder()
                let reports: [NervewingReport] = reportRows.map { row in
                    let slug: String = row["slug"]
                    let doseTagsStr: String = row["dose_tags_json"] ?? "[]"
                    let caveatsStr: String = row["caveats_json"] ?? "[]"
                    let doseTags = (try? decoder.decode([String].self, from: Data(doseTagsStr.utf8))) ?? []
                    let caveats = (try? decoder.decode([String].self, from: Data(caveatsStr.utf8))) ?? []
                    return NervewingReport(
                        id: "\(slug)#\(row["report_index"] as Int)",
                        index: row["report_index"],
                        slug: slug,
                        title: row["title"],
                        publishedDate: row["published_date"],
                        url: row["url"],
                        postKind: row["post_kind"],
                        wordCount: row["word_count"],
                        isSeriesExcerpt: (row["is_series_excerpt"] as Int? ?? 0) != 0,
                        oneLiner: row["one_liner"],
                        cardSummary: row["card_summary"],
                        doseTags: doseTags,
                        hasHighTolerance: (row["has_high_tolerance"] as Int? ?? 0) != 0,
                        isCombinationConfounded: (row["is_combination_confounded"] as Int? ?? 0) != 0,
                        chemistryNotes: row["chemistry_notes"],
                        caveats: caveats,
                        bodyMarkdown: row["body_markdown"],
                    )
                }

                var leadURL: URL? = reports.first?.sourceURL
                var fallbackDose: NervewingDoseEstimate?
                var fallbackDuration: NervewingDurationEstimate?

                if try db.tableExists("nervewing_substance_estimates"),
                   let estRow = try Row.fetchOne(
                       db,
                       sql: """
                       SELECT e.fallback_dose_json, e.fallback_duration_json, a.url AS lead_url
                       FROM nervewing_substance_estimates e
                       JOIN sources src ON src.id = e.source_id
                       LEFT JOIN nervewing_articles a ON a.id = e.lead_article_id
                       WHERE e.substance_id = ? AND src.slug IN (\(enabledSourceListSQL))
                       """,
                       arguments: [substanceID],
                   ) {
                    if let urlStr: String = estRow["lead_url"], let parsed = URL(string: urlStr) {
                        leadURL = parsed
                    }
                    if let doseStr: String = estRow["fallback_dose_json"] {
                        fallbackDose = try? decoder.decode(NervewingDoseEstimate.self, from: Data(doseStr.utf8))
                    }
                    if let durStr: String = estRow["fallback_duration_json"] {
                        fallbackDuration = try? decoder.decode(NervewingDurationEstimate.self, from: Data(durStr.utf8))
                    }
                }

                guard !reports.isEmpty || fallbackDose != nil || fallbackDuration != nil else {
                    return nil
                }
                return NervewingSubstanceData(
                    leadArticleURL: leadURL,
                    fallbackDose: fallbackDose,
                    fallbackDuration: fallbackDuration,
                    reports: reports,
                )
            }
        } catch {
            Logger.substanceStore.error("nervewingData failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

extension SubstanceStore {
    func nervewingData(forSubstanceName name: String) -> NervewingSubstanceData? {
        guard let substanceID = substanceID(forNameOrAlias: name) else { return nil }
        return reader.nervewingData(substanceID: substanceID)
    }
}
