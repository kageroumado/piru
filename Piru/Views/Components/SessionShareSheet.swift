import PDFKit
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

/// The consolidated "Share Session" surface: one custom sheet reached from the
/// session screen's share button, a session card's Share Report and Help. Offers
/// a session **Image** (always), a current-state **PDF**, and current-state
/// **Markdown** (both only while a session is active) — each with a rasterized
/// preview plus quick Copy and full Share — the trip report when the session has
/// notes, the sealed file for paired people when the host can send one, and the session's
/// public web link where the journal is the owner's own (``PublicLinkCard``).
struct SessionShareSheet: View {
    let title: String
    let dateText: String
    let entries: [DoseEntry]
    let colors: [SubstanceColor]
    let stackRedoses: Bool
    /// Per-dose heart-rate responses, so the image carries the same HR chips the rows
    /// on screen do. Handed in rather than read here: HealthKit access belongs to the
    /// session screen, and an empty map simply renders rows without chips.
    var doseHR: [UUID: DoseHRResponse] = [:]
    /// The session itself, for the trip report (its notes). Nil from hosts that
    /// have only entries (Help).
    var session: Session?
    /// Sends the session to paired people as a sealed file (``ShareSessionView``). The host
    /// closes this sheet and presents that one; nil hides the card, for hosts with no session
    /// of the owner's to send.
    var onSendToPeople: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.profileDirectory) private var directory

    @State private var image: PlatformImage?
    @State private var pdfData: Data?
    @State private var pdfThumbnail: PlatformImage?
    @State private var markdown: String?
    /// The trip report, when the session has notes.
    @State private var tripReport: String?
    @State private var preparing = true
    @State private var justCopied: CopyTarget?
    @State private var copiedResetTask: Task<Void, Never>?
    /// A transparent view over the image thumbnail — the source of QuickLook's
    /// zoom transition.
    @State private var imageSourceView: PlatformView?
    /// The image pre-encoded to a file during `prepare()`, so opening the viewer
    /// is instant (no on-tap PNG encode).
    @State private var imageFileURL: URL?

    private enum CopyTarget: Equatable { case image, pdf, markdown, tripReport }

    var body: some View {
        FittedShareSheet("Share Session", estimatedHeight: 420) {
            VStack(spacing: 14) {
                imageCard
                if markdown != nil {
                    HStack(alignment: .top, spacing: 14) {
                        pdfCard
                        markdownCard
                    }
                }
                if let onSendToPeople {
                    peopleCard(onSendToPeople)
                }
                if let session, PublicShareService.isOffered(for: session.id, directory: directory) {
                    PublicLinkCard(session: session)
                }
                if tripReport != nil {
                    tripReportCard
                }
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.bottom, Spacing.xxl)
        }
        .task { await prepare() }
    }

    // MARK: Prepare

    @MainActor
    private func prepare() async {
        let rendered = SessionShareImage.render(
            title: title, dateText: dateText, entries: entries,
            colors: colors, stackRedoses: stackRedoses, scheme: colorScheme, doseHR: doseHR,
        )
        image = rendered
        // Pre-encode the image to a file off the main actor so tapping the
        // thumbnail opens QuickLook instantly — the ~@3x PNG encode is the lag,
        // not QuickLook itself.
        if let rendered {
            imageFileURL = await Self.writePNG(rendered)
        }
        if let export = SessionStateExport.build(from: entries, colors: colors, notes: session?.orderedNotes ?? []) {
            #if canImport(UIKit)
                let data = SessionReportPDF.render(export)
                pdfData = data
                pdfThumbnail = PDFDocument(data: data)?.page(at: 0)?
                    .thumbnail(of: CGSize(width: 612, height: 792), for: .mediaBox)
            #endif
            markdown = export.markdown()
        }
        if let session {
            let report = TripReport.build(session: session)
            if !report.isEmpty { tripReport = report.markdown() }
        }
        preparing = false
    }

    /// The image as a PNG in the temporary directory, or `nil` when it could not
    /// be encoded or written.
    @concurrent
    private nonisolated static func writePNG(_ image: PlatformImage) async -> URL? {
        guard let data = image.pngData() else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "piru-session-image.png")
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    // MARK: Cards

    private var imageCard: some View {
        artifactCard(icon: "photo", title: "Session Image", subtitle: "Image") {
            preview(image, contentMode: .fill)
                .contentShape(.rect)
                .overlay { ZoomSourceView { imageSourceView = $0 } }
                .overlay(alignment: .bottomTrailing) {
                    if image != nil {
                        Label("Tap to edit", systemImage: "pencil.tip.crop.circle")
                            .shareHintPill(inset: Spacing.md)
                    }
                }
                .onTapGesture { openImageViewer() }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(Text("View session image"))
        } actions: {
            actionButton(copyLabel(.image), icon: copyIcon(.image)) { copyImage() }.disabled(image == nil)
            actionButton("Share", icon: "square.and.arrow.up", prominent: true) { share(image) }.disabled(image == nil)
        }
    }

    private var pdfCard: some View {
        artifactCard(icon: "doc.richtext", title: "Session Report", subtitle: "PDF", previewHeight: 120) {
            preview(pdfThumbnail, contentMode: .fill, background: .white)
        } actions: {
            actionButton(copyLabel(.pdf), icon: copyIcon(.pdf), showIcon: false) { copyPDF() }.disabled(pdfData == nil)
            actionButton("Share", icon: "square.and.arrow.up", prominent: true, showIcon: false) { sharePDF() }.disabled(pdfData == nil)
        }
    }

    private var markdownCard: some View {
        artifactCard(icon: "curlybraces", title: "Session Data", subtitle: "Markdown", previewHeight: 120) {
            markdownPreview(markdown)
        } actions: {
            actionButton(copyLabel(.markdown), icon: copyIcon(.markdown), showIcon: false) { copyMarkdown() }.disabled(markdown == nil)
            actionButton("Share", icon: "square.and.arrow.up", prominent: true, showIcon: false) { shareMarkdown() }.disabled(markdown == nil)
        }
    }

    private var tripReportCard: some View {
        artifactCard(icon: "quote.opening", title: "Trip Report", subtitle: "Markdown, notes with T+ timestamps", previewHeight: 120) {
            markdownPreview(tripReport)
        } actions: {
            VStack(spacing: Spacing.md) {
                HStack(spacing: Spacing.md) {
                    actionButton(copyLabel(.tripReport), icon: copyIcon(.tripReport)) { copyTripReport() }.disabled(tripReport == nil)
                    actionButton("Share", icon: "square.and.arrow.up", prominent: true) { shareTripReport() }.disabled(tripReport == nil)
                }
                if let session {
                    DoseWikiSendButton(session: session)
                }
            }
        }
    }

    /// The sealed file for paired people: nothing to preview, so a title row and one action.
    private func peopleCard(_ send: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "person.2").font(.subheadline).foregroundStyle(Theme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Piru Session").sectionLabel()
                    Text("Encrypted end to end").captionSecondary()
                }
                Spacer(minLength: 0)
            }
            actionButton("Share With…", icon: "person.2.badge.plus", prominent: true, action: send)
        }
        .padding(14)
        .background { cardShape.fill(.thickMaterial) }
    }

    // MARK: Card scaffold

    /// The card shape — concentric with the sheet's rounded corners (falling back
    /// to a 22pt minimum away from them), so cards nest inside the sheet.
    private var cardShape: ConcentricRectangle {
        ConcentricRectangle(corners: .concentric(minimum: 22), isUniform: true)
    }

    /// The preview shape — concentric inside the card (min 12pt).
    private var previewShape: ConcentricRectangle {
        ConcentricRectangle(corners: .concentric(minimum: 12), isUniform: true)
    }

    private func artifactCard(icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey, previewHeight: CGFloat = 150, @ViewBuilder preview: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            preview()
                .frame(maxWidth: .infinity)
                .frame(height: previewHeight)
                .clipShape(previewShape)
                .overlay(previewShape.stroke(Color.primary.opacity(Theme.Opacity.hairline), lineWidth: 1))
            HStack(spacing: Spacing.md) {
                Image(systemName: icon).font(.subheadline).foregroundStyle(Theme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).sectionLabel()
                    Text(subtitle).captionSecondary()
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Spacing.md) { actions() }
        }
        .padding(14)
        .background { cardShape.fill(.thickMaterial) }
    }

    /// A top-cropped raster preview (image / PDF page), a spinner while loading, or
    /// "Unavailable" once preparing ends without one: Android renders neither.
    private func preview(_ platformImage: PlatformImage?, contentMode: ContentMode, background: Color = Color.primary.opacity(0.03)) -> some View {
        let unavailable = platformImage == nil && !preparing
        return Rectangle()
            .fill(unavailable ? Color.primary.opacity(0.03) : background)
            .overlay(alignment: .top) {
                if let platformImage {
                    Image(platformImage: platformImage).resizable().aspectRatio(contentMode: contentMode).accessibilityHidden(true)
                } else if preparing {
                    ProgressView().tint(Theme.accent)
                }
            }
            .overlay {
                if unavailable {
                    Text("Unavailable").captionSecondary()
                }
            }
    }

    /// The Markdown export previewed as a monospace snippet on a light "paper"
    /// ground (like the PDF page preview), so it reads as a document regardless
    /// of the sheet's theme.
    private func markdownPreview(_ text: String?) -> some View {
        Rectangle()
            .fill(Color(white: 0.96))
            .overlay(alignment: .topLeading) {
                if let text {
                    Text(text)
                        .font(.system(size: 6, design: .monospaced))
                        .foregroundStyle(Color(white: 0.15))
                        .lineLimit(nil)
                        .multilineTextAlignment(.leading)
                        .padding(Spacing.md)
                } else {
                    ProgressView().tint(Theme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    // MARK: Buttons

    private func actionButton(_ label: LocalizedStringKey, icon: String, prominent: Bool = false, showIcon: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if showIcon {
                    Label(label, systemImage: icon)
                } else {
                    Text(label)
                }
            }
            .sectionLabel()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 10))
        .tint(prominent ? Theme.accent : Theme.secondaryLabel)
    }

    private func copyLabel(_ target: CopyTarget) -> LocalizedStringKey {
        justCopied == target ? "Copied" : "Copy"
    }
    private func copyIcon(_ target: CopyTarget) -> String {
        justCopied == target ? "checkmark" : "doc.on.doc"
    }

    private func flashCopied(_ target: CopyTarget) {
        justCopied = target
        copiedResetTask?.cancel()
        copiedResetTask = Task(name: "Reset copied flash") {
            try? await Task.sleep(for: UITiming.copiedFlash)
            guard !Task.isCancelled else { return }
            justCopied = nil
        }
    }

    // MARK: Actions

    /// Open the session image full-screen in the system QuickLook viewer — which
    /// brings Markup (annotate/crop), rotate, share and print for free — zooming
    /// out of the tapped thumbnail.
    private func openImageViewer() {
        // Use the pre-encoded file; fall back to an on-the-spot encode only if the
        // user taps before `prepare()` finished writing it.
        if let imageFileURL {
            ImageQuickLook.present(url: imageFileURL, from: imageSourceView)
        } else if let image, let data = image.pngData(), let url = write(data, ext: "png") {
            ImageQuickLook.present(url: url, from: imageSourceView)
        }
    }

    private func copyImage() {
        guard let image else { return }
        PlatformPasteboard.copy(image: image)
        flashCopied(.image)
    }

    private func copyPDF() {
        guard let pdfData else { return }
        PlatformPasteboard.copy(data: pdfData, type: UTType.pdf.identifier)
        flashCopied(.pdf)
    }

    private func copyMarkdown() {
        guard let markdown else { return }
        PlatformPasteboard.copy(markdown)
        flashCopied(.markdown)
    }

    private func copyTripReport() {
        guard let tripReport else { return }
        PlatformPasteboard.copy(tripReport)
        flashCopied(.tripReport)
    }

    private func shareTripReport() {
        guard let tripReport, let url = write(Data(tripReport.utf8), ext: "md", stem: "piru-trip-report") else { return }
        ShareSheetPresenter.present([url])
    }

    private func share(_ image: PlatformImage?) {
        guard let image else { return }
        ShareSheetPresenter.present([image])
    }

    private func sharePDF() {
        guard let pdfData, let url = write(pdfData, ext: "pdf") else { return }
        ShareSheetPresenter.present([url])
    }

    private func shareMarkdown() {
        guard let markdown, let url = write(Data(markdown.utf8), ext: "md") else { return }
        ShareSheetPresenter.present([url])
    }

    private func write(_ data: Data, ext: String, stem: String = "piru-session") -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(stem)-\(Date.now.fileStamp).\(ext)")
        do { try data.write(to: url); return url } catch { return nil }
    }
}
