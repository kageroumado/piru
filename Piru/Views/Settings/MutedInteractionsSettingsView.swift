import SwiftUI

/// Settings screen listing recurring medication interaction pairs muted from
/// My Meds warning sheets, with one-tap and swipe unmute.
struct MutedInteractionsSettingsView: View {
    @State private var mutedStore = MutedInteractionPairsStore.shared
    @State private var warmed = SubstanceStore.shared.isBatchCacheWarm

    var body: some View {
        List {
            if mutedStore.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Muted Warnings",
                        systemImage: "bell.slash",
                        description: Text("Pairs you silence from a My Meds interaction warning appear here so you can turn them back on."),
                    )
                }
                .listRowBackground(CardBackground())
            } else {
                Section {
                    ForEach(mutedStore.pairs) { pair in
                        MutedInteractionPairRow(
                            pair: pair,
                            warmed: warmed,
                            onUnmute: {
                                withAnimation(.snappy) {
                                    mutedStore.unmute(key: pair.key)
                                }
                            },
                        )
                    }
                } footer: {
                    Text("Muted pairs are skipped in My Meds interaction warnings. Tools ▸ Interactions always shows every known interaction.")
                        .wrappingFooter()
                }
                .listRowBackground(CardBackground())
            }
        }
        .themedPage()
        .navigationTitle("Muted Warnings")
        .largeNavigationTitle()
        .toolbar {
            if !mutedStore.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Unmute All") {
                        withAnimation(.snappy) {
                            mutedStore.unmuteAll()
                        }
                    }
                }
            }
        }
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            warmed = true
        }
    }
}

private struct MutedInteractionPairRow: View {
    let pair: MutedInteractionPairsStore.MutedPair
    let warmed: Bool
    let onUnmute: () -> Void

    var body: some View {
        let titleA = MutedInteractionPairsStore.displayTitle(for: pair.substanceA, warmed: warmed)
        let titleB = MutedInteractionPairsStore.displayTitle(for: pair.substanceB, warmed: warmed)

        HStack(spacing: Spacing.lg) {
            Text("\(titleA) + \(titleB)")
                .font(.body)
                .foregroundStyle(.primary)
            Spacer(minLength: Spacing.md)
            Button("Unmute", action: onUnmute)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.borderless)
        }
        .swipeActions(edge: .trailing) {
            Button("Unmute", action: onUnmute)
                .tint(Theme.accent)
        }
    }
}
