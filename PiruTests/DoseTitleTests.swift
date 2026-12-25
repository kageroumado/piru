import Foundation
import SwiftData
import Testing
@testable import Piru

/// D.3 — one resolver, one precedence:
/// relabel → product name → composed form title → snapshot → raw.
@Suite("Dose title")
@MainActor
struct DoseTitleTests {
    private func entry(
        _ substance: String,
        isomer: String? = nil,
        releaseForm: String? = nil,
        productName: String? = nil,
        snapshot: String? = nil,
        amount: Double = 10,
    ) -> DoseEntry {
        DoseEntry(
            substance: substance, amount: amount, unit: "mg", route: .oral,
            isomer: isomer, releaseForm: releaseForm, productName: productName,
            displayNameSnapshot: snapshot,
        )
    }

    // MARK: - The precedence

    @Test
    func `A plain dose titles from the catalog`() {
        #expect(DoseTitle.resolve(for: entry("Methylphenidate")) == "Methylphenidate")
    }

    @Test
    func `The product the user named wins over the catalog`() {
        // The payoff of the whole arc: this row said "Methylphenidate" before.
        #expect(DoseTitle.resolve(for: entry("Methylphenidate", releaseForm: "XR", productName: "Concerta")) == "Concerta")
        #expect(DoseTitle.resolve(for: entry("Lisdexamfetamine", productName: "Vyvanse")) == "Vyvanse")
    }

    @Test
    func `A picked isomer titles from the composed form`() {
        #expect(DoseTitle.resolve(for: entry("Ketamine", isomer: "S")) == "Esketamine")
        #expect(DoseTitle.resolve(for: entry("Methylphenidate", isomer: "D")) == "Dexmethylphenidate")
    }

    @Test
    func `A recovered release form titles from the composed form`() {
        // No product name (a backfilled dose), but the facet survives.
        #expect(DoseTitle.resolve(for: entry("Methylphenidate", releaseForm: "XR")) == "Methylphenidate XR")
    }

    @Test
    func `Both axes compose`() {
        #expect(DoseTitle.resolve(for: entry("Methylphenidate", isomer: "D", releaseForm: "XR")) == "Dexmethylphenidate XR")
    }

    @Test
    func `Depot composes its prose, not its code`() {
        #expect(DoseTitle.resolve(for: entry("Aripiprazole", releaseForm: "DEP")) == "Aripiprazole Depot")
    }

    @Test
    func `An unresolvable dose keeps its raw string`() {
        // Never-drop. A typo, a deleted custom, a substance the catalog forgot.
        #expect(DoseTitle.resolve(for: entry("Blorbotropin")) == "Blorbotropin")
    }

    @Test
    func `An unresolvable dose prefers its snapshot to its raw string`() {
        #expect(DoseTitle.resolve(for: entry("Blorbotropin", snapshot: "Blorbotropin XR")) == "Blorbotropin XR")
    }

    @Test
    func `A resolvable dose ignores a stale snapshot`() {
        // In-app the snapshot is a fallback, not the source — it is canonical and
        // un-relabeled, so rendering it ahead of the live derive would regress
        // both regionalization and relabels.
        #expect(DoseTitle.resolve(for: entry("Methylphenidate", snapshot: "Something Stale")) == "Methylphenidate")
    }

    @Test
    func `An empty product name is not a title`() {
        #expect(DoseTitle.resolve(for: entry("Methylphenidate", productName: "   ")) == "Methylphenidate")
    }

    @Test
    func `The plain-fields resolver answers as the entry resolver does`() {
        let cases: [DoseEntry] = [
            entry("Methylphenidate"),
            entry("Methylphenidate", releaseForm: "XR", productName: "Concerta"),
            entry("Methylphenidate", isomer: "d"),
            entry("Methylphenidate", releaseForm: "XR"),
            entry("NotARealSubstance", snapshot: "Snapshot Name"),
        ]
        for dose in cases {
            let plain = DoseTitle.resolve(
                substance: dose.substance, productName: dose.productName,
                namesForm: dose.namesAForm, isomer: dose.isomer, releaseForm: dose.releaseForm,
                saltForm: dose.saltForm, snapshot: dose.displayNameSnapshot,
            )
            #expect(plain == DoseTitle.resolve(for: dose))
        }
    }

