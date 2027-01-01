import Foundation
import SwiftData

/// What every in-app write of a dose or a scheduled med does to the row before
/// its save: an ester typed into the name moves onto its ester facet
/// (``EsterIdentityBackfillMigration/stampIdentity(on:)``), then the substance
/// it names gets its color row (``SubstanceColorStore/ensureRow(for:existing:in:)``).
/// Because the app's own writes keep both, the launch passes that repair them
/// (`substanceColorMint`, `esterIdentityBackfill`) run only after rows arrive
/// from elsewhere (``LaunchPassGate/Source/arrivals``).
///
/// A linked journal's colors are the sharer's, so a write there mints none.
@MainActor
enum NamedRowWrite {
    /// Prepares `entry` against `colors`, the caller's snapshot of the color
    /// table; a row minted here is appended to it. `mintsColor` is false in a
    /// linked journal.
    static func prepare(_ entry: DoseEntry, colors: inout [SubstanceColor], mintsColor: Bool, in context: ModelContext) {
        EsterIdentityBackfillMigration.stampIdentity(on: entry)
        guard mintsColor, let row = SubstanceColorStore.ensureRow(for: entry.substance, existing: colors, in: context) else { return }
        colors.append(row)
    }

    /// Prepares `entry` for a write that holds no snapshot of the color table.
    static func prepare(_ entry: DoseEntry, in context: ModelContext) {
        EsterIdentityBackfillMigration.stampIdentity(on: entry)
        mintColor(for: entry.substance, in: context)
    }

    /// Prepares a scheduled med.
    static func prepare(_ item: DailyDoseItem, in context: ModelContext) {
        EsterIdentityBackfillMigration.stampIdentity(on: item)
        mintColor(for: item.substance, in: context)
    }

    private static func mintColor(for name: String, in context: ModelContext) {
        guard !JournalEditor.of().isLinked else { return }
        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        SubstanceColorStore.ensureRow(for: name, existing: colors, in: context)
    }
}
