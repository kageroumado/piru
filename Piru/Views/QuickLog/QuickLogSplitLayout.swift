import SwiftUI
#if canImport(UIKit)
    import VisionKit
#endif

// MARK: - Split Layout (iPad, iPhone Duo Open, macOS)

/// The Log screen on wide surfaces (macOS, iPad regular width, unfolded iPhone Duo):
/// two panes side by side — the picker (search, box scanner, meds, favorites and
/// recents) beside the staged tray and its Record button.
///
/// Compact widths layer a detented dock over a single-column card list; wide
/// surfaces have room for both surfaces at once, and on iPhone Duo `ArrangementView`
/// aligns the split with the fold automatically. State, data loading, and commit
/// stay on `QuickLogView`; this view owns only the two-pane layout and the nested
/// sheets the compact dock would otherwise host.
struct QuickLogSplitLayout: View {
    var tray: DoseTrayModel
    var content: QuickLogContentModel
    @Binding var searchText: String
    @Binding var showCustomForm: Bool
    @Binding var showEditSheet: Bool
    @Binding var showScanner: Bool
    let onCommit: () -> Void

    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory

    #if os(macOS)
        @State private var confirmingDiscard = false
    #endif
    @State private var pendingCustomPrefill: EntryPrefillPayload?

    var body: some View {
        splitContent
        #if os(macOS)
            .frame(
                minWidth: Metrics.pickerMinWidth + Metrics.trayWidth,
                idealWidth: Metrics.idealWidth,
                minHeight: Metrics.minHeight,
                idealHeight: Metrics.idealHeight,
            )
        #endif
            .skinBackdrop()
            .navigationTitle("Log")
        #if os(iOS)
            .inlineNavigationTitle()
        #endif
            .toolbar {
                #if os(macOS)
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: close)
                    }
                    // Routines and favorites are the owner's own journals' to keep, never a linked
                    // profile's.
                    if !directory.showsLinkedProfile {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Edit") {
                                showEditSheet = true
                            }
                            .accessibilityLabel("Edit routines and favorites")
                        }
                    }
                #else
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(discardTitle: tray.isEmpty ? nil : "Discard Entries") {
                            navigator.dismiss()
                        }
                    }
                    if !directory.showsLinkedProfile {
                        ToolbarItem(placement: .platformTopBarTrailing) {
                            Button("Edit") {
                                showEditSheet = true
                            }
                            .accessibilityLabel("Edit routines and favorites")
                        }
                    }
                #endif
            }
        #if os(macOS)
            .confirmationDialog("Discard Entries", isPresented: $confirmingDiscard) {
                Button("Discard Entries", role: .destructive) {
                    navigator.dismiss()
                }
            }
        #endif
            .sheet(isPresented: $showCustomForm, onDismiss: onCustomFormDismiss) {
                CustomSubstanceFormView(initialName: searchText.trimmingCharacters(in: .whitespaces)) { saved in
                    pendingCustomPrefill = EntryPrefillPayload(
                        substance: saved.name,
                        route: saved.defaultRoute,
                        unit: saved.unit,
                    )
                }
                .splitSheetSize()
            }
            .sheet(isPresented: $showEditSheet) {
                QuickLogEditSheet()
                    .splitSheetSize()
            }
        #if os(iOS)
            .fullScreenCover(isPresented: $showScanner) {
                LabelScannerView(
                    onResolved: stageScanned,
                    onSearch: { text in
                        searchText = text
                    },
                )
            }
        #endif
            // Navigator sheets launched from quick log (Manage Routines, Edit
            // Routine…) stack here when no compact dock sheet is mounted.
            .hostsNestedNavigatorSheets(navigator)
    }

    @ViewBuilder
    private var splitContent: some View {
        #if os(iOS)
            HStack(spacing: 0) {
                pickerPane
                    .frame(minWidth: Metrics.iosPickerMinWidth, maxWidth: .infinity)
                Divider()
                trayPane
                    .containerRelativeFrame(.horizontal) { width, _ in
                        // Under 700 pt (unfolded iPhone Duo portrait), split 50/50 so
                        // the divider aligns with the center fold; on wider iPads give
                        // the card list the wider leading column.
                        if width < 700 {
                            return (width * 0.5).rounded()
                        }
                        return min(max((width * 0.44).rounded(), Metrics.iosTrayMinWidth), Metrics.iosTrayMaxWidth)
                    }
            }
        #else
            HStack(spacing: 0) {
                pickerPane
                    .frame(minWidth: Metrics.pickerMinWidth, maxWidth: .infinity)
                Divider()
                trayPane
                    .frame(width: Metrics.trayWidth)
            }
        #endif
    }

    private var pickerPane: some View {
        QuickLogSplitPicker(
            tray: tray,
            content: content,
            searchText: $searchText,
            onScan: scanAction,
            onCreateCustom: { showCustomForm = true },
        )
    }

    private var trayPane: some View {
        QuickLogSplitTray(tray: tray, content: content, onCommit: onCommit)
    }

    private var scanAction: (() -> Void)? {
        #if canImport(UIKit)
            DataScannerViewController.isSupported ? { showScanner = true } : nil
        #else
            nil
        #endif
    }

    #if os(macOS)
        /// Staged doses are work in progress, so leaving with any asks first.
        private func close() {
            if tray.isEmpty {
                navigator.dismiss()
            } else {
                confirmingDiscard = true
            }
        }
    #endif

    #if os(iOS)
        private func stageScanned(_ resolved: ResolvedDrug) {
            withAnimation(.snappy) {
                tray.stage(
                    substance: resolved.canonicalName,
                    route: resolved.stagingRoute,
                    amount: resolved.stagingAmount,
                    unit: resolved.stagingUnit,
                    tint: SubstancePalette.tint(for: resolved.canonicalName, tintMap: content.cachedColorLookup),
                    librarySubstance: resolved.substance,
                    productName: resolved.brandName,
                )
                searchText = ""
            }
        }
    #endif

    private func onCustomFormDismiss() {
        guard let prefill = pendingCustomPrefill else { return }
        pendingCustomPrefill = nil
        withAnimation(.snappy) {
            tray.stageDraft(
                substance: prefill.substance,
                route: prefill.route,
                unit: prefill.unit,
                tint: SubstancePalette.tint(for: prefill.substance, tintMap: content.cachedColorLookup),
                librarySubstance: SubstanceLibrary.lookup(prefill.substance.lowercased()),
            )
            searchText = ""
        }
    }

    private enum Metrics {
        static let pickerMinWidth: CGFloat = 380
        static let iosPickerMinWidth: CGFloat = 300
        static let iosTrayMinWidth: CGFloat = 300
        static let iosTrayMaxWidth: CGFloat = 440
        static let trayWidth: CGFloat = 380
        static let idealWidth: CGFloat = 880
        static let minHeight: CGFloat = 420
        static let idealHeight: CGFloat = 680
    }
}

