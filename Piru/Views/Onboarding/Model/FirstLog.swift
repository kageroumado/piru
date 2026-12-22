import Foundation
import SwiftData

/// Commits a dose from the first run the way the quick log commits its tray:
/// the entry, its session, and the chip that offers it again next time.
@MainActor
enum FirstLog {
    @discardableResult
    static func log(_ dose: StagedDose, at time: Date?, in context: ModelContext, now: Date = .now) -> DoseEntry {
        let entry = dose.makeEntry(timestamp: min(time ?? now, now))
        DoseLogService.shared.logBatch(
            [(entry, dose.librarySubstance)],
            colors: (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? [],
            in: context,
            beforeSave: {
                QuickLogManager.record(
                    [QuickLogManager.LoggedDose(dose, amount: dose.amount)],
                    fixedOrder: UserDefaults.standard.bool(forKey: QuickLogManager.fixedOrderDefaultsKey),
                    context: context, save: false,
                )
            },
            deferredBookkeeping: { DoseNotificationManager.doseLogged(entry: entry, recentEntries: []) },
        )
        return entry
    }
}

/// A dose as the first run lists it back.
struct LoggedLine: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let detail: String
    let time: Date
    let tint: P3Color
}
