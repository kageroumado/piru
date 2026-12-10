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
        /// Paired with `person`, and how far: whether they already hold this
        /// side's key, so neither needs to scan again.
        case paired(PiruPerson, reach: ShareReceiver.Reach)
        /// A share that opened, waiting for a yes.
        case share(ShareReceiver.Opened)
        case received(ShareReceiver.Outcome)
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
        heldFolder: URL = ShareInbox.heldFolderURL,
    ) -> Bool {
        if let code = PairingCode(url: url) {
            show(.pairing(code, scanned: scanned))
            return true
        }
        guard url.isFileURL, url.pathExtension.lowercased() == UTType.piruShare.preferredFilenameExtension else {
            return false
        }
        let data = Self.read(url)
        do {
            let opened: ShareReceiver.Opened
            do {
                opened = try ShareReceiver.open(data ?? Data(), directory: directory)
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

    func accept(_ opened: ShareReceiver.Opened) {
        do {
            let outcome = try ShareReceiver.accept(opened)
            item = .received(outcome)
        } catch {
            item = .failed(error.localizedDescription)
        }
    }

    func pair(_ code: PairingCode, scanned: Bool, replacingKey: Bool = false) {
        do {
            let person = try ShareReceiver.pair(with: code, replacingKey: replacingKey, scanned: scanned)
            item = .paired(person, reach: ShareReceiver.reach(of: code, scanned: scanned))
            // Adding someone turns Send & Receive Journal on, so what they share can arrive. The
            // question it asks for a switch turned off by hand belongs to the add screen's
            // "What they see"; here the switch stays as it is.
            if ProfileDirectory.shared.offersSync {
                Task(name: "Turn on for an added person") { _ = await SyncPeopleModel.shared.personAdded() }
            }
        } catch {
            item = .failed(error.localizedDescription)
        }
    }

    private func show(_ item: Item) {
        self.item = item
        AppNavigator.shared.present(.shareInbox)
    }

    // MARK: - Held while the decoy shows

    /// Where shares wait unopened while the decoy journal shows. They are
    /// sealed for their recipient, kept out of device backups, and sealed
    /// with the journal while Seal When iPhone Locks is on.
    static var heldFolderURL: URL {
        ProfileRegistry.containerURL.appendingPathComponent(heldFolderName, isDirectory: true)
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
        guard directory.lens == .real, item == nil, let next = Self.heldShares(in: heldFolder).first else { return }
        defer { try? FileManager.default.removeItem(at: next) }
        _ = handle(next, directory: directory, heldFolder: heldFolder)
    }

    /// The file's bytes, then the file itself removed: a copy the system put
    /// in the app's Inbox would otherwise show in Files.
    private static func read(_ url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let data = size <= ShareEnvelope.maxFileBytes ? try? Data(contentsOf: url) : nil
        if isInboxCopy(url) {
            try? FileManager.default.removeItem(at: url)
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