    // MARK: - The snapshot writers agree

    @Test
    func `Every writer composes the same snapshot`() {
        // The writers disagreed: live log paths snapshotted only the isomer's name
        // (nil for the racemic case), the backfill the full composed title. Same
        // dose, different snapshot depending on how it arrived.
        #expect(DoseTitle.snapshot(canonicalName: "Methylphenidate", isomer: nil, releaseForm: "XR") == "Methylphenidate XR")
        #expect(DoseTitle.snapshot(canonicalName: "Methylphenidate", isomer: "D", releaseForm: "XR") == "Dexmethylphenidate XR")
        #expect(DoseTitle.snapshot(canonicalName: "Methylphenidate", isomer: nil, releaseForm: nil) == "Methylphenidate")
        #expect(DoseTitle.snapshot(canonicalName: "Blorbotropin", isomer: nil, releaseForm: nil) == nil)
    }

    @Test
    func `A staged Concerta snapshots its composed title, not nil`() {
        // `isomerDisplayName` must answer for the racemic case, or a newly logged
        // Concerta snapshots nothing while a backfilled one gets "Methylphenidate XR".
        let staged = StagedDose(
            substanceName: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            productName: "Concerta",
        )
        #expect(staged.displayNameSnapshot == "Methylphenidate XR")
    }

    @Test
    func `The snapshot stays canonical, never regionalized`() {
        // It must be a locale-stable anchor: `RegionalSubstanceName` keys on a
        // canonical substance name, so a regionalized snapshot could never be
        // resolved back (and "Methylphenidate XR" is not a canonical name at all).
        #expect(DoseTitle.snapshot(canonicalName: "Acetaminophen", isomer: nil, releaseForm: nil) == "Acetaminophen")
    }

    // MARK: - Dose level agrees with itself (D.3.4)

    @Test
    func `Dose level classifies against the isomer's ladder`() {
        // 15 mg is "light" on the D ladder (dose.wiki: light 10–20, common 20–30)
        // and "common" on racemic methylphenidate's (dose.wiki: common
        // 15–35). The row read the racemic ladder while the staged editor and edit
        // mode read the D one, so the same dose was labelled differently in three
        // places and visibly flipped on Edit/Cancel. Methylphenidate is schedule II,
        // so the only D ladder that ships is the recreational one — the curated
        // 5–10 mg Focalin ladder is therapeutic and stripped at build.
        let dex = DayEntryCore.make(from: [entry("Methylphenidate", isomer: "D", amount: 15)])
        #expect(dex.first?.doseLevel == .light)

        let racemic = DayEntryCore.make(from: [entry("Methylphenidate", amount: 15)])
        #expect(racemic.first?.doseLevel == .common, "the same 15 mg is a common racemic dose")
    }

    @Test
    func `Dose level for the racemic dose is unchanged`() {
        // 10 mg sits inside the light band of racemic methylphenidate's preferred
        // (dose.wiki) ladder — light 5–15, common 15–35. The point of this test is
        // that racemic reads its OWN ladder (not the D isomer's).
        let cores = DayEntryCore.make(from: [entry("Methylphenidate")])
        #expect(cores.first?.doseLevel == .light, "10 mg is light on the racemic 5–15 band")
    }

    // MARK: - The derive layer

    @Test
    func `A row takes its title from the resolver and its color from the canonical name`() {
        // The color key must stay canonical: a Concerta row titles "Concerta" but
        // has to take Methylphenidate's color, or one substance renders in two
        // colors depending on what it was called.
        let cores = DayEntryCore.make(from: [entry("Methylphenidate", releaseForm: "XR", productName: "Concerta")])
        #expect(cores.first?.displayName == "Concerta")
        #expect(cores.first?.substanceKey == "methylphenidate")
    }

