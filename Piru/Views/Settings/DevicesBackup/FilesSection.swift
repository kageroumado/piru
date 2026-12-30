import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Devices & Backup ▸ Files: Export… and Import…. One file picker serves every
/// import, and the picked file decides the route: a spreadsheet opens the
/// spreadsheet import, an encrypted backup asks for its passphrase, and a Piru
/// file imports or asks Merge or Replace.
struct JournalFilesSection: View {
    @Bindable var model: DataStorageModel

    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory

    /// Asks for a passphrase to encrypt a new backup.
    @State private var showingExportPassphrase = false
    /// A picked encrypted backup, until its passphrase opens it.
    @State private var lockedBackup: BackupFileImport.LockedBackup?
    /// A picked plain file that would personalize library substances or change
    /// the source priority, until the user agrees to it.
    @State private var libraryOverrides: BackupFileImport.LibraryOverrides?
    /// Merge-or-replace, once the payload to restore is known.
    @State private var showingStrategyDialog = false
    /// The save panel for a plain (unencrypted) export.
    @State private var showingPlainExporter = false
    /// With more than one profile, a Piru or PsychonautWiki export asks whose
    /// journal it holds: this profile's, or everyone's.
    @State private var scopeChoice: ExportScopeChoice?
    @State private var showingImporter = false

    var body: some View {
        Section {
            ExportRow(
                isGenerating: model.isGenerating,
                onExportPlain: exportPlain,
                onExportEncrypted: { showingExportPassphrase = true },
            )
            // On one row, never on the section: a presentation on a `Section` is made once per
            // row, and the copies collide.
            .fileExporter(
                isPresented: $showingPlainExporter,
                document: model.plainExportDocument,
                contentType: model.plainExportContentType,
                defaultFilename: model.plainExportFilename,
            ) { result in
                model.finishPlainExport(result)
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json, .commaSeparatedText, .tabSeparatedText, .data],
            ) { result in
                handlePickedFile(result)
            }
            .sheet(isPresented: $showingExportPassphrase) {
                PassphraseSheet { passphrase in runExport(passphrase: passphrase) }
            }
            .backupPassphraseAlert(for: $lockedBackup) { plaintext in
                model.prepareRestore(plaintext: plaintext)
                showingStrategyDialog = true
            }
            .libraryOverridesAlert(for: $libraryOverrides) { agreed in
                Task.immediate(name: "Import an agreed file") {
                    await follow(model.importAgreed(agreed, context: modelContext))
                }
            }
            .sheet(item: $model.exported, onDismiss: { model.cleanupExportedFile() }) { item in
                ShareSheet(items: [item.url])
            }
            .confirmationDialog(
                scopeChoice?.title ?? "",
                isPresented: scopeChoiceBinding,
                titleVisibility: .visible,
                presenting: scopeChoice,
            ) { choice in
                Button("This Profile") { generatePlainExport(choice.thisProfile) }
                Button("Everyone") { generatePlainExport(choice.everyone) }
                Button("Cancel", role: .cancel) {}
            } message: { choice in
                Text(choice.message)
            }
            .restoreStrategyDialog(isPresented: $showingStrategyDialog, model: model)
            ImportRow { showingImporter = true }
        } header: {
            Text("Files")
        }
        .disabled(model.isGenerating)
    }

    private var scopeChoiceBinding: Binding<Bool> {
        Binding(get: { scopeChoice != nil }, set: { if !$0 { scopeChoice = nil } })
    }

    private func exportPlain(_ format: ExportFormat) {
        if directory.hasMultipleProfiles, let choice = ExportScopeChoice(format) {
            scopeChoice = choice
        } else {
            generatePlainExport(format)
        }
    }

    private func generatePlainExport(_ format: ExportFormat) {
        Task {
            if await model.generatePlainExport(format: format, context: modelContext) {
                showingPlainExporter = true
            }
        }
    }

    private func runExport(passphrase: String) {
        showingExportPassphrase = false
        Task { await model.exportEncrypted(passphrase: passphrase, context: modelContext) }
    }

    private func handlePickedFile(_ result: Result<URL, any Error>) {
        Task.immediate(name: "Route a picked file") {
            await follow(model.route(picked: result, context: modelContext))
        }
    }

    private func follow(_ step: DataStorageModel.ImportStep) {
        switch step {
        case let .spreadsheet(url):
            SpreadsheetImportModel.pendingFile = url
            navigator.present(.spreadsheetImport)
        case let .locked(backup):
            lockedBackup = backup
        case let .overridesLibrary(overrides):
            libraryOverrides = overrides
        case .asksStrategy:
            showingStrategyDialog = true
        case .done:
            break
        }
    }
}

/// The This Profile / Everyone choice a JSON export asks for when the device
/// has more than one profile.
private enum ExportScopeChoice {
    case piru
    case psyLog

    init?(_ format: ExportFormat) {
        switch format {
        case .piru: self = .piru
        case .psyLog: self = .psyLog
        case .piruEveryone, .psyLogEveryone, .spreadsheet: return nil
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .piru: "Piru Backup"
        case .psyLog: "PsychonautWiki Journal"
        }
    }

    var message: LocalizedStringKey {
        switch self {
        case .piru: "Everyone puts all profiles' journals in one file. Importing it restores each as its own profile."
        case .psyLog: "Everyone puts all profiles' doses in one file, labeled by each profile's name."
        }
    }

    var thisProfile: ExportFormat {
        switch self {
        case .piru: .piru
        case .psyLog: .psyLog
        }
    }

    var everyone: ExportFormat {
        switch self {
        case .piru: .piruEveryone
        case .psyLog: .psyLogEveryone
        }
    }
}

/// Export… and the popover of formats it opens.
private struct ExportRow: View {
    let isGenerating: Bool
    let onExportPlain: (ExportFormat) -> Void
    let onExportEncrypted: () -> Void

