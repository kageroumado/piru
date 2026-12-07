import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// One scrollable home for everything about the user's data: what's stored on
/// this device, manual export/import, how the encryption
/// works, and — at the bottom — recoverable copies and the destructive "delete
/// everything" action.
///
/// Import/export lives here rather than a separate Backup screen, alongside
/// local-storage transparency and on-device recovery for stores set aside
/// automatically (an upgrade hiccup) or before a restore.
///
/// The screen itself owns nothing but presentation: every flow that can fail or
/// take time lives in ``DataStorageModel``, and each section is its own view.
struct DataStorageView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Environment(\.profileDirectory) private var directory
    @State private var model = DataStorageModel()

    /// Asks for a passphrase to seal a new encrypted backup.
    @State private var showingExportPassphrase = false

    /// A picked encrypted backup, until its passphrase opens it.
    @State private var lockedBackup: BackupFileImport.LockedBackup?
    /// Merge-or-replace, once the payload to restore is known.
    @State private var showingStrategyDialog = false

    /// The save panel for a plain (unencrypted) Piru or PsychonautWiki export.
    @State private var showingPlainExporter = false
    /// With more than one profile, a Piru or PsychonautWiki export asks whose
    /// journal it holds: this profile's, or everyone's.
    @State private var scopeChoice: ExportScopeChoice?

    /// The one file picker for every import: the picked file decides whether it
    /// imports as JSON or restores as an encrypted backup.
    @State private var showingImporter = false

    @State private var showingDeleteConfirmation = false

    @State private var pendingRestore: RecoverableStore?
    @State private var restoreComplete = false

    /// Sync is offered where it can run: a build that links somewhere, on the owner's real journal.
    private var syncOffered: Bool {
        SyncCoordinator.isConfigured && directory.lens == .real && directory.activeProfile.isOwner
    }

    var body: some View {
        List {
            LocalStorageSection()
            DeviceBackupChoiceSection()
            ICloudBackupSection()
            FolderCopySection()
            if syncOffered {
                SyncSection()
                SyncDevicesSection()
            }
            ExportImportSection(
                isGenerating: model.isGenerating,
                onExportPlain: exportPlain,
                onExportEncrypted: { showingExportPassphrase = true },
                onImport: { showingImporter = true },
                onImportSpreadsheet: { navigator.present(.spreadsheetImport) },
                onRestoreICloud: {
                    model.prepareICloudRestore()
                    showingStrategyDialog = true
                },
            )
            SubstanceDatabaseSection()
            HowEncryptionWorksSection(includesSync: syncOffered)
            RecoverableCopiesSection(
                stores: model.recoverable,
                isLoading: model.loadingRecoverable,
                onSelect: { pendingRestore = $0 },
            )
            DeleteEverythingSection(onDelete: { showingDeleteConfirmation = true })
                .disabled(model.isDeleting || model.isGenerating)
        }
        .themedPage()
        .navigationTitle("Data & Backup")
        .inlineNavigationTitle()
        .task { await model.loadRecoverable() }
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
            allowedContentTypes: [.json, .data],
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
        .confirmationDialog("Restore Backup", isPresented: $showingStrategyDialog, titleVisibility: .visible) {
            Button("Merge With Current Data") { executeRestore(.merge) }
            Button("Replace Everything", role: .destructive) { executeRestore(.replace) }
            Button("Cancel", role: .cancel) { model.clearPending() }
        } message: {
            Text("Merge keeps your current entries and adds the backup's. Replace deletes your current data first (a recovery snapshot is taken automatically) and restores only the backup.")
        }
        .alert(model.notice?.title ?? "", isPresented: noticeBinding, presenting: model.notice) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
        .alert("Delete Everything", isPresented: $showingDeleteConfirmation) {
            Button("Delete", role: .destructive) { Task { await model.deleteAllData(context: modelContext) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes your journal, profile, schedules, inventory, custom presets and local recovery copies. Your Watch clears its copy when it reconnects. Exported files, Apple Health records and device backups are not affected.")
        }
        .alert("Restore This Copy?", isPresented: restoreConfirmBinding, presenting: pendingRestore) { store in
            Button("Restore", role: .destructive) { restore(store) }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: { store in
            Text("This replaces your current data with the \(DataStorageFormat.rowCountText(store.rowCount)) in this copy. A snapshot of your current data is taken first, so it's reversible. Restart Piru afterwards to load it.")
        }
        .alert("Restored", isPresented: $restoreComplete) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your data was restored. Please force-quit and reopen Piru to load it.")
        }
    }

    // MARK: - Bindings

    private var restoreConfirmBinding: Binding<Bool> {
        Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } })
    }

    private var scopeChoiceBinding: Binding<Bool> {
        Binding(get: { scopeChoice != nil }, set: { if !$0 { scopeChoice = nil } })
    }

    private var noticeBinding: Binding<Bool> {
        Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
    }

    // MARK: - Actions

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

    private func handlePickedFile(_ result: Result<URL, Error>) {
        Task {
            lockedBackup = await model.importPickedFile(result, context: modelContext)
        }
    }

    private func executeRestore(_ strategy: BackupManager.RestoreStrategy) {
        Task { await model.executeRestore(strategy, context: modelContext) }
    }

    private func restore(_ store: RecoverableStore) {
        pendingRestore = nil
        restoreComplete = model.restoreRecoverable(store)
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
        case .psyLog: "PsychonautWiki Format"
        }
    }

    var message: LocalizedStringKey {
        switch self {
        case .piru: "Everyone puts every profile's journal in one file. Importing it brings each one back as its own profile."
        case .psyLog: "Everyone puts every profile's doses in one file, each under its person's name."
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

// MARK: - On this device

private struct LocalStorageSection: View {
    @Environment(\.modelContext) private var modelContext

    /// Counted on appearance and after each dose-log commit (an import, a
    /// restore or Delete Everything bumps it), so a body pass reads stored
    /// numbers instead of fetching seven tables and statting the store.
    @State private var counts = StoredCounts()

    private struct StoredCounts {
        var doses = 0
        var sessions = 0
        var dailyItems = 0
        var quickLogDoses = 0
        var favorites = 0
        var inventoryItems = 0
        var customColors = 0
        var storeBytes: Int64 = 0
    }

    var body: some View {
        Section {
            CountRow(title: "Entries", systemImage: "pills", count: counts.doses)
            CountRow(title: "Sessions", systemImage: "calendar.day.timeline.left", count: counts.sessions)
            CountRow(title: "Daily Medications", systemImage: "cross.case", count: counts.dailyItems)
            CountRow(title: "Quick-Log Shortcuts", systemImage: "bolt", count: counts.quickLogDoses)
            CountRow(title: "Favorites", systemImage: "star", count: counts.favorites)
            CountRow(title: "Inventory", systemImage: "shippingbox", count: counts.inventoryItems)
            CountRow(title: "Custom Colors", systemImage: "paintpalette", count: counts.customColors)
            LabeledContent {
                Text(DataStorageFormat.byteString(counts.storeBytes))
                    .foregroundStyle(Theme.secondaryLabel)
            } label: {
                Label("Store Size", systemImage: "internaldrive")
            }
            .listRowBackground(CardBackground())
        } header: {
            Text("On This Device")
        } footer: {
            if StoreLaunchState.shared.storeUnavailable {
                Text("Piru couldn't open your journal file this time, so these counts are of temporary storage. The file is kept on this device, and anything logged now is gone when Piru closes.")
            } else {
                Text("Everything Piru stores in the app on this device.")
            }
        }
        .task(id: DoseLogService.shared.revision) {
            counts = countStored()
        }
    }

    private func countStored() -> StoredCounts {
        func count(_ descriptor: FetchDescriptor<some PersistentModel>) -> Int {
            (try? modelContext.fetchCount(descriptor)) ?? 0
        }
        // A color the user picked, or one still carrying its pre-class-colors
        // hex (``SubstanceColor/isLegacy``).
        let customColors = FetchDescriptor<SubstanceColor>(
            predicate: #Predicate { !$0.usesDefault || !$0.hexColor.isEmpty },
        )
        return StoredCounts(
            doses: count(FetchDescriptor<DoseEntry>()),
            sessions: count(FetchDescriptor<Session>()),
            dailyItems: count(FetchDescriptor<DailyDoseItem>()),
            quickLogDoses: count(FetchDescriptor<QuickLogDose>()),
            favorites: count(FetchDescriptor<FavoriteSubstance>()),
            inventoryItems: count(FetchDescriptor<InventoryItem>()),
            customColors: count(customColors),
            // The open journal's own store, never the owner's by name.
            storeBytes: StoreRecovery.byteSize(of: ProfileDirectory.shared.storeURL(for: ProfileDirectory.shared.activeProfile)),
        )
    }
}

private struct CountRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let count: Int

    var body: some View {
        LabeledContent {
            Text("\(count)").foregroundStyle(Theme.secondaryLabel)
        } label: {
            Label(title, systemImage: systemImage)
        }
        .listRowBackground(CardBackground())
    }
}

// MARK: - Backup (automatic iCloud)

private struct ICloudBackupSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var manager = BackupManager.shared
    @State private var existingBackupFound = false
    @State private var showingRemoveConfirmation = false
    @State private var showingMergeConfirmation = false
    @State private var mergeFailure: String?

    var body: some View {
        Section {
            if !manager.autoICloudEnabled, existingBackupFound {
                existingBackupRows
            } else {
                Toggle(isOn: autoBinding) {
                    Label("iCloud Backup", systemImage: "icloud")
                }
                .tint(Theme.accent)
                .disabled(!manager.iCloudAvailable)
                .listRowBackground(CardBackground())

                BackupStatusRow(manager: manager).listRowBackground(CardBackground())
            }
        } header: {
            Text("Backup")
        } footer: {
            if !manager.autoICloudEnabled, existingBackupFound {
                Text("An existing iCloud backup was found. Merge it with your current data to restore it, or remove it to start fresh.")
            } else if manager.iCloudAvailable, manager.automaticKey == .passphrase {
                Text("When on, Piru encrypts your journal with your backup passphrase and saves it to your private iCloud Drive each time you leave the app. It's end-to-end encrypted: **neither Apple nor Piru can read it**. It restores on your other devices with the passphrase.")
            } else if manager.iCloudAvailable {
                Text("When on, Piru encrypts your journal and saves it to your private iCloud Drive each time you leave the app. The key is stored only in your iCloud Keychain, so it's end-to-end encrypted: **neither Apple nor Piru can read it**. It restores on your other devices signed in to the same Apple Account.")
            } else {
                Text("Sign in to iCloud and turn on iCloud Drive to enable automatic encrypted backups.")
            }
        }
        .task { await checkForExistingBackup() }
        .alert("Remove Backup?", isPresented: $showingRemoveConfirmation) {
            Button("Remove", role: .destructive) {
                Task {
                    try? await manager.removeICloudBackup()
                    existingBackupFound = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The existing iCloud backup will be permanently deleted. This cannot be undone.")
        }
        .confirmationDialog("Merge Backup", isPresented: $showingMergeConfirmation, titleVisibility: .visible) {
            Button("Merge With Current Data") {
                Task(name: "Merge iCloud backup") { await merge() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Entries from the backup will be added to your current data. Duplicates are skipped. Automatic backups will be turned on.")
        }
        .alert("Restore Failed", isPresented: Binding(
            get: { mergeFailure != nil },
            set: { if !$0 { mergeFailure = nil } },
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(mergeFailure ?? "")
        }
    }

    @ViewBuilder
    private var existingBackupRows: some View {
        Label {
            Text("An existing iCloud backup was found")
        } icon: {
            Image(systemName: "icloud.fill")
                .foregroundStyle(Theme.accent)
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryLabel)
        .listRowBackground(CardBackground())

        Button {
            showingMergeConfirmation = true
        } label: {
            Label("Merge With Current Data", systemImage: "arrow.triangle.merge")
        }
        .listRowBackground(CardBackground())

        Button(role: .destructive) {
            showingRemoveConfirmation = true
        } label: {
            Label("Remove Existing Backup", systemImage: "trash")
        }
        .listRowBackground(CardBackground())
    }

    private var autoBinding: Binding<Bool> {
        Binding(
            get: { manager.autoICloudEnabled },
            set: { newValue in
                manager.autoICloudEnabled = newValue
                if newValue { Task { await manager.runAutomaticBackup(context: modelContext) } }
            },
        )
    }

    /// Automatic backups turn on only once the backup found in iCloud is in
    /// the journal: the next one replaces that file.
    private func merge() async {
        do {
            guard try await manager.restoreFromICloud(passphrase: nil, strategy: .merge, context: modelContext) else { return }
            manager.autoICloudEnabled = true
            existingBackupFound = false
        } catch {
            mergeFailure = error.localizedDescription
        }
    }

    private func checkForExistingBackup() async {
        guard manager.iCloudAvailable, !manager.autoICloudEnabled else { return }
        existingBackupFound = await BackupManager.iCloudBackupExists()
    }
}

private struct SyncSection: View {
    @AppStorage(SyncCoordinator.enabledKey) private var syncOn = false

    var body: some View {
        Section {
            Toggle(isOn: binding) {
                Label("Sync", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(Theme.accent)
            .listRowBackground(CardBackground())
        } footer: {
            Text("Off until you turn it on. Each change is encrypted on this device and sealed to your other devices and the people you share with. Piru's relay only passes sealed changes along and deletes each one once it's delivered, so neither Piru nor anyone in between can read or change them.")
        }
    }

    private var binding: Binding<Bool> {
        Binding(
            get: { syncOn },
            set: { newValue in
                syncOn = newValue
                Task(name: "Turn sync on or off") { await SyncCoordinator.shared.applySwitch() }
            },
        )
    }
}

private struct BackupStatusRow: View {
    let manager: BackupManager

    var body: some View {
        switch manager.status {
        case .running:
            Label { Text("Backing up…") } icon: { ProgressView() }
                .foregroundStyle(Theme.secondaryLabel)
        case let .failed(message):
            Label { Text("Last backup failed: \(message)") } icon: {
                Image(systemName: "exclamationmark.icloud").foregroundStyle(.cautionAccent).accessibilityHidden(true)
            }
            .font(.footnote)
        default:
            LabeledContent {
                if let date = manager.lastBackupDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("Never").foregroundStyle(Theme.secondaryLabel)
                }
            } label: {
                Label("Last Backup", systemImage: "clock.arrow.circlepath")
            }
        }
    }
}

// MARK: - Export & Import

private struct ExportImportSection: View {
    let isGenerating: Bool
    let onExportPlain: (ExportFormat) -> Void
    let onExportEncrypted: () -> Void
    let onImport: () -> Void
    let onImportSpreadsheet: () -> Void
    let onRestoreICloud: () -> Void

    @State private var manager = BackupManager.shared
    @State private var showingExportOptions = false
    @State private var iCloudBackupFound = false

    var body: some View {
        Section {
            DataActionRow(
                title: "Export…",
                subtitle: "Piru, PsychonautWiki, a spreadsheet, or an encrypted backup",
                systemImage: "square.and.arrow.up",
                showSpinner: isGenerating,
            ) {
                showingExportOptions = true
            }
            .popover(isPresented: $showingExportOptions) { exportOptions }

            DataActionRow(
                title: "Import…",
                subtitle: "A Piru, PsychonautWiki, or DrugsPRO file, or an encrypted backup",
                systemImage: "square.and.arrow.down",
                action: onImport,
            )

            DataActionRow(
                title: "Import Spreadsheet…",
                subtitle: "A CSV or TSV dose log from Google Sheets, Excel or Numbers",
                systemImage: "tablecells",
                action: onImportSpreadsheet,
            )

            if iCloudBackupFound {
                DataActionRow(
                    title: "Restore Latest iCloud Backup",
                    subtitle: "From your automatic iCloud backups",
                    systemImage: "arrow.clockwise.icloud",
                    action: onRestoreICloud,
                )
            }
        } header: {
            Text("Export & Import")
        } footer: {
            Text("Piru and PsychonautWiki files are plain JSON. Imports add to your journal (duplicates skipped). Encrypted restores can merge or replace. Inventory is included in Piru and encrypted backups, but not PsychonautWiki files.")
        }
        .disabled(isGenerating)
        .task { await checkForICloudBackup() }
    }

    /// Choices inside the Export popover.
    private var exportOptions: some View {
        ChooserPopover {
            OptionRow(
                title: "Piru Backup",
                subtitle: "A complete backup you can restore into Piru",
                systemImage: "arrow.up.doc",
            ) { afterPopoverDismiss { onExportPlain(.piru) } }
            OptionRow(
                title: "PsychonautWiki Format",
                subtitle: "For importing into the PsychonautWiki app",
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

    private func checkForICloudBackup() async {
        guard manager.iCloudAvailable else { return }
        iCloudBackupFound = await BackupManager.iCloudBackupExists()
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

/// A list row with an accent icon, a title, a one-line description, and an
/// optional trailing spinner. Used for the Export, Import and iCloud-restore entries.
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

// MARK: - Substance database

/// The bundled substance data lives in `SubstanceDatabaseView`; this row keeps
/// it one tap from the data tool.
private struct SubstanceDatabaseSection: View {
    var body: some View {
        Section {
            NavigationLink {
                SubstanceDatabaseView()
            } label: {
                LabeledContent {
                    Text("\(SubstanceStore.shared.count)")
                        .foregroundStyle(Theme.secondaryLabel)
                } label: {
                    Label("Substance Database", systemImage: "books.vertical")
                }
            }
            .listRowBackground(CardBackground())
        } footer: {
            Text("Which source wins when they disagree.")
        }
    }
}

// MARK: - How encryption works

private struct HowEncryptionWorksSection: View {
    var includesSync = false

    var body: some View {
        Section {
            HowItWorksRow(
                icon: "lock.shield",
                title: "Strong encryption",
                detail: "Sealed with AES-256-GCM. Tampering is detected and refused.",
            )
            if includesSync {
                HowItWorksRow(
                    icon: "arrow.triangle.2.circlepath",
                    title: "Sync",
                    detail: "Each change is signed with Ed25519 and encrypted with its own AES-256-GCM key, which is sealed to every receiving device with HPKE (X25519). A device's keys never leave it.",
                )
            }
            HowItWorksRow(
                icon: "key.horizontal",
                title: "Passphrase backups",
                detail: "Encrypted exports turn your passphrase into a key with 600,000 rounds of PBKDF2. Piru keeps no copy of the passphrase and cannot recover it. Plain exports are unencrypted.",
            )
            HowItWorksRow(
                icon: "checkmark.shield",
                title: "Restores keep a snapshot",
                detail: "Replacing your data on restore takes a recoverable snapshot first.",
            )
        } header: {
            Text("How Encryption Works")
        }
    }
}

private struct HowItWorksRow: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            Image(systemName: icon).font(.piru(.title3)).foregroundStyle(Theme.accent).frame(width: IconSize.iconSmall)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).sectionLabel()
                Text(detail).captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .listRowBackground(CardBackground())
    }
}

// MARK: - Recoverable copies

private struct RecoverableCopiesSection: View {
    let stores: [RecoverableStore]
    let isLoading: Bool
    let onSelect: (RecoverableStore) -> Void

    var body: some View {
        Section {
            if isLoading {
                HStack { ProgressView(); Text("Checking for recoverable copies…").foregroundStyle(Theme.secondaryLabel) }
                    .listRowBackground(CardBackground())
            } else if stores.isEmpty {
                Label("No recoverable copies on this device.", systemImage: "checkmark.shield")
                    .foregroundStyle(Theme.secondaryLabel).font(.footnote)
                    .listRowBackground(CardBackground())
            } else {
                ForEach(stores) { store in
                    RecoverableRow(store: store) { onSelect(store) }
                }
            }
        } header: {
            Text("Recoverable Copies")
        } footer: {
            Text("Copies set aside automatically (after an upgrade hiccup) or before a restore appear here, ready to restore.")
        }
    }
}

private struct RecoverableRow: View {
    let store: RecoverableStore
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Spacing.xl) {
                Image(systemName: store.isIntentional ? "clock.arrow.circlepath" : "exclamationmark.arrow.circlepath")
                    .font(.piru(.title3))
                    .foregroundStyle(store.isIntentional ? Theme.secondaryLabel : .cautionAccent)
                    .frame(width: IconSize.iconSmall)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(DataStorageFormat.reasonTitle(store.reason)).foregroundStyle(.primary)
                    Text(DataStorageFormat.subtitle(for: store)).captionSecondary()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(DataStorageFormat.subtitle(for: store, separator: ", "))
                }
                Spacer(minLength: 0)
                if store.rowCount > 0 {
                    Text("Restore").font(.callout.weight(.medium)).foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.rowCount <= 0)
        .listRowBackground(CardBackground())
    }
}

// MARK: - Delete

private struct DeleteEverythingSection: View {
    let onDelete: () -> Void

    var body: some View {
        Section {
            Button(role: .destructive, action: onDelete) {
                Label {
                    Text("Delete Everything")
                } icon: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
            }
            .listRowBackground(CardBackground())
        } footer: {
            Text("Deletes journal records, profile, schedules, inventory, custom presets and local recovery copies. Watch deletion takes effect when it reconnects.")
        }
    }
}

// MARK: - Formatting

/// The screen's shared row copy: how a set-aside store names itself, and how
/// sizes and record counts read.
private enum DataStorageFormat {
    static func reasonTitle(_ reason: String) -> LocalizedStringKey {
        switch reason {
        case "corrupt": "Auto-recovered Data"
        case "predelete": "Before You Deleted Everything"
        case "prerestore", "before-manual-restore": "Before a Restore"
        case "empty-before-recovery": "Recovered Data"
        default: "Saved Copy"
        }
    }

    static func subtitle(for store: RecoverableStore, separator: String = " · ") -> String {
        let rows = store.rowCount > 0 ? rowCountText(store.rowCount) : String(localized: "unreadable")
        let when = store.timestamp?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "unknown date")
        return [rows, byteString(store.bytes), when].joined(separator: separator)
    }

    static func rowCountText(_ count: Int) -> String {
        String(localized: "\(count) records")
    }

    static func byteString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Passphrase Sheet

/// Sets the passphrase that seals a new encrypted backup: entered twice, with
/// live length and match feedback, which an alert has no room for.
struct PassphraseSheet: View {
    let onSubmit: (String) -> Void

    /// Minimum length for a *new* passphrase. A backup file is offline-attackable
    /// forever, so the floor is deliberately above the 8-char minimum; 600k-round
    /// PBKDF2 raises the cost-per-guess on top of this.
    private static let minLength = 12

    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var confirmation = ""

    private var isValid: Bool {
        passphrase.count >= Self.minLength && passphrase == confirmation
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SecureField("Passphrase", text: $passphrase)
                        .passphraseEntry()
                    SecureField("Confirm Passphrase", text: $confirmation)
                        .passphraseEntry()
                } footer: {
                    strengthFooter
                }
                .listRowBackground(CardBackground())

                Section {
                    Label {
                        Text("If you lose this passphrase, the backup can't be recovered. There is no reset.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.cautionAccent).accessibilityHidden(true)
                    }
                    .font(.footnote)
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle("Set a Passphrase")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Encrypt") { onSubmit(passphrase) }
                        .disabled(!isValid)
                }
            }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private var strengthFooter: some View {
        if passphrase.isEmpty {
            Text("Use at least \(Self.minLength) characters. A phrase of several words is stronger and easier to remember than a short password.")
        } else if passphrase.count < Self.minLength {
            Text("Too short. Use at least \(Self.minLength) characters.").foregroundStyle(.cautionText)
        } else if passphrase != confirmation {
            Text("Passphrases don't match yet.").foregroundStyle(Theme.secondaryLabel)
        } else {
            Label("Passphrases match.", systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
        }
    }
}

private extension View {
    /// A passphrase field: offered to the system as a password, with no
    /// autocorrection or autocapitalization.
    func passphraseEntry() -> some View {
        autocorrectionDisabled()
            .neverAutocapitalize()
        #if !os(Android)
            .textContentType(.password)
        #endif
    }
}
