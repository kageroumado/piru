import Foundation
import UIKit

/// Renders the shareable medical PDF report from pre-snapshotted data.
///
/// The exportable, medical-style report — triggered from Insights ▸ Reports —
/// covering the user's full dose history, not a single session (see
/// ``SessionReportPDF`` for that).
///
/// **`nonisolated` by design** so generation can run off the main actor
/// (`UIGraphicsPDFRenderer` is documented thread-safe). The draw passes only
/// touch nonisolated helpers (`Calendar.sessionDayStart`, `Double.doseFormatted`, `PKModel`) and the
/// snapshot value types below. The one genuinely MainActor-bound lookup —
/// `InteractionChecker.drugClasses(for:)`, which memoizes into a mutable
/// static cache and resolves through the `SubstanceLibrary`/`SubstanceStore`
/// singleton — is resolved on main at snapshot-build time and carried in
/// `InteractionSnapshot`, so nothing here re-enters the main actor. See
/// `ReportsView`'s PDF export, which builds the snapshot on main and
/// renders + writes the file from a detached task.
nonisolated enum PDFReportGenerator {
    private typealias Layout = PDFReportStyle.Layout
    private typealias Fonts = PDFReportStyle.Fonts
    private typealias Colors = PDFReportStyle.Colors

    // MARK: - Generate

    static func generate(from data: ReportData) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Layout.pageSize))

        return renderer.pdfData { context in
            var cursor = PDFPage(context: context)

            drawHeader(&cursor, data: data)

            // Current Medications
            if !data.dailyDoseItems.isEmpty {
                cursor.drawSectionHeader(title: "Current Medications")
                drawMedicationsTable(&cursor, items: data.dailyDoseItems)
            }

            // Key Findings — the headline for the prescriber
            if !data.findings.isEmpty {
                cursor.drawSectionHeader(title: "Key Findings")
                drawKeyFindings(&cursor, findings: data.findings)
            }

            // Adherence
            if !data.dailyDoseItems.isEmpty, !data.entries.isEmpty {
                cursor.drawSectionHeader(title: "Adherence")
                drawAdherence(&cursor, entries: data.entries, dailyDoses: data.dailyDoseItems, startDate: data.startDate, endDate: data.endDate)
            }

            // Interactions — class-deduped table when compressed data is available, full cards otherwise
            if !data.compressedInteractions.isEmpty {
                cursor.drawSectionHeader(title: "Significant Interactions")
                drawCompressedInteractions(&cursor, interactions: data.compressedInteractions)
            } else if !data.interactions.isEmpty {
                cursor.drawSectionHeader(title: "Interaction Alerts")
                drawInteractions(&cursor, interactions: data.interactions)
            }

            // --- Appendix ---

            let duplicates = findDuplicates(in: data.entries)
            if !duplicates.isEmpty {
                cursor.drawSectionHeader(title: "Possible Duplicate Substances")
                drawDuplicates(&cursor, duplicates: duplicates)
            }

            let sortedEntries = data.entries.sorted { $0.timestamp < $1.timestamp }
            if !sortedEntries.isEmpty {
                let summary = buildSubstanceSummary(from: sortedEntries)
                cursor.drawSectionHeader(title: "Substance Summary")
                drawSubstanceSummary(&cursor, summary: summary)

                let topForPK = summary.prefix(5)
                let pkSubstances = topForPK.compactMap { stat -> (name: String, halfLife: Double, kinetics: DoseKinetics?)? in
                    guard let hl = stat.halfLifeMinutes, hl > 0 else { return nil }
                    return (name: stat.name, halfLife: hl, kinetics: stat.kinetics)
                }
                if !pkSubstances.isEmpty {
                    cursor.drawSectionHeader(title: "Pharmacokinetic Profiles")
                    for pk in pkSubstances {
                        PDFConcentrationChart.draw(on: &cursor, substanceName: pk.name, halfLifeMinutes: pk.halfLife, kinetics: pk.kinetics)
                    }
                }
            }

            if !sortedEntries.isEmpty {
                cursor.drawSectionHeader(title: "Usage Log")
                drawUsageLog(&cursor, entries: sortedEntries)
            }

            if !data.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cursor.drawSectionHeader(title: "Notes")
                cursor.drawWrappedText(text: data.notes, font: Fonts.body, color: Colors.text)
            }

            drawFooter(&cursor)
            cursor.drawFinalPageNumber()
        }
    }

    // MARK: - Header

    private static func drawHeader(_ cursor: inout PDFPage, data: ReportData) {
        cursor.newPage()

        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: Fonts.title, .foregroundColor: Colors.accent,
        ]
        "Piru Substance Report".draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: titleAttr)
        cursor.y += 30

        let linePath = UIBezierPath()
        linePath.move(to: CGPoint(x: Layout.margin, y: cursor.y))
        linePath.addLine(to: CGPoint(x: Layout.margin + Layout.contentWidth, y: cursor.y))
        Colors.accent.setStroke()
        linePath.lineWidth = 2
        linePath.stroke()
        cursor.y += 10

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.locale = Locale(identifier: "en_US")

        let subtitleAttr: [NSAttributedString.Key: Any] = [
            .font: Fonts.subtitle, .foregroundColor: Colors.secondaryText,
        ]

        if !data.patientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            "Patient: \(data.patientName)".draw(
                at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: subtitleAttr,
            )
            cursor.y += 16
        }

        "Period: \(dateFormatter.string(from: data.startDate)) – \(dateFormatter.string(from: data.endDate))".draw(
            at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: subtitleAttr,
        )
        cursor.y += 16
        "Generated: \(dateFormatter.string(from: .now))".draw(
            at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: subtitleAttr,
        )
        cursor.y += 10

        // Quick stats badges
        let substanceCount = Set(data.entries.map(\.substance)).count
        let entryCount = data.entries.count

        let statsAttr: [NSAttributedString.Key: Any] = [
            .font: Fonts.bodyBold, .foregroundColor: Colors.text,
        ]
        var stats = [
            "\(substanceCount) substances",
            "\(entryCount) entries",
        ]
        if let clinical = data.clinical {
            let pct = Int((clinical.holidays.fractionUsed * 100).rounded())
            stats.append("\(pct)% days used")
            if let mme = clinical.opioidPeakDayMME {
                stats.append("\(mme.roundedForDisplay) peak MME/day")
            }
            if let de = clinical.benzoDiazepamPerDay {
                stats.append("\(de.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(PDFReportStyle.locale))) mg DE/day")
            }
        }
        var badgeX = Layout.margin
        for stat in stats {
            let size = (stat as NSString).size(withAttributes: statsAttr)
            let pillRect = CGRect(x: badgeX - 6, y: cursor.y - 2, width: size.width + 12, height: size.height + 4)
            Colors.zebraStripe.setFill()
            UIBezierPath(roundedRect: pillRect, cornerRadius: 8).fill()
            stat.draw(at: CGPoint(x: badgeX, y: cursor.y), withAttributes: statsAttr)
            badgeX += size.width + 20
        }
        cursor.y += Layout.sectionSpacing
    }

    // MARK: - Medications Table

    private static func drawMedicationsTable(_ cursor: inout PDFPage, items: [DailyDoseSnapshot]) {
        let sorted = items.sorted { $0.sortOrder < $1.sortOrder }
        let colWidths: [CGFloat] = [Layout.contentWidth * 0.50, Layout.contentWidth * 0.25, Layout.contentWidth * 0.25]
        let headerAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.secondaryText]
        let nameAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.text]
        let rowAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.text]

        cursor.drawTableHeaderRow()
        var x = Layout.margin
        for (i, header) in ["Substance", "Dose", "Route"].enumerated() {
            header.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: headerAttr)
            x += colWidths[i]
        }
        cursor.y += Layout.rowHeight
        cursor.drawTableHeaderSeparator()

        for (idx, item) in sorted.enumerated() {
            cursor.ensureSpace(Layout.rowHeight)
            cursor.drawRowBackground(rowIndex: idx, height: Layout.rowHeight)
            x = Layout.margin
            item.resolvedDisplayName.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: nameAttr)
            x += colWidths[0]
            "\(item.amount.doseFormatted(locale: PDFReportStyle.locale)) \(item.unit)".draw(at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr)
            x += colWidths[1]
            item.route.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr)
            cursor.y += Layout.rowHeight
        }
        cursor.y += Layout.lineSpacing
    }

    // MARK: - Adherence

    private static func drawAdherence(_ cursor: inout PDFPage, entries: [EntrySnapshot], dailyDoses: [DailyDoseSnapshot], startDate: Date, endDate: Date) {
        let calendar = Calendar.current
        let headerAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.secondaryText]
        let nameAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.text]
        let rowAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.text]
        let goodAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: UIColor(red: 0.2, green: 0.7, blue: 0.3, alpha: 1)]
        let warnAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.unsafeOrange]
        let badAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.dangerousRed]

        // Count total days in range
        let totalDays = max(1, calendar.dateComponents([.day], from: startDate, to: endDate).day ?? 1)

        let colWidths: [CGFloat] = [Layout.contentWidth * 0.40, Layout.contentWidth * 0.20, Layout.contentWidth * 0.20, Layout.contentWidth * 0.20]

        cursor.drawTableHeaderRow()
        var x = Layout.margin
        for (i, h) in ["Medication", "Days Taken", "Days Total", "Adherence"].enumerated() {
            h.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: headerAttr)
            x += colWidths[i]
        }
        cursor.y += Layout.rowHeight
        cursor.drawTableHeaderSeparator()

        for (idx, dose) in dailyDoses.sorted(by: { $0.sortOrder < $1.sortOrder }).enumerated() {
            cursor.ensureSpace(Layout.rowHeight)
            cursor.drawRowBackground(rowIndex: idx, height: Layout.rowHeight)

            // The same predicate as the in-app Adherence screen
            // (`MedSchedule.matches`): a product med by its lead component,
            // anything else by route gate AND (identity key OR lowercased-name
            // fallback) — a dose by another route is a journal entry, not
            // adherence credit.
            let daysTaken = Set(
                entries
                    .filter { entry in
                        if let product = dose.product {
                            return MedSchedule.productMatches(
                                entryName: entry.substance, entryCombination: entry.combinationName, product: product,
                            )
                        }
                        return entry.routeRaw == dose.routeRaw
                            && (
                                (!entry.identityKey.isEmpty && entry.identityKey == dose.identityKey)
                                    || entry.substance.lowercased() == dose.substance.lowercased()
                            )
                    }
                    .map { calendar.sessionDayStart(for: $0.timestamp) },
            ).count

            let pct = totalDays > 0 ? Double(daysTaken) / Double(totalDays) * 100 : 0
            let pctStr = "\(Int(pct))%"
            let pctAttr = pct >= 80 ? goodAttr : (pct >= 50 ? warnAttr : badAttr)

            x = Layout.margin
            dose.resolvedDisplayName.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: nameAttr)
            x += colWidths[0]
            "\(daysTaken)".draw(at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr)
            x += colWidths[1]
            "\(totalDays)".draw(at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr)
            x += colWidths[2]
            pctStr.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: pctAttr)
            cursor.y += Layout.rowHeight
        }
        cursor.y += Layout.lineSpacing
    }

    // MARK: - Interactions (improved)

    private static func drawInteractions(_ cursor: inout PDFPage, interactions: [InteractionSnapshot]) {
        var seen = Set<String>()
        let unique = interactions.filter { i in
            let key = [i.substanceA, i.substanceB].sorted().joined(separator: "|")
            return seen.insert(key).inserted
        }.sorted { $0.severity > $1.severity }

        for interaction in unique {
            let descText = interaction.description

            // Measure description height to know total card height
            let descWidth = Layout.contentWidth - 10
            let descAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]
            let descHeight = (descText as NSString).boundingRect(
                with: CGSize(width: descWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: descAttr, context: nil,
            ).height

            // Check if drug classes are available to account for extra line height
            let classesA = interaction.drugClassesA
            let classesB = interaction.drugClassesB
            let classLineHeight: CGFloat = (!classesA.isEmpty || !classesB.isEmpty) ? 12 : 0
            let totalHeight = 16 + classLineHeight + descHeight + 10
            cursor.ensureSpace(totalHeight)

            let bgColor: UIColor
            let severityColor: UIColor
            let severityLabel: String
            let severityDot: String
            switch interaction.severity {
            case .dangerous:
                bgColor = Colors.dangerousBg
                severityColor = Colors.dangerousRed
                severityLabel = "DANGEROUS"
                severityDot = "🔴"
            case .unsafe:
                bgColor = Colors.unsafeBg
                severityColor = Colors.unsafeOrange
                severityLabel = "UNSAFE"
                severityDot = "🟠"
            case .caution:
                bgColor = Colors.cautionBg
                severityColor = Colors.cautionYellow
                severityLabel = "CAUTION"
                severityDot = "🟡"
            }

            // Background card
            let cardRect = CGRect(x: Layout.margin - 4, y: cursor.y - 2, width: Layout.contentWidth + 8, height: totalHeight)
            bgColor.setFill()
            UIBezierPath(roundedRect: cardRect, cornerRadius: 4).fill()

            // Left severity accent border
            let leftBar = CGRect(x: Layout.margin - 4, y: cursor.y - 2, width: 3, height: totalHeight)
            severityColor.setFill()
            UIBezierPath(roundedRect: leftBar, cornerRadius: 1.5).fill()

            // Severity + pair
            let badgeAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: severityColor]
            let pairAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.text]

            "\(severityDot) \(severityLabel)".draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: badgeAttr)
            let pairText = "\(interaction.substanceA) + \(interaction.substanceB)"
            pairText.draw(at: CGPoint(x: Layout.margin + 110, y: cursor.y), withAttributes: pairAttr)
            cursor.y += 16

            // Drug class labels
            if !classesA.isEmpty || !classesB.isEmpty {
                let classAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]
                let classLabelA = classesA.map(\.rawValue.capitalized).joined(separator: ", ")
                let classLabelB = classesB.map(\.rawValue.capitalized).joined(separator: ", ")
                let classText = "\(classLabelA.isEmpty ? "Unknown" : classLabelA)  +  \(classLabelB.isEmpty ? "Unknown" : classLabelB)"
                classText.draw(at: CGPoint(x: Layout.margin + 4, y: cursor.y), withAttributes: classAttr)
                cursor.y += 12
            }

            // Description (cleaned)
            (descText as NSString).draw(
                in: CGRect(x: Layout.margin + 4, y: cursor.y, width: descWidth, height: descHeight + 4),
                withAttributes: descAttr,
            )
            cursor.y += descHeight + 10
        }
    }

    // MARK: - Key Findings

    private static func drawKeyFindings(_ cursor: inout PDFPage, findings: [Finding]) {
        let dotAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold]
        let textAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.text]

        for finding in findings {
            let dot: String
            let dotColor: UIColor
            switch finding.severity {
            case .warning:
                dot = "⚠"
                dotColor = Colors.unsafeOrange
            case .info:
                dot = "ℹ"
                dotColor = UIColor.systemBlue
            }

            let textWidth = Layout.contentWidth - 18
            let textHeight = (finding.summary as NSString).boundingRect(
                with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: textAttr, context: nil,
            ).height

            cursor.ensureSpace(textHeight + 6)

            let coloredDotAttr = dotAttr.merging([.foregroundColor: dotColor]) { _, new in new }
            dot.draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: coloredDotAttr)
            (finding.summary as NSString).draw(
                in: CGRect(x: Layout.margin + 18, y: cursor.y, width: textWidth, height: textHeight + 2),
                withAttributes: textAttr,
            )
            cursor.y += textHeight + 6
        }
        cursor.y += Layout.lineSpacing
    }

    // MARK: - Compressed Interactions (class-deduped table)

    private static func drawCompressedInteractions(
        _ cursor: inout PDFPage, interactions: [CompressedInteraction],
    ) {
        let significant = interactions.filter { $0.severity == .dangerous || $0.severity == .unsafe }
        let cautionCount = interactions.count(where: { $0.severity == .caution })

        let dotAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold]
        let textAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.text]
        let substanceAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]

        let cap = 8
        for (index, interaction) in significant.prefix(cap).enumerated() {
            let dot: String
            let dotColor: UIColor
            switch interaction.severity {
            case .dangerous:
                dot = "🔴"
                dotColor = Colors.dangerousRed
            case .unsafe:
                dot = "🟠"
                dotColor = Colors.unsafeOrange
            case .caution:
                dot = "🟡"
                dotColor = Colors.cautionYellow
            }

            let classLabel = "\(interaction.classA.capitalized) + \(interaction.classB.capitalized)"
            let substanceLabel = "(\(interaction.substancesA.joined(separator: ", ")), \(interaction.substancesB.joined(separator: ", ")))"

            let rowHeight: CGFloat = 28
            cursor.ensureSpace(rowHeight)
            cursor.drawRowBackground(rowIndex: index, height: rowHeight)

            let coloredDotAttr = dotAttr.merging([.foregroundColor: dotColor]) { _, new in new }
            dot.draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: coloredDotAttr)
            classLabel.draw(at: CGPoint(x: Layout.margin + 22, y: cursor.y), withAttributes: textAttr)
            cursor.y += 14
            substanceLabel.draw(at: CGPoint(x: Layout.margin + 22, y: cursor.y), withAttributes: substanceAttr)
            cursor.y += 14
        }

        if significant.count > cap {
            let overflow = "+\(significant.count - cap) more significant interactions."
            cursor.ensureSpace(16)
            overflow.draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: substanceAttr)
            cursor.y += 16
        }

        if cautionCount > 0 {
            let cautionNote = "+ \(cautionCount) caution-level combination\(cautionCount == 1 ? "" : "s") (standard pairings)."
            cursor.ensureSpace(16)
            cautionNote.draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: substanceAttr)
            cursor.y += 16
        }

        let footnote = "Class-level combinations from this log; not exhaustive pairwise pharmacology."
        let footnoteAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]
        cursor.ensureSpace(16)
        footnote.draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: footnoteAttr)
        cursor.y += Layout.sectionSpacing
    }

    // MARK: - Duplicate Detection

    private struct DuplicateGroup {
        let names: [String]
        let totalEntries: Int
    }

    /// Names logged separately that are one substance — a brand beside its generic, an
    /// abbreviation beside its expansion.
    ///
    /// Two names are the same drug when they resolve to the same `substances` row, which the
    /// snapshot carries. That is the alias table's whole job, so it covers every brand and spelling
    /// the catalog knows rather than the dozen a hand-written list could name.
    private static func findDuplicates(in entries: [EntrySnapshot]) -> [DuplicateGroup] {
        var byID: [Int64: (names: Set<String>, count: Int)] = [:]
        for entry in entries {
            guard let id = entry.substanceID else { continue }
            var held = byID[id] ?? (names: [], count: 0)
            held.names.insert(entry.substance)
            held.count += 1
            byID[id] = held
        }
        return byID.values
            .filter { $0.names.count >= 2 }
            .map { DuplicateGroup(names: $0.names.sorted(), totalEntries: $0.count) }
            .sorted { $0.names.lexicographicallyPrecedes($1.names) }
    }

    private static func drawDuplicates(_ cursor: inout PDFPage, duplicates: [DuplicateGroup]) {
        let noteAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.text]
        let captionAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]

        for (idx, group) in duplicates.enumerated() {
            cursor.ensureSpace(30)
            cursor.drawRowBackground(rowIndex: idx, height: 28)

            let names = group.names.joined(separator: "  ↔  ")
            "⚠️  \(names)".draw(at: CGPoint(x: Layout.margin, y: cursor.y), withAttributes: noteAttr)
            cursor.y += 14
            "These may be the same substance logged under different names (\(group.totalEntries) total entries)".draw(
                at: CGPoint(x: Layout.margin + 20, y: cursor.y), withAttributes: captionAttr,
            )
            cursor.y += 16
        }
        cursor.y += Layout.lineSpacing
    }

    // MARK: - Substance Summary (with zebra striping)

    private struct SubstanceStat {
        let name: String
        let halfLifeMinutes: Double?
        let kinetics: DoseKinetics?
        let totalDoses: Int
        let averageDose: Double
        let unit: String
        let route: String
        let firstTaken: Date
        let lastTaken: Date
    }

    private static func buildSubstanceSummary(from entries: [EntrySnapshot]) -> [SubstanceStat] {
        let grouped = Dictionary(grouping: entries) { $0.substance }
        return grouped.map { canonical, entries in
            let sorted = entries.sorted { $0.timestamp < $1.timestamp }
            let mostCommonUnit = Dictionary(grouping: entries, by: \.unit)
                .max(by: { $0.value.count < $1.value.count })?.key ?? "mg"
            // The average is over the doses that have a number, read in the unit it
            // is labeled with; an unknown dose, or one in a unit that can't be read
            // in that one (mL against mg), is counted but cannot be averaged.
            let known = entries.filter { !$0.isUnknownDose }.compactMap {
                DoseQuantity($0.amount, unit: $0.unit).value(in: mostCommonUnit)
            }
            let avgDose = known.isEmpty ? 0 : known.reduce(0, +) / Double(known.count)
            let mostCommonRoute = Dictionary(grouping: entries, by: \.route)
                .max(by: { $0.value.count < $1.value.count })?.key ?? "Oral"
            let distinctTitles = Set(entries.map(\.resolvedDisplayName))
            let displayName = distinctTitles.count == 1
                ? entries[0].resolvedDisplayName
                : (entries.compactMap(\.substanceDisplayName).first ?? canonical)
            // Use the most frequently logged dose kinetics for this substance
            // (so a Concerta regimen draws Concerta's release profile).
            let dominantKinetics = Dictionary(grouping: entries.compactMap(\.kinetics)) { $0 }
                .max(by: { $0.value.count < $1.value.count })?.key
            return SubstanceStat(
                name: displayName, halfLifeMinutes: entries.compactMap(\.halfLifeMinutes).first,
                kinetics: dominantKinetics,
                totalDoses: entries.count, averageDose: avgDose,
                unit: mostCommonUnit, route: mostCommonRoute,
                firstTaken: sorted.first!.timestamp, lastTaken: sorted.last!.timestamp,
            )
        }.sorted { $0.totalDoses > $1.totalDoses }
    }

    private static func drawSubstanceSummary(_ cursor: inout PDFPage, summary: [SubstanceStat]) {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.locale = Locale(identifier: "en_US")

        let headerAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.secondaryText]
        let nameAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.text]
        let rowAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.text]
        let colWidths: [CGFloat] = [
            Layout.contentWidth * 0.30, Layout.contentWidth * 0.12,
            Layout.contentWidth * 0.18, Layout.contentWidth * 0.15,
            Layout.contentWidth * 0.25,
        ]

        cursor.drawTableHeaderRow()
        var x = Layout.margin
        for (i, h) in ["Substance", "Entries", "Avg Dose", "Route", "Period"].enumerated() {
            h.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: headerAttr)
            x += colWidths[i]
        }
        cursor.y += Layout.rowHeight
        cursor.drawTableHeaderSeparator()

        for (idx, stat) in summary.enumerated() {
            cursor.ensureSpace(Layout.rowHeight)
            cursor.drawRowBackground(rowIndex: idx, height: Layout.rowHeight)
            x = Layout.margin
            stat.name.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: nameAttr)
            x += colWidths[0]
            "\(stat.totalDoses)".draw(at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr)
            x += colWidths[1]
            "\(formatAvgDose(stat.averageDose)) \(stat.unit)".draw(at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr)
            x += colWidths[2]
            stat.route.draw(at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr)
            x += colWidths[3]
            "\(dateFormatter.string(from: stat.firstTaken)) – \(dateFormatter.string(from: stat.lastTaken))".draw(
                at: CGPoint(x: x, y: cursor.y), withAttributes: rowAttr,
            )
            cursor.y += Layout.rowHeight
        }
        cursor.y += Layout.lineSpacing
    }

    // MARK: - Usage Log (bold substance names)

    private static func drawUsageLog(_ cursor: inout PDFPage, entries: [EntrySnapshot]) {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: entries) { calendar.sessionDayStart(for: $0.timestamp) }

        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "EEEE, MMM d, yyyy"
        dayFormatter.locale = Locale(identifier: "en_US")

        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "h:mm a"
        timeFormatter.locale = Locale(identifier: "en_US")

        let dayAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.accent]
        let timeAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.secondaryText]
        let nameAttr: [NSAttributedString.Key: Any] = [.font: Fonts.bodyBold, .foregroundColor: Colors.text]
        let doseAttr: [NSAttributedString.Key: Any] = [.font: Fonts.body, .foregroundColor: Colors.text]
        let noteAttr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]

        for day in grouped.keys.sorted(by: >) {
            let dayEntries = grouped[day]!.sorted { $0.timestamp < $1.timestamp }
            cursor.ensureSpace(CGFloat(24 + dayEntries.count * 16))

            let dayText = dayFormatter.string(from: day)
            let daySize = (dayText as NSString).size(withAttributes: dayAttr)
            let dayBgRect = CGRect(x: Layout.margin - 4, y: cursor.y - 2, width: daySize.width + 12, height: daySize.height + 4)
            Colors.accentLight.setFill()
            UIBezierPath(roundedRect: dayBgRect, cornerRadius: 3).fill()
            dayText.draw(at: CGPoint(x: Layout.margin + 2, y: cursor.y), withAttributes: dayAttr)
            cursor.y += 20

            for (idx, entry) in dayEntries.enumerated() {
                cursor.ensureSpace(18)
                cursor.drawRowBackground(rowIndex: idx, height: 15)

                let time = timeFormatter.string(from: entry.timestamp)
                var xPos = Layout.margin + 10

                // Time
                time.draw(at: CGPoint(x: xPos, y: cursor.y), withAttributes: timeAttr)
                xPos += 65

                // Dash
                "—".draw(at: CGPoint(x: xPos, y: cursor.y), withAttributes: timeAttr)
                xPos += 15

                // Bold substance name
                let nameStr = entry.resolvedDisplayName as NSString
                nameStr.draw(at: CGPoint(x: xPos, y: cursor.y), withAttributes: nameAttr)
                xPos += nameStr.size(withAttributes: nameAttr).width + 6

                // Dose info
                "\(entry.amountDisplay) \(entry.unit) (\(entry.route))".draw(
                    at: CGPoint(x: xPos, y: cursor.y), withAttributes: doseAttr,
                )
                cursor.y += 14

                if let notes = entry.notes, !notes.isEmpty {
                    notes.draw(at: CGPoint(x: Layout.margin + 20, y: cursor.y), withAttributes: noteAttr)
                    cursor.y += 12
                }
            }
            cursor.y += 8
        }
    }

    // MARK: - Footer

    private static func drawFooter(_ cursor: inout PDFPage) {
        let disclaimerText = "This report was generated by Piru for informational purposes. It is not medical advice. Always consult a qualified healthcare provider regarding substance use and medication management."
        let attr: [NSAttributedString.Key: Any] = [.font: Fonts.caption, .foregroundColor: Colors.secondaryText]
        let textHeight = (disclaimerText as NSString).boundingRect(
            with: CGSize(width: Layout.contentWidth - 16, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attr, context: nil,
        ).height

        cursor.ensureSpace(textHeight + 36)
        cursor.y += 16

        // Disclaimer box
        let boxRect = CGRect(x: Layout.margin - 4, y: cursor.y, width: Layout.contentWidth + 8, height: textHeight + 16)
        Colors.zebraStripe.setFill()
        UIBezierPath(roundedRect: boxRect, cornerRadius: 4).fill()
        Colors.lightGray.setStroke()
        UIBezierPath(roundedRect: boxRect, cornerRadius: 4).stroke()

        cursor.y += 8
        (disclaimerText as NSString).draw(
            in: CGRect(x: Layout.margin + 4, y: cursor.y, width: Layout.contentWidth - 16, height: textHeight + 4),
            withAttributes: attr,
        )
        cursor.y += textHeight + 12
    }

    private static func formatAvgDose(_ value: Double) -> String {
        if value >= 100 {
            return value.rounded().formatted(.number.precision(.fractionLength(0)).grouping(.never).locale(PDFReportStyle.locale))
        } else if value >= 10 {
            return ((value * 10).rounded() / 10).doseFormatted(locale: PDFReportStyle.locale)
        }
        return value.doseFormatted(locale: PDFReportStyle.locale)
    }
}