    @Test
    func `An unmodeled dose gets no rail`() {
        // `totalMinutes` nil ⇒ EntryRowView omits the elimination rail and its
        // countdown, matching the graph, which marks rather than draws it. A bare XR
        // naming no known product is the unmodeled case (a *named* Concerta
        // carries its authored envelope — see below).
        let cores = DayEntryCore.make(from: [entry("Methylphenidate", releaseForm: "XR")])
        #expect(cores.first?.totalMinutes == nil)
    }

    @Test
    func `A named ER product gets a rail of its own length`() {
        // Concerta resolves its ~12 h product-duration envelope, so the row draws a
        // rail — far longer than methylphenidate IR's ~3–5 h (adhd-audience-fit).
        let cores = DayEntryCore.make(from: [entry("Methylphenidate", releaseForm: "XR", productName: "Concerta")])
        #expect((cores.first?.totalMinutes ?? 0) >= 600)
    }

    @Test
    func `A modeled dose keeps its rail`() {
        let cores = DayEntryCore.make(from: [entry("Methylphenidate")])
        #expect((cores.first?.totalMinutes ?? 0) > 0)
    }

    // MARK: - Mirrored linked journal rows (F256)

    @Test
    func `Reader's mirrored journal displays product names instead of canonical snapshots`() {
        let me = UUID()
        let concerta = entry(
            "Methylphenidate", releaseForm: "XR", productName: "Concerta",
            snapshot: "Methylphenidate XR", amount: 36,
        )
        let crushed = entry(
            "Methylphenidate", releaseForm: "IR", productName: "Concerta",
            snapshot: "Methylphenidate", amount: 18,
        )
        let generic = entry(
            "Methylphenidate", releaseForm: "XR", productName: nil,
            snapshot: "Methylphenidate XR", amount: 20,
        )
        let unknown = DoseEntry(
            substance: "Lisdexamfetamine", amount: 0, unit: "mg",
            productName: "Vyvanse", displayNameSnapshot: "Lisdexamfetamine",
            timestamp: .now, isUnknownDose: true,
        )

        let rows = LinkedJournalModel.makeRows(from: [concerta, crushed, generic, unknown], authoredBy: me)
        #expect(rows.map(\.substance) == ["Concerta", "Concerta · crushed", "Methylphenidate XR", "Vyvanse"])
        #expect(rows[0].amount == "36 mg")
        #expect(rows[3].amount == "?")
    }

    @Test
    func `Syncing a DoseEntry to a reader's mirror preserves productName end to end`() throws {
        let schema = Schema(PiruSchema.models)
        let sourceContainer = try ModelContainer(
            for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let mirrorContainer = try ModelContainer(
            for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let sourceContext = ModelContext(sourceContainer)
        let mirrorContext = ModelContext(mirrorContainer)

        let dose = DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            releaseForm: "XR", productName: "Concerta",
            displayNameSnapshot: "Methylphenidate XR", timestamp: Date(timeIntervalSince1970: 1_800_000_000),
        )
        sourceContext.insert(dose)
        try sourceContext.save()

        let observed = try SyncStore(context: sourceContext).observe([dose.syncKey])
        let values = try #require(observed[dose.syncKey] ?? nil)
        var replica = SyncReplica(journal: UUID(), device: SyncDeviceID(UUID()))
        _ = try SyncStore(context: mirrorContext).applyWithoutSaving([.create(dose.syncKey, values)], to: &replica)
        try mirrorContext.save()

        let mirrored = try mirrorContext.fetch(FetchDescriptor<DoseEntry>())
        let mirroredDose = try #require(mirrored.first)
        #expect(mirroredDose.productName == "Concerta")
        #expect(mirroredDose.displayNameSnapshot == "Methylphenidate XR")
        let rows = LinkedJournalModel.makeRows(from: mirrored, authoredBy: UUID())
        #expect(rows.first?.substance == "Concerta")
    }
}