private extension View {
    /// A `List` or `Form` has no height of its own, and a macOS sheet sizes to
    /// its content, so without a frame these sheets open as a bare title bar.
    @ViewBuilder
    func splitSheetSize() -> some View {
        #if os(macOS)
            frame(minWidth: 460, idealWidth: 520, minHeight: 420, idealHeight: 620)
        #else
            self
        #endif
    }
}

// MARK: - Picker Pane

/// The leading pane: the search field (with integrated box scanner on iOS) over
/// either the card list (meds, favorites, recents) or ranked search results.
private struct QuickLogSplitPicker: View {
    var tray: DoseTrayModel
    @Bindable var content: QuickLogContentModel
    @Binding var searchText: String
    var onScan: (() -> Void)?
    let onCreateCustom: () -> Void

    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            DockSearchBar(
                searchText: $searchText,
                searchActive: false,
                searchFocused: $searchFocused,
                onScan: onScan.map { scan in
                    {
                        searchFocused = false
                        scan()
                    }
                },
                onCancel: { searchText = "" },
            )
            .padding(.horizontal, Spacing.xxl)
            .padding(.top, Spacing.xl)
            .padding(.bottom, Spacing.md)

            ScrollView {
                if searchText.isEmpty {
                    QuickLogCardList(content: content, tray: tray)
                } else {
                    DockMiddleContent(
                        isBare: false,
                        searchActive: true,
                        searchText: searchText,
                        tray: tray,
                        content: content,
                        families: content.browseFamilies,
                        selectedFamilyID: $content.selectedFamilyID,
                        browseResults: $content.browseResults,
                        unrevealedItemIDs: [],
                        awaitingBareCollapse: false,
                        showsStagedBasket: false,
                        onCreateCustom: onCreateCustom,
                        onDidStage: finishStagingFromSearch,
                    )
                }
            }
            .contentMargins(.horizontal, Spacing.xxl, for: .scrollContent)
            .contentMargins(.bottom, Spacing.xl, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
        }
        #if os(macOS)
        .onKeyPress(.escape) {
            guard !searchText.isEmpty else { return .ignored }
            searchText = ""
            return .handled
        }
        #endif
    }

    /// A hit was staged: clear the query so the cards return, and open the
    /// newly staged row's editor.
    private func finishStagingFromSearch() {
        if let newest = tray.staged.last {
            tray.expandedItemIDs = [newest.id]
        }
        withAnimation(.snappy) { searchText = "" }
    }
}

// MARK: - Tray Pane

/// The trailing pane: the staged doses, expanding one editor inline at a time,
/// over the warnings, the When/Food/Location/Tags chips, and the Record button.
private struct QuickLogSplitTray: View {
    var tray: DoseTrayModel
    var content: QuickLogContentModel
    let onCommit: () -> Void

    var body: some View {
        if tray.isEmpty {
            ContentUnavailableView(
                "Nothing Staged",
                systemImage: "tray",
                description: Text("Choose a dose on the left, or search for a substance."),
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                TrayStagedListCard(model: tray)
            }
            .contentMargins(Spacing.xl, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaBar(edge: .bottom) {
                TrayCommitBar(model: tray, content: content, onCommit: onCommit)
                #if os(macOS)
                    // The When/Location chips are menus: AppKit would draw its
                    // own bezel and chevron around the chip's capsule.
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                #endif
                    .padding(Spacing.xl)
            }
        }
    }
}
