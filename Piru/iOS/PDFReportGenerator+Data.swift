import Foundation

// The values a report is drawn from, snapshotted on the main actor so the
// draw passes never re-enter it (``PDFReportGenerator``).
nonisolated extension PDFReportGenerator {
    struct EntrySnapshot {
        let substance: String
        /// User-facing dose title (relabel, brand product, or localized name);
        /// `nil` falls back to ``substance`` for legacy test callers.
        var displayName: String?
        /// User-facing substance-level title when a substance group mixes
        /// distinct product brands (relabel or localized canonical name).
        var substanceDisplayName: String?
        let amount: Double
        let unit: String
        let route: String
        let timestamp: Date
        let notes: String?
        /// A dose with no amount: printed as `?`, left out of the average.
        var isUnknownDose = false

        var resolvedDisplayName: String {
            displayName ?? substance
        }

        var amountDisplay: String {
            isUnknownDose ? "?" : amount.doseFormatted(locale: PDFReportStyle.locale)
        }
        /// Adherence-join fields mirroring ``MedSchedule`` —
        /// the PSID identity key plus the raw route, so the PDF's adherence
        /// table credits exactly what the in-app screen credits.
        var identityKey: String = ""
        var routeRaw: String = ""
        /// The substance this name resolves to, resolved on the main actor at
        /// snapshot-build time. Two logged names sharing one id are the same drug
        /// under two spellings, which is the whole of the duplicate check.
        var substanceID: Int64?
        /// Elimination half-life, resolved on the main actor alongside the id. The PK chart section
        /// needs it and this renderer cannot reach the store — same reason `substanceID` rides here.
        var halfLifeMinutes: Double?
        /// Per-dose plasma kinetics (including extended-release ``ProductRelease``
        /// timing when logged under a modeled ER brand), resolved on main.
        var kinetics: DoseKinetics?
        /// ``DoseEntry/combinationName``, for crediting a product med.
        var combinationName: String?
    }

    struct DailyDoseSnapshot {
        let substance: String
        /// User-facing medication title (brand product or personal relabel);
        /// `nil` falls back to ``substance``.
        var displayName: String?
        let amount: Double
        let unit: String
        let route: String
        let sortOrder: Int

        var resolvedDisplayName: String {
            displayName ?? substance
        }
        /// See ``EntrySnapshot/identityKey``.
        var identityKey: String = ""
        var routeRaw: String = ""
        /// The combination product this med names, credited by
        /// ``MedSchedule/productMatches(entryName:entryCombination:product:)``.
        var product: MedSchedule.ProductMed?
    }

    struct InteractionSnapshot {
        let severity: InteractionSeverity
        let substanceA: String
        let substanceB: String
        let description: String
        /// Drug classes resolved on the main actor at snapshot-build time —
        /// `InteractionChecker.drugClasses(for:)` is MainActor-bound, so the
        /// draw pass consumes these instead of looking classes up itself.
        let drugClassesA: [DrugClass]
        let drugClassesB: [DrugClass]
    }

    struct ReportData {
        let entries: [EntrySnapshot]
        let dailyDoseItems: [DailyDoseSnapshot]
        let interactions: [InteractionSnapshot]
        let startDate: Date
        let endDate: Date
        let notes: String
        let patientName: String
        var clinical: JournalSummary?
        var findings: [Finding] = []
        var compressedInteractions: [CompressedInteraction] = []
    }
}
