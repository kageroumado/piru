import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("Muted interaction pairs")
@MainActor
struct MutedInteractionPairsTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "piru.tests.mutedInteractions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    @Test
    func `pairKey is canonical, order-independent, and case-insensitive`() {
        #expect(
            MutedInteractionPairsStore.pairKey("Sertraline", "Tramadol")
                == MutedInteractionPairsStore.pairKey("tramadol", "SERTRALINE"),
        )
        #expect(
            MutedInteractionPairsStore.pairKey("  Lithium  ", "Ibuprofen")
                == "ibuprofen|lithium",
        )
        #expect(MutedInteractionPairsStore.pairKey("", "Caffeine").isEmpty)
    }

    @Test
    func `muting, unmuting, deduplication, and persistence work across store instances`() throws {
        let (defaults, suite) = try makeDefaults()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let store = MutedInteractionPairsStore(defaults: defaults)
        #expect(store.isEmpty)

        store.mute("Tramadol", "Sertraline")
        store.mute("sertraline", "TRAMADOL")
        #expect(store.pairs.count == 1)
        #expect(store.isMuted("Sertraline", "Tramadol"))
        #expect(store.isMuted("Tramadol", "Sertraline"))
        #expect(!store.isMuted("Sertraline", "Caffeine"))

        let reloaded = MutedInteractionPairsStore(defaults: defaults)
        #expect(reloaded.pairs.count == 1)
        #expect(reloaded.isMuted("Sertraline", "Tramadol"))

        reloaded.unmute("Sertraline", "Tramadol")
        #expect(reloaded.isEmpty)
        #expect(!reloaded.isMuted("Tramadol", "Sertraline"))

        reloaded.mute("Alcohol", "Lorazepam")
        reloaded.mute("Opioid", "Alprazolam")
        #expect(reloaded.pairs.count == 2)
        reloaded.unmuteAll()
        #expect(reloaded.isEmpty)
    }

    @Test
    func `filteringUnmuted drops muted pairs regardless of order and keeps unmuted pairs`() throws {
        let (defaults, suite) = try makeDefaults()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let store = MutedInteractionPairsStore(defaults: defaults)
        store.mute("Alcohol", "Lorazepam")

        let mutedForward = InteractionResult(
            severity: .dangerous,
            substanceA: "Alcohol",
            substanceB: "Lorazepam",
            description: "Combined respiratory depression.",
        )
        let mutedReverse = InteractionResult(
            severity: .dangerous,
            substanceA: "Lorazepam",
            substanceB: "Alcohol",
            description: "Combined respiratory depression.",
        )
        let unmuted = InteractionResult(
            severity: .unsafe,
            substanceA: "Sertraline",
            substanceB: "Tramadol",
            description: "Increased serotonergic risk.",
        )

        let kept = store.filteringUnmuted([mutedForward, mutedReverse, unmuted])
        #expect(kept == [unmuted])
    }

    @Test
    func `MyMedsModel suppresses muted recurring pairs while still blocking unmuted ones`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let (defaults, suite) = try makeDefaults()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
        let context = container.mainContext

        let med = DailyDoseItem(substance: "Alprazolam", amount: 1, unit: "mg", route: .oral)
        context.insert(med)
        try context.save()

        let activeOpioid = DoseEntry(substance: "Morphine", amount: 20, unit: "mg", route: .oral, timestamp: .now.addingTimeInterval(-1_800))
        let slot = MyMedsCard.MedSlot(
            med: DailyMedSnapshot(med),
            itemID: med.persistentModelID,
            time: nil,
            index: 0,
            state: .pending,
            satisfyingEntryID: nil,
        )

        let mutedStore = MutedInteractionPairsStore(defaults: defaults)
        let model = MyMedsModel()

        // Unmuted dangerous pair blocks logging.
        #expect(!model.mayLog(slots: [slot], at: nil, against: [activeOpioid], mutedStore: mutedStore))
        #expect(!model.interactionWarnings.isEmpty)
        model.clearPending()

        // Muting the pair in reverse order suppresses the My Meds warning.
        mutedStore.mute("Morphine", "Alprazolam")
        #expect(model.mayLog(slots: [slot], at: nil, against: [activeOpioid], mutedStore: mutedStore))
        #expect(model.interactionWarnings.isEmpty)

        // Manual Interaction Checker remains completely unmuted.
        let manual = InteractionChecker.checkBatch(["Alprazolam", "Morphine"], against: [], policy: .explore)
        #expect(!manual.isEmpty)
    }
}