    @State private var showingExportOptions = false

    var body: some View {
        DataActionRow(
            title: "Export…",
            subtitle: "Piru, PsychonautWiki Journal, CSV, or encrypted backup",
            systemImage: "square.and.arrow.up",
            showSpinner: isGenerating,
        ) {
            showingExportOptions = true
        }
        .popover(isPresented: $showingExportOptions) { exportOptions }
    }

    private var exportOptions: some View {
        ChooserPopover {
            OptionRow(
                title: "Piru Backup",
                subtitle: "A complete backup you can restore into Piru",
                systemImage: "arrow.up.doc",
            ) { afterPopoverDismiss { onExportPlain(.piru) } }
            OptionRow(
                title: "PsychonautWiki Journal",
                subtitle: "For importing into PsychonautWiki Journal",
                systemImage: "arrow.up.doc",
            ) { afterPopoverDismiss { onExportPlain(.psyLog) } }
            OptionRow(
                title: "Spreadsheet (CSV)",
                subtitle: "One row per dose, for Excel, Numbers or Google Sheets. Imports back into Piru",
                systemImage: "tablecells",
            ) { afterPopoverDismiss { onExportPlain(.spreadsheet) } }
            OptionRow(
                title: "Encrypted Backup…",
                subtitle: "Passphrase-protected. Save or send it anywhere",
                systemImage: "lock.doc",
            ) { afterPopoverDismiss(onExportEncrypted) }
        }
    }

    /// Dismisses the Export popover, then runs `action` once the
    /// popover's dismissal animation has finished.
    ///
    /// Presenting a file importer/exporter (or confirmation dialog) in the *same*
    /// update cycle that dismisses the popover makes SwiftUI swallow the new
    /// presentation — both target the same anchor, and the popover dismissal
    /// wins. Waiting one dismissal out lets the follow-up present reliably.
    private func afterPopoverDismiss(_ action: @escaping () -> Void) {
        showingExportOptions = false
        Task { @MainActor in
            try? await Task.sleep(for: UITiming.presentationTeardown)
            action()
        }
    }
}

/// Compact popover container (a real popover even on iPhone) holding option rows.
private struct ChooserPopover<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.vertical, Spacing.md)
            .frame(minWidth: 300)
            .presentationCompactAdaptation(.popover)
    }
}

/// A single tappable option inside a chooser popover.
private struct OptionRow: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Spacing.xl) {
                Image(systemName: systemImage)
                    .font(.piru(.title3)).foregroundStyle(Theme.accent).frame(width: IconSize.iconSmall)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .padding(.horizontal, Spacing.xxl).padding(.vertical, Spacing.lg)
        }
        .buttonStyle(.plain)
    }
}

/// Import… row owning its pre-import export-guide sheet so `JournalFilesSection`
/// stays focused on file routing rather than presentation toggles.
private struct ImportRow: View {
    let onChooseFile: () -> Void
    @State private var showingGuide = false

    var body: some View {
        DataActionRow(
            title: "Import…",
            subtitle: "Piru, PsychonautWiki Journal, PsyLog, CSV, or encrypted backup",
            systemImage: "square.and.arrow.down",
            action: { showingGuide = true },
        )
        .sheet(isPresented: $showingGuide) {
            ImportGuideSheet {
                showingGuide = false
                Task { @MainActor in
                    try? await Task.sleep(for: UITiming.presentationTeardown)
                    onChooseFile()
                }
            }
        }
    }
}

/// Pre-import sheet showing per-app export steps before opening the system file picker,
/// with a direct "Choose File" button at the top for users who already have their export ready.
private struct ImportGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onChooseFile: () -> Void

    @State private var selectedSource: ImportSource?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button(action: onChooseFile) {
                        Label("Choose File…", systemImage: "folder")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                } footer: {
                    Text("Supports Piru JSON, encrypted .piruenc backups, PsychonautWiki Journal, PsyLog, DrugsPRO, and CSV/TSV spreadsheets.")
                        .wrappingFooter()
                }
                .listRowBackground(CardBackground())

                Section("How to Export From Another App") {
                    ForEach(ImportSource.fileGuideSources) { source in
                        DisclosureGroup(
                            isExpanded: Binding(
                                get: { selectedSource == source },
                                set: { expanded in selectedSource = expanded ? source : nil },
                            ),
                        ) {
                            VStack(alignment: .leading, spacing: Spacing.md) {
                                ForEach(Array(source.steps.enumerated()), id: \.offset) { index, step in
                                    HStack(alignment: .top, spacing: Spacing.md) {
                                        if source.isStepByStep {
                                            Text(verbatim: "\(index + 1).")
                                                .font(.footnote.weight(.semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(Theme.secondaryLabel)
                                        }
                                        Text(step)
                                            .font(.subheadline)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                if let hint = source.expectedFilenameHint {
                                    Text("Example filename: \(hint)")
                                        .captionSecondary()
                                }
                                Button("Choose File…", action: onChooseFile)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.top, Spacing.xs)
                            }
                            .padding(.vertical, Spacing.xs)
                        } label: {
                            Text(source.title)
                                .foregroundStyle(.primary)
                        }
                    }
                }
                .listRowBackground(CardBackground())
            }
            .insetGroupedListStyle()
            .themedPage()
            .navigationTitle("Import Journal")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// A list row with an accent icon, a title, a one-line description, and an
/// optional trailing spinner.
private struct DataActionRow: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String
    var showSpinner: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Spacing.xl) {
                Image(systemName: systemImage)
                    .font(.piru(.title3)).foregroundStyle(Theme.accent).frame(width: IconSize.iconSmall)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if showSpinner { ProgressView() }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(CardBackground())
    }
}
