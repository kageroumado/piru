import SwiftData
import SwiftUI

/// What Piru stores on this device, counted once per dose-log commit so a body
/// pass reads stored numbers instead of fetching seven tables and statting
/// the store.
@Observable
@MainActor
final class StoredCountsModel {
    struct Counts {
        var doses = 0
        var sessions = 0
        var dailyItems = 0
        var quickLogDoses = 0
        var favorites = 0
        var inventoryItems = 0
        var customColors = 0
        var storeBytes: Int64 = 0
    }

    private(set) var counts = Counts()

    func refresh(context: ModelContext) {
        func count(_ descriptor: FetchDescriptor<some PersistentModel>) -> Int {
            (try? context.fetchCount(descriptor)) ?? 0
        }
        // A color the user picked, or one still carrying its pre-class-colors
        // hex (``SubstanceColor/isLegacy``).
        let customColors = FetchDescriptor<SubstanceColor>(
            predicate: #Predicate { !$0.usesDefault || !$0.hexColor.isEmpty },
        )
        counts = Counts(
            doses: count(FetchDescriptor<DoseEntry>()),
            sessions: count(FetchDescriptor<Session>()),
            dailyItems: count(FetchDescriptor<DailyDoseItem>()),
            quickLogDoses: count(FetchDescriptor<QuickLogDose>()),
            favorites: count(FetchDescriptor<FavoriteSubstance>()),
            inventoryItems: count(FetchDescriptor<InventoryItem>()),
            customColors: count(customColors),
            // The open journal's own store, never the owner's by name.
            storeBytes: StoreRecovery.byteSize(of: ProfileDirectory.shared.storeURL(for: ProfileDirectory.shared.activeProfile)),
        )
    }
}

/// Devices & Backup ▸ This iPhone: the counts of everything Piru stores in the
/// app on this device.
struct ThisDeviceStorageView: View {
    let storage: StoredCountsModel

    var body: some View {
        List {
            if StoreLaunchState.shared.storeUnavailable {
                Section {
                    Label {
                        Text("Piru couldn't open your journal file this time, so these counts reflect temporary storage. Your saved file remains on this device, and anything logged now will be lost when Piru closes.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.cautionAccent).accessibilityHidden(true)
                    }
                    .font(.footnote)
                }
                .listRowBackground(CardBackground())
            }
            StoredCountsSection(counts: storage.counts)
        }
        .themedPage()
        .navigationTitle(ThisDevice.title)
        .inlineNavigationTitle()
    }
}

private struct StoredCountsSection: View {
    let counts: StoredCountsModel.Counts

    var body: some View {
        Section {
            CountRow(title: "Entries", count: counts.doses)
            CountRow(title: "Sessions", count: counts.sessions)
            CountRow(title: "Daily Medications", count: counts.dailyItems)
            CountRow(title: "Quick-Log Shortcuts", count: counts.quickLogDoses)
            CountRow(title: "Favorites", count: counts.favorites)
            CountRow(title: "Inventory", count: counts.inventoryItems)
            CountRow(title: "Custom Colors", count: counts.customColors)
            LabeledContent {
                Text(ByteCountFormatter.string(fromByteCount: counts.storeBytes, countStyle: .file))
                    .foregroundStyle(Theme.secondaryLabel)
            } label: {
                Text("Database Size")
            }
        }
        .listRowBackground(CardBackground())
    }
}

private struct CountRow: View {
    let title: LocalizedStringKey
    let count: Int

    var body: some View {
        LabeledContent {
            Text("\(count)").foregroundStyle(Theme.secondaryLabel)
        } label: {
            Text(title)
        }
    }
}
