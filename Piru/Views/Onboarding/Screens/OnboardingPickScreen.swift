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
                    choices: search.matches.map { MedicationChoice($0, kind: kind) },
                    kind: kind,
                    query: search.query,
                    hasExactMatch: search.hasExactMatch,
                    onPick: { flow.choose($0, kind: kind) },
                    onAdd: { adding = true },
                )
            } else {
                if canScan {
                    ScanPackageCard { scanning = true }
                }
                if !starters.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        Text(StarterList.title(for: kind, region: region))
                            .sectionHeader()
                            .padding(.horizontal, Spacing.xs)
                        MedicationList(choices: starters, kind: kind) { flow.choose($0, kind: kind) }
                    }
                }
            }
        }
        .task(id: search.query) { await search.run(mode: kind == .everythingElse ? .full : .medical) }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if flow.isFollowUp {
                    Button("Later") { flow.finish() }
                } else {
                    Button("Skip") { flow.finish() }
                }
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

    /// True when the query matches a returned catalog substance's canonical
    /// name, displayed title, generic name, or alias exactly — suppressing the
    /// "+ Add" fallback row for medications already in the catalog.
    var hasExactMatch: Bool {
        Self.hasExactCatalogMatch(query: query, in: matches)
    }

    static func hasExactCatalogMatch(query: String, in matches: [SubstanceMatch]) -> Bool {
        let q = SubstanceStore.searchKey(query)
        guard !q.isEmpty else { return false }
        let compactQ = SubstanceStore.compactSearchKey(query)
        func equalsQuery(_ candidate: String) -> Bool {
            let key = SubstanceStore.searchKey(candidate)
            return key == q || (!compactQ.isEmpty && SubstanceStore.compactSearchKey(key) == compactQ)
        }
        return matches.contains { match in
            let titles = [
                match.substance.name,
                match.substance.displayTitle,
                match.substance.genericDisplayTitle,
                match.matchedAlias,
            ].compactMap(\.self)
            if titles.contains(where: equalsQuery) { return true }
            return match.substance.aliases.contains(where: equalsQuery)
        }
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
                    .accessibilityLabel(Text(prompt))
                    .accessibilityIdentifier("onboarding.medication.search")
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
                Button("Scan Package", systemImage: "barcode.viewfinder", action: onScan)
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

private struct ScanPackageCard: View {
    let action: () -> Void

    var body: some View {
        OnboardingCard {
            Button(action: action) {
                HStack(spacing: Spacing.xl) {
                    Image(systemName: "barcode.viewfinder")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Scan Package")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("Read the barcode or label on the box")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                }
                .onboardingRow(isFirst: true)
            }
            .buttonStyle(PressableCardStyle(scale: 1))
        }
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
    let hasExactMatch: Bool
    let onPick: (MedicationChoice) -> Void
    let onAdd: () -> Void

    var body: some View {
        if !choices.isEmpty {
            MedicationList(choices: choices, kind: kind, onPick: onPick)
        }
        if choices.isEmpty || !hasExactMatch {
            OnboardingCard {
                OnboardingAddRow(title: "Add “\(query.trimmingCharacters(in: .whitespaces))”", isFirst: true, action: onAdd)
            }
        }
    }
}
