import SwiftUI

/// Which medication, supplement or hormone: the usual ones, a search over the
/// catalog, the camera for the box, and a way to add what isn't there.
struct OnboardingPickScreen: View {
    @Environment(OnboardingFlow.self) private var flow
    let kind: LogKind
    @State private var search = MedicationSearch()
    @State private var scanning = false
    @State private var adding = false

    private let region: String? = .firstRunRegion

    /// Hormones come in vials, patches and gels the box reader can't read.
    private var canScan: Bool {
        LabelScannerSupport.isAvailable && kind != .hormones && kind != .everythingElse
    }

    var body: some View {
        OnboardingPage(Text(kind.pickTitle)) {
            MedicationSearchField(
                text: $search.query, prompt: kind == .medication ? "Brand or generic name" : "Search",
                startsFocused: kind == .everythingElse, onScan: canScan ? { scanning = true } : nil,
            )
            if search.isActive {
                MedicationResults(
                    choices: search.matches.map { MedicationChoice($0, kind: kind) }, kind: kind, query: search.query,
                    onPick: { flow.choose($0, kind: kind) }, onAdd: { adding = true },
                )
            } else if !starters.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text(StarterList.title(for: kind, region: region))
                        .sectionHeader()
                        .padding(.horizontal, Spacing.xs)
                    MedicationList(choices: starters, kind: kind) { flow.choose($0, kind: kind) }
                }
            }
        }
        .task(id: search.query) { await search.run(mode: kind == .everythingElse ? .full : .medical) }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Skip") { flow.finish() }
            }
        }
        .sheet(isPresented: $adding) {
            CustomSubstanceFormView(initialName: search.query.trimmingCharacters(in: .whitespaces)) { saved in
                flow.choose(
                    MedicationChoice(substance: saved.name, route: saved.defaultRoute, unit: saved.unit), kind: kind,
                )
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $scanning) {
            LabelScannerView(
                onResolved: { flow.choose(MedicationChoice($0), kind: kind) },
                onSearch: { search.query = $0 },
            )
        }
        #endif
    }

    private var starters: [MedicationChoice] {
        StarterList.choices(for: kind, region: region)
    }
}

/// The catalog search behind the field, one query at a time.
@Observable
@MainActor
final class MedicationSearch {
    var query = ""
    private(set) var matches: [SubstanceMatch] = []

    var isActive: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Runs for the query as it stands; a newer one cancels it.
    func run(mode: LibraryMode) async {
        guard isActive else {
            matches = []
            return
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let found = await SubstanceLibrary.searchMatchesAsync(query, limit: 12, mode: mode)
        guard !Task.isCancelled else { return }
        matches = found
    }
}

private struct MedicationSearchField: View {
    @Binding var text: String
    let prompt: LocalizedStringKey
    let startsFocused: Bool
    let onScan: (() -> Void)?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Spacing.lg) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($isFocused)
                if !text.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Theme.secondaryLabel)
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Spacing.xxl)
            .frame(minHeight: 48)
            .glassEffect(.regular.interactive(), in: .capsule)
            if let onScan {
                Button("Scan Label", systemImage: "text.viewfinder", action: onScan)
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .buttonStyle(.plain)
            }
        }
        .task { if startsFocused { isFocused = true } }
    }
}

private struct MedicationList: View {
    let choices: [MedicationChoice]
    let kind: LogKind
    let onPick: (MedicationChoice) -> Void

    var body: some View {
        OnboardingCard {
            ForEach(choices) { choice in
                OnboardingLinkRow(
                    title: choice.title, detail: choice.detail(for: kind),
                    tint: SubstanceColorStore.defaultTint(for: choice.substance),
                    isFirst: choice.id == choices.first?.id,
                ) { onPick(choice) }
            }
        }
    }
}

private struct MedicationResults: View {
    let choices: [MedicationChoice]
    let kind: LogKind
    let query: String
    let onPick: (MedicationChoice) -> Void
    let onAdd: () -> Void

    var body: some View {
        if !choices.isEmpty {
            MedicationList(choices: choices, kind: kind, onPick: onPick)
        }
        OnboardingCard {
            OnboardingAddRow(title: "Add “\(query)”", isFirst: true, action: onAdd)
        }
    }
}
