import SwiftUI

/// Lets the user rank the handful of sources that actually compete for the data
/// on a substance card (dose, duration, effects, category, mechanism). The first
/// source that has a value for a field wins it. Niche / identifier-only sources
/// aren't listed — they resolve at their bundled priority but never realistically
/// win a displayed field, so exposing them only adds noise.
///
/// Reorder-only: there's no enable/disable here. Mutations go through
/// ``SubstanceStore`` which clears its resolved-substance cache, so the rest of
/// the app sees the new order on the next lookup.
struct SourcePriorityView: View {
    @State private var states: [SubstanceStore.SourceState] = []
    @State private var showingDatabase = false

    var body: some View {
        List {
            Section {
                ForEach(Array(states.enumerated()), id: \.element.id) { index, state in
                    SourceRow(rank: index + 1, state: state)
                }
                .onMove(perform: move)
            } footer: {
                Text("When several sources report the same fact, such as a dose or a duration, Piru shows the one nearest the top. Drag to set which you trust most.")
            }
            .listRowBackground(CardBackground())

            SubstanceDatabaseRow(showingDatabase: $showingDatabase)
        }
        .themedPage()
        // Permanent edit mode: the reorder grips are always visible, and with no
        // delete/toggle the row is unmistakably about order.
        .permanentEditMode()
        .navigationTitle("Source Priority")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Reset") {
                    SubstanceStore.shared.resetSourcePriorityToDefaults()
                    reload()
                }
            }
        }
        .navigationDestination(isPresented: $showingDatabase) { SubstanceDatabaseView() }
        .onAppear(perform: reload)
    }

    private func reload() {
        states = SubstanceStore.shared.primarySourceStates()
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        states.move(fromOffsets: offsets, toOffset: destination)
        SubstanceStore.shared.setPrimarySourcePriority(orderedPrimarySlugs: states.map(\.slug))
        reload()
    }
}

/// Opens the bundled substance dataset. A button rather than a link: the list
/// stays in edit mode for the reorder grips, and edit mode keeps a row's link
/// from opening.
private struct SubstanceDatabaseRow: View {
    @Binding var showingDatabase: Bool

    var body: some View {
        Section {
            Button {
                showingDatabase = true
            } label: {
                LabeledContent {
                    Text("\(SubstanceStore.shared.count)")
                        .foregroundStyle(Theme.secondaryLabel)
                } label: {
                    Label("Substance Database", systemImage: "books.vertical")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(CardBackground())
        }
    }
}

private struct SourceRow: View {
    let rank: Int
    let state: SubstanceStore.SourceState

    var body: some View {
        HStack(spacing: 14) {
            Text("\(rank)")
                .font(.piru(.headline).monospacedDigit())
                .foregroundStyle(Theme.accent)
                .frame(width: 20, alignment: .center)
            Text(state.displayName)
                .font(.body)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(state.displayName), priority \(rank)"))
    }
}

#Preview {
    NavigationStack { SourcePriorityView() }
}
