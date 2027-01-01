import SwiftUI

/// The bundled substance dataset: how many substances ship, opened from
/// Source Priority. Attribution and licenses for the same sources are listed
/// in ``AboutView``.
struct SubstanceDatabaseView: View {
    var body: some View {
        List {
            Group {
                Section {
                    LabeledContent("Substances", value: "\(SubstanceStore.shared.count)")
                } footer: {
                    Text("All substance data is included in the app.")
                        .wrappingFooter()
                }

                Section {
                    EmptyView()
                } footer: {
                    Text("Data from published literature, product labels, and community databases, provided as is and without warranty. Not medical advice.")
                        .wrappingFooter()
                }
            }
            .listRowBackground(CardBackground())
        }
        .themedPage()
        .navigationTitle("Substance Database")
        .inlineNavigationTitle()
    }
}
