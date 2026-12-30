import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// The "Share Substance" surface: a custom sheet reached from the substance
/// screen's share button. Renders the colorful ``SubstanceShareCard`` specimen
/// image with a **detail-level** segmented picker (Minimal / Standard / Rich)
/// that re-renders the preview live, plus Copy and Share actions. Reuses the
/// same ``ShareSheetPresenter`` / ``ImageQuickLook`` infrastructure as
/// ``SessionShareSheet``. Where the card cannot be drawn as a picture (Android
/// has no offscreen renderer), the sheet shows, copies and shares the card as
/// ``SubstanceShareText``.
struct SubstanceShareSheet: View {
    let substance: Substance
    let route: SubstanceRoute?

    @State private var detail: ShareDetailLevel = .standard
    @State private var molecule: MoleculeStructure?
    @State private var reportedEffects: [ReportedEffect] = []
    @State private var mechanism: MechanismOfAction?
    @State private var monoamineProfile: MonoamineProfile?
    @State private var moleculeLoaded = false
    @State private var images: [ShareDetailLevel: PlatformImage] = [:]
    @State private var texts: [ShareDetailLevel: String] = [:]
    @State private var imageFileURL: URL?
    @State private var imageSourceView: PlatformView?
    @State private var justCopied = false
    @State private var copiedResetTask: Task<Void, Never>?

    private var currentImage: PlatformImage? {
        images[detail]
    }

    private var currentText: String? {
        texts[detail]
    }

    private var hasContent: Bool {
        currentImage != nil || currentText != nil
    }

    var body: some View {
        FittedShareSheet("Share Substance", estimatedHeight: 460) {
            VStack(spacing: Spacing.xxl) {
                detailPicker
                imageCard
                actions
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.bottom, Spacing.xxl)
        }
        .task { await loadData() }
        .onChange(of: detail) { _, _ in renderIfNeeded() }
    }

    // MARK: picker

    private var detailPicker: some View {
        Picker("Detail Level", selection: $detail) {
            ForEach(ShareDetailLevel.allCases) { level in
                Text(level.displayName).tag(level)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: image card

    private var imageCard: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(Color.primary.opacity(0.04))
                if let currentImage {
                    Image(platformImage: currentImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .padding(Spacing.lg)
                        .overlay { ZoomSourceView { imageSourceView = $0 } }
                        .overlay(alignment: .bottomTrailing) {
                            Label("Tap to view", systemImage: "arrow.up.left.and.arrow.down.right")
                                .shareHintPill(inset: Spacing.xxl)
                        }
                        .onTapGesture { openViewer() }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(Text("View substance card"))
                } else if let currentText {
                    ScrollView {
                        Text(verbatim: currentText)
                            .font(.footnote.monospacedDigit())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Spacing.xl)
                    }
                } else {
                    ProgressView().tint(Theme.accent)
                }
            }
            .frame(height: 360)
        }
    }

    // MARK: actions

    private var actions: some View {
        HStack(spacing: Spacing.lg) {
            Button { copy() } label: {
                Label(justCopied ? "Copied" : "Copy", systemImage: justCopied ? "checkmark" : "doc.on.doc")
                    .sectionLabel()
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.roundedRectangle(radius: 12))
            .tint(Theme.secondaryLabel)
            .disabled(!hasContent)

            Button { share() } label: {
                Label("Share", systemImage: "square.and.arrow.up")
                    .sectionLabel()
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 12))
            .tint(Theme.accent)
            .disabled(!hasContent)
        }
    }

    // MARK: rendering

    private func loadData() async {
        if !moleculeLoaded {
            molecule = substance.smiles != nil
                ? SubstanceStore.shared.moleculeStructure(forSubstanceName: substance.name)
                : nil
            reportedEffects = SubstanceStore.shared.reportedEffects(forSubstanceName: substance.name)
            mechanism = MechanismOfActionDatabase.resolvedMechanism(
                dbMechanism: substance.mechanismOfAction,
                category: substance.category,
            )
            monoamineProfile = MonoamineProfile.from(
                bindings: SubstanceStore.shared.bindings(forSubstanceName: substance.name),
                isSoldAsMDMA: SubstanceStore.shared.hasFlag(
                    PharmacologyParameters.Flag.missoldAsMDMA, forSubstanceName: substance.name,
                ),
            )
            moleculeLoaded = true
        }
        renderIfNeeded()
    }

    private func renderIfNeeded() {
        guard moleculeLoaded, images[detail] == nil, texts[detail] == nil else {
            refreshFileURL()
            return
        }
        let card = SubstanceShareCard(
            substance: substance, route: route, molecule: molecule,
            reportedEffects: reportedEffects, mechanism: mechanism,
            monoamineProfile: monoamineProfile, detail: detail,
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        if let image = renderer.platformImage {
            images[detail] = image
        } else {
            texts[detail] = SubstanceShareText(card).text
        }
        refreshFileURL()
    }

    /// Re-encode the current image to a temp file so QuickLook opens instantly.
    private func refreshFileURL() {
        guard let image = currentImage, let data = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("piru-\(substance.name.replacingOccurrences(of: " ", with: "-"))-\(detail.rawValue).png")
        try? data.write(to: url)
        imageFileURL = url
    }

    // MARK: actions impl

    private func openViewer() {
        if let imageFileURL {
            ImageQuickLook.present(url: imageFileURL, from: imageSourceView)
        }
    }

    private func copy() {
        if let currentImage {
            PlatformPasteboard.copy(image: currentImage)
        } else if let currentText {
            PlatformPasteboard.copy(currentText)
        } else {
            return
        }
        justCopied = true
        copiedResetTask?.cancel()
        copiedResetTask = Task(name: "Reset copied flash") {
            try? await Task.sleep(for: UITiming.copiedFlash)
            guard !Task.isCancelled else { return }
            justCopied = false
        }
    }

    private func share() {
        guard let currentImage else {
            if let currentText { ShareSheetPresenter.present([currentText]) }
            return
        }
        // Include the app link so recipients get a tappable piruapp.com
        // alongside the image (where Piru's info lives).
        var items: [Any] = [currentImage]
        if let url = URL(string: "https://piruapp.com/") { items.append(url) }
        ShareSheetPresenter.present(items)
    }
}
