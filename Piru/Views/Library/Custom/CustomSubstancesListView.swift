import SwiftUI

struct CustomSubstancesListView: View {
    @State private var store = CustomSubstanceStore.shared
    @State private var tips = ContextualTipStore.shared

    @State private var showingForm = false
    @State private var editingSubstance: CustomSubstanceEntry?

    var body: some View {
        List {
            if !store.all.isEmpty, tips.shouldShowCustomSubstances(customCount: store.all.count) {
                Section {
                    ContextualTipBanner(
                        tip: .customSubstances,
                        onDismiss: { tips.dismiss(.customSubstances) },
                    )
                }
                .listRowBackground(CardBackground())
            }
            if store.all.isEmpty {
                ContentUnavailableView(
                    "No Custom Substances",
                    systemImage: "flask",
                    description: Text("Custom and personalized substances appear here. You can also create them from Quick Log search."),
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(store.all) { substance in
                    Button {
                        editingSubstance = substance
                    } label: {
                        HStack(spacing: Spacing.xl) {
                            Image(systemName: substance.category.icon)
                                .foregroundStyle(substance.category.labelColor)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(substance.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                if let components = substance.componentsSummary {
                                    // A combination is its components: "500 mg
                                    // Paracetamol · 30 mg Codeine" per tablet.
                                    Text("\(components) · per \(substance.unit)")
                                        .captionSecondary()
                                        .lineLimit(2)
                                } else {
                                    HStack(spacing: Spacing.sm) {
                                        Text(substance.category.displayName)
                                        Middot()
                                        Text(substance.defaultRoute.localizedName)
                                        Middot()
                                        Text(substance.unit.unitChoiceLabel)
                                    }
                                    .captionSecondary()
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .captionSecondary()
                                .accessibilityHidden(true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .onDelete { offsets in
                    store.delete(at: offsets)
                }
                .listRowBackground(CardBackground())
            }
        }
        .themedPage()
        .navigationTitle("Custom Substances")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingForm = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Custom Substance")
            }
        }
        .sheet(isPresented: $showingForm) {
            CustomSubstanceFormView()
        }
        .sheet(item: $editingSubstance) { substance in
            // A combination product is made and edited as a med's product.
            if substance.isCombination {
                MedProductEditSheet(product: substance)
            } else {
                CustomSubstanceFormView(existing: substance)
            }
        }
    }
}
