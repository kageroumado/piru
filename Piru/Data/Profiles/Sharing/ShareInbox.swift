import Foundation
import Observation
import UniformTypeIdentifiers

/// A pairing code or a share that just arrived, held until the inbox sheet
/// settles it. Links and files reach it through ``handle(_:)``.
@Observable
@MainActor
final class ShareInbox {
    static let shared = ShareInbox()

    enum Item: Equatable {
        /// A pairing code waiting for a yes; `scanned` when it came from the
        /// in-app camera, in person.
        case pairing(PairingCode, scanned: Bool)
        /// Someone took the owner's invite and said hello: their invite, as if they had sent
        /// one, waiting for a yes.
        case introduction(PairingCode)
        /// A share that opened, waiting for a yes.
        case share(ShareReceiver.Opened)
        /// The share went in. `asksSwitch` is set when its sender was new and Send & Receive
        /// Journal was left off for the owner to turn on.
        case received(ShareReceiver.Outcome, asksSwitch: Bool)
        case failed(String)
    }

    var item: Item?

    /// Take `url` when it is a pairing link or a `.pirushare` file: open it,
    /// switch to the journal it was sent to, and present the inbox. `false`
    /// for any other link. `scanned` is a code read by the in-app camera; a
    /// tapped, pasted or pictured link could come from anyone.
    ///
    /// While the decoy journal shows, a share that is not for someone the
    /// decoy paired with is held unopened (``hold(_:in:)``): it is most
    /// likely for the journal behind it, and opening it there waits for the
    /// way back.
    func handle(
        _ url: URL, scanned: Bool = false, directory: ProfileDirectory = .shared,
        identities: ShareIdentityStore = .shared,
        heldFolder: URL = ShareInbox.heldFolderURL,
    ) -> Bool {
        if let code = PairingCode(url: url) {
            show(.pairing(code, scanned: scanned))
            return true
        }
        guard Self.isShareFile(url) else {
            return false
        }
        let data = Self.read(url)
        do {
            let opened: ShareReceiver.Opened
            do {
                opened = try ShareReceiver.open(data ?? Data(), directory: directory, identities: identities)
            } catch where directory.lens == .decoy {
                if let data { Self.hold(data, in: heldFolder) }
                return true
            }
            if opened.recipientProfileID == directory.activeProfileID {
                show(.share(opened))
            } else {
                Task(name: "Open share in its journal") {
                    await ProfileSwitcher.switchTo(opened.recipientProfileID, directory: directory)
                    show(.share(opened))
                }
            }
        } catch {
            show(.failed(error.localizedDescription))
        }
        return true
    }

    /// Files `opened`. A sender who was new is someone added, which turns Send & Receive Journal
    /// on, or asks to while the inbox still shows this share.
    func accept(_ opened: ShareReceiver.Opened) async {
        let outcome: ShareReceiver.Outcome
        do {
            outcome = try ShareReceiver.accept(opened)
        } catch {
            item = .failed(error.localizedDescription)
            return
        }
        item = .received(outcome, asksSwitch: false)
        guard opened.sender == .new, await SyncPeopleModel.shared.personAdded(),
              case let .received(shown, _) = item, shown == outcome
        else { return }
        item = .received(outcome, asksSwitch: true)
    }

    /// Raises the question whether to add the person `code` names, who took the owner's invite.
    func introduce(_ code: PairingCode) {
        show(.introduction(code))
    }

    private func show(_ item: Item) {
        self.item = item
        let navigator = AppNavigator.shared
        // If the inbox sheet is already on top, it observes `item` directly; avoid stacking a
        // duplicate sheet. If the modal stack is full, replace the top sheet so an incoming
        // share opened from Messages or Files is never silently dropped.
        if navigator.sheetStack.last == .shareInbox { return }
        navigator.present(.shareInbox, replacingTop: navigator.sheetStack.count >= AppNavigator.maxSheetDepth)
    }

    // MARK: - Held while the decoy shows

    /// Where shares wait unopened while the decoy journal shows. They are
    /// sealed for their recipient, kept out of device backups, and sealed
    /// with the journal while Seal When iPhone Locks is on.
    static var heldFolderURL: URL {
        ProfileRegistry.containerURL.appending(path: heldFolderName, directoryHint: .isDirectory)
    }

    nonisolated static let heldFolderName = "HeldShares"

    static func hold(_ data: Data, in folder: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var folderURL = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folderURL.setResourceValues(values)
        let name = "\(UUID().uuidString).\(UTType.piruShare.preferredFilenameExtension ?? "pirushare")"
        try? data.write(
            to: folder.appendingPathComponent(name), options: StoreSeal.writingOptions(sealed: PrivacySettings.sealsWhenLocked()),
        )
    }

    static func heldShares(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey],
        )) ?? []
        return files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return a < b
        }
    }

    /// The user's own journal is showing: open the oldest held share, if any.
    /// The rest wait for the next time this runs, one inbox sheet at a time.
    func openHeld(directory: ProfileDirectory = .shared, heldFolder: URL = ShareInbox.heldFolderURL) {
        // Shown over the demo journal, a share would be read into neither journal: it waits.
        guard directory.lens == .real, !directory.showsDemo, item == nil,
              let next = Self.heldShares(in: heldFolder).first else { return }
        defer { try? FileManager.default.removeItem(at: next) }
        _ = handle(next, directory: directory, heldFolder: heldFolder)
    }

    /// Whether `url` is a `.pirushare` file, matched by extension (with a fallback when the
    /// exported UTType has not yet resolved) or by its Uniform Type Identifier on Apple platforms.
    static func isShareFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let expectedExtension = (UTType.piruShare.preferredFilenameExtension ?? ShareSender.fileExtension).lowercased()
        if url.pathExtension.lowercased() == expectedExtension {
            return true
        }
        #if !os(Android)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType,
               type.conforms(to: .piruShare) {
                return true
            }
        #endif
        return false
    }

    /// The file's bytes, read with security-scoped access and file coordination (for Files,
    /// iCloud Drive, Messages, and Mail in-place URLs), then deleted if it was a copy the system
    /// placed in the app's Inbox so it does not linger in Files.
    static func read(_ url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data?
        #if !os(Android)
            var coordinated: Data?
            var coordinatorError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { fileURL in
                coordinated = readBounded(fileURL)
            }
            data = coordinated ?? (coordinatorError != nil ? readBounded(url) : nil)
        #else
            data = readBounded(url)
        #endif
        if isInboxCopy(url) {
            try? FileManager.default.removeItem(at: url)
        }
        return data
    }

    private static func readBounded(_ url: URL) -> Data? {
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
           size > ShareEnvelope.maxFileBytes {
            return nil
        }
        guard let data = try? Data(contentsOf: url), data.count <= ShareEnvelope.maxFileBytes else {
            return nil
        }
        return data
    }

    /// Whether `url` is a copy made for the app to read and then delete: a file whose folder,
    /// or that folder's parent, is an Inbox (iOS `Documents/Inbox`, `tmp/<bundle>-Inbox`,
    /// Android `cache/Inbox/<id>`). Judged on the resolved path, so `Inbox/..` names nothing.
    static func isInboxCopy(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let folders = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.dropLast()
        return folders.suffix(2).contains { $0 == "Inbox" || $0.hasSuffix("-Inbox") }
    }
}
