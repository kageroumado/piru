import SwiftUI
#if canImport(VisionKit) && os(iOS)
    import VisionKit
#endif

// MARK: - Staging what the nested sheets return

extension DoseTrayModel {
    /// Stage a scanned label as a complete dose — the strength read off the box
    /// pre-fills the amount, so it lands like a tapped chip. The scanned brand
    /// rides along as `productName` (canonical name stays the substance's own),
    /// exactly as a search hit does.
    func stage(scanned drug: ResolvedDrug, colorLookup: [String: P3Color]) {
        stage(
            substance: drug.canonicalName,
            route: drug.stagingRoute,
            amount: drug.stagingAmount,
            unit: drug.stagingUnit,
            tint: SubstancePalette.tint(for: drug.canonicalName, tintMap: colorLookup),
            librarySubstance: drug.substance,
            productName: drug.brandName,
        )
    }

    /// Open a draft for a substance the custom form just saved.
    func stageDraft(_ saved: EntryPrefillPayload, colorLookup: [String: P3Color]) {
        stageDraft(
            substance: saved.substance,
            route: saved.route,
            unit: saved.unit,
            tint: SubstancePalette.tint(for: saved.substance, tintMap: colorLookup),
            librarySubstance: SubstanceLibrary.lookup(saved.substance.lowercased()),
        )
    }
}

/// Whether this device can read a medication label with its camera.
enum LabelScannerSupport {
    static var isAvailable: Bool {
        #if canImport(VisionKit) && os(iOS)
            DataScannerViewController.isSupported
        #else
            false
        #endif
    }
}

// MARK: - The sheets

/// The sheets quick log stacks on itself — the custom substance form, Edit, and
/// the label scanner — with the staging that follows each. The compact dock and
/// the split layout both mount it; `searchActive` is the dock's, and the split
/// layout, whose field is always on screen, leaves it out.
struct QuickLogNestedSheets: ViewModifier {
    let tray: DoseTrayModel
    let content: QuickLogContentModel
    @Binding var searchText: String
    var searchActive: Binding<Bool>?
    @Binding var showCustomForm: Bool
    @Binding var showEditSheet: Bool
    @Binding var showScanner: Bool

    /// The substance the form saved, staged once the form is gone: staging
    /// under it would resize the dock mid-dismissal.
    @State private var savedSubstance: EntryPrefillPayload?

    func body(content host: Content) -> some View {
        host
            .sheet(isPresented: $showCustomForm, onDismiss: stageSavedSubstance) {
                CustomSubstanceFormView(initialName: searchText.trimmingCharacters(in: .whitespaces)) { saved in
                    savedSubstance = EntryPrefillPayload(
                        substance: saved.name,
                        route: saved.defaultRoute,
                        unit: saved.unit,
                    )
                }
                .quickLogSheetSize()
            }
            .sheet(isPresented: $showEditSheet) {
                QuickLogEditSheet()
                    .quickLogSheetSize()
            }
        // Full-screen for the live camera.
        #if os(iOS)
            .fullScreenCover(isPresented: $showScanner) {
                LabelScannerView(
                    onResolved: { drug in
                        withAnimation(.snappy) {
                            tray.stage(scanned: drug, colorLookup: content.cachedColorLookup)
                            endSearch()
                        }
                    },
                    onSearch: { text in
                        searchText = text
                        searchActive?.wrappedValue = true
                    },
                )
            }
        #endif
    }

    private func stageSavedSubstance() {
        guard let saved = savedSubstance else { return }
        savedSubstance = nil
        withAnimation(.snappy) {
            tray.stageDraft(saved, colorLookup: content.cachedColorLookup)
            endSearch()
        }
    }

    private func endSearch() {
        searchActive?.wrappedValue = false
        searchText = ""
    }
}

private extension View {
    /// A `List` or `Form` has no height of its own, and a macOS sheet sizes to
    /// its content, so without a frame these sheets open as a bare title bar.
    @ViewBuilder
    func quickLogSheetSize() -> some View {
        #if os(macOS)
            frame(minWidth: 460, idealWidth: 520, minHeight: 420, idealHeight: 620)
        #else
            self
        #endif
    }
}
