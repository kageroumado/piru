import CryptoKit
import Foundation
import SwiftData
import UniformTypeIdentifiers
#if !os(Android)
    import CoreTransferable
#endif

enum SessionSharingError: Error, LocalizedError, Equatable {
    case nothingToSend
    case noRecipients
    case notForThisDevice
    case damaged
    case newerVersion
    case fromYourself
    case keyChanged(name: String)
    case ownCode
    case demoJournal

    var errorDescription: String? {
        switch self {
        case .nothingToSend: String(localized: "This session has no doses to share.")
        case .noRecipients: String(localized: "Choose someone to share with.")
        case .notForThisDevice: String(localized: "This share was sent to someone else.")
        case .damaged: String(localized: "This share is damaged or was changed after it was sent.")
        case .newerVersion: String(localized: "This share was created by a newer version of Piru. Update Piru to open it.")
        case .fromYourself: String(localized: "This share came from one of your own journals.")
        case let .keyChanged(name):
            String(localized: "\(name)'s invite has changed since you added them. Scan their invite again to keep sharing.")
        case .ownCode: String(localized: "That's your own invite. Scan theirs.")
        case .demoJournal: String(localized: "Sessions in the demo journal can't be shared.")
        }
    }
}

// MARK: - Sending

/// Seals the active profile's side of a session to the people chosen, as a
/// `.pirushare` file for the share sheet.
@MainActor
enum ShareSender {
    /// The folder the files are written to; cleared on every new send.
    static var outbox: URL {
        FileManager.default.temporaryDirectory.appending(path: "PiruShares", directoryHint: .isDirectory)
    }

    nonisolated static let fileExtension = "pirushare"
    nonisolated static let fileName = "Piru Session.pirushare"

    /// A safe `.pirushare` filename built from a session title, falling back to ``fileName``.
    nonisolated static func fileName(for title: String?) -> String {
        let cleaned = (title ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !cleaned.isEmpty else { return fileName }
        return "\(String(cleaned.prefix(60))).\(fileExtension)"
    }

    static func prepare(
        session: Session,
        to people: [PiruPerson],
        directory: ProfileDirectory = .shared,
        identities: ShareIdentityStore = .shared,
    ) async throws -> URL {
        guard session.modelContext?.container.isDemoJournal != true else { throw SessionSharingError.demoJournal }
        let recipients = people.compactMap { person in person.key.map { (id: person.id, key: $0) } }
        guard !recipients.isEmpty else { throw SessionSharingError.noRecipients }
        guard !(session.doses ?? []).isEmpty else { throw SessionSharingError.nothingToSend }

        let profile = directory.activeProfile
        let identity = try sealingIdentity(profileID: profile.id, to: people, identities: identities)
        let experience: UUID
        if let existing = session.sharedExperienceID {
            experience = existing
        } else {
            experience = UUID()
            session.sharedExperienceID = experience
            DoseLogService.shared.changed()
        }
        // The reader sees committed state only.
        try session.modelContext?.save()

        guard let snapshot = await SharedExperienceReader.session(
            experienceID: experience, profileID: profile.id, in: directory.activeContainer,
        ), !snapshot.doses.isEmpty else { throw SessionSharingError.nothingToSend }

        let share = SessionShare(
            sender: SessionShare.Card(name: profile.name, avatar: profile.avatar.withPhoto(nil)),
            snapshot: snapshot,
            experienceID: experience,
        )
        let envelope = try ShareEnvelope.seal(share.encoded(), from: identity, to: recipients)
        try? FileManager.default.removeItem(at: outbox)
        let folder = outbox.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName(for: snapshot.title))
        try envelope.encoded().write(to: url, options: .atomic)
        return url
    }

    /// The identity a share to `people` is sealed from: the key they all hold
    /// (``SyncPairingKeyring/key(heldBy:)``), or the profile's current key when they hold different
    /// ones or the acknowledgments cannot be read, so everyone who holds the current key opens it,
    /// and the others are asked to scan the invite again, as for any changed key.
    static func sealingIdentity(
        profileID: UUID, to people: [PiruPerson], identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared, now: Int64 = HybridClock.millis(Date()),
    ) throws -> ShareIdentity {
        let current = try identities.identity(for: profileID)
        guard let keyring = try? SyncPairingKeyring(
            profileID: profileID, identities: identities, acknowledgments: acknowledgments, now: now,
        ) else { return current }
        let held = people.map { keyring.key(heldBy: $0.id) }
        guard let first = held.first, held.allSatisfy({ $0.publicKey.rawRepresentation == first.publicKey.rawRepresentation })
        else { return current }
        return first
    }
}

#if !os(Android)
    /// A sealed `.pirushare` file advertised to the system share sheet under Piru's exported
    /// UTType (`glass.kagerou.piru.share`), so AirDrop, Messages, and Mail carry its content type
    /// alongside the file instead of exporting a generic file URL.
    nonisolated struct ShareSessionFile: Transferable, Equatable, Sendable {
        let url: URL
        let title: String

        var suggestedFileName: String {
            ShareSender.fileName(for: title)
        }

        var previewTitle: String {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? String(localized: "Piru Session") : trimmed
        }

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(exportedContentType: .piruShare) { file in
                SentTransferredFile(file.url, allowAccessingOriginalFile: true)
            }
            .suggestedFileName { $0.suggestedFileName }
        }
    }
#endif

// MARK: - Receiving

/// Opens a `.pirushare` and files it: the sender's side goes into their
/// person's store, and the session of the recipient's from the same time
/// joins its shared experience.
@MainActor
enum ShareReceiver {
    /// Where the sender stands with this device.
    enum Sender: Equatable {
        case paired(PiruPerson)
        /// Nobody here has paired with them yet.
        case new
    }

    /// A share that opened: what it holds, whose journal it was sealed to, and
    /// who sent it.
    struct Opened: Equatable {
        let share: SessionShare
        let senderID: UUID
        let senderKey: Data
        /// The local profile it was sealed to.
        let recipientProfileID: UUID
        let sender: Sender
        /// The profile's current key, when it was sealed to it and the profile's key was rotated:
        /// accepting it records that the sender holds the new key (``SyncPairingAcknowledgments``).
        var acknowledgedKey: Data?
        /// Whether the sender showed it: they are paired here under the key that sealed the share.
        /// A sender paired by accepting it is handed the current key, which is kept unproved.
        var acknowledgmentProved = false
    }

    /// Open `data` with the identity of whichever local profile it names,
    /// preferring the active one: its current key, or for a paired sender the
    /// rotated-out key they hold (``SyncPairingKeyring/key(heldBy:)``), within
    /// ``SyncPairingKeyring/retiredUseMillis`` of its rotation. A share sealed to
    /// any other rotated-out key is refused as damaged, a new sender's included:
    /// anyone who kept that private key can seal one in any sender's name, and
    /// someone who scanned the invite after the rotation holds the current key.
    static func open(
        _ data: Data,
        directory: ProfileDirectory = .shared,
        identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared,
        now: Int64 = HybridClock.millis(Date()),
    ) throws -> Opened {
        let envelope: ShareEnvelope
        do {
            envelope = try ShareEnvelope.decode(data)
        } catch ShareEnvelope.EnvelopeError.newerVersion {
            throw SessionSharingError.newerVersion
        } catch {
            throw SessionSharingError.damaged
        }
        let named = Set(envelope.recipients.map(\.id))
        let candidates = [directory.activeProfileID] + directory.profiles.map(\.id).filter { $0 != directory.activeProfileID }
        guard let recipient = candidates.lazy.compactMap({ id in
            identities.existingIdentity(for: id).flatMap { named.contains($0.personID) ? (id, $0) : nil }
        }).first else { throw SessionSharingError.notForThisDevice }

        let isOwnJournal = directory.profiles.contains { identities.existingIdentity(for: $0.id)?.personID == envelope.sender.id }
        guard !isOwnJournal else { throw SessionSharingError.fromYourself }

        let sender: Sender
        if let person = directory.person(id: envelope.sender.id) {
            guard person.publicKey == envelope.sender.key else { throw SessionSharingError.keyChanged(name: person.profile.name) }
            sender = .paired(person)
        } else {
            sender = .new
        }

        let retired: [ShareIdentity] = if case .paired = sender,
                                          let keyring = try? SyncPairingKeyring(
                                              profileID: recipient.0, identities: identities, acknowledgments: acknowledgments, now: now,
                                          ) {
            [keyring.key(heldBy: envelope.sender.id)].filter {
                $0.publicKey.rawRepresentation != recipient.1.publicKey.rawRepresentation
            }
        } else {
            []
        }
        let plaintext: Data
        let share: SessionShare
        var acknowledgedKey: Data?
        do {
            if let opened = try? envelope.open(with: recipient.1) {
                plaintext = opened
                if identities.epoch(for: recipient.0) > 0 {
                    acknowledgedKey = recipient.1.publicKey.rawRepresentation
                }
            } else if let opened = retired.lazy.compactMap({ try? envelope.open(with: $0) }).first {
                plaintext = opened
            } else {
                throw SessionSharingError.damaged
            }
            share = try SessionShare.decode(plaintext)
        } catch {
            throw SessionSharingError.damaged
        }
        guard share.version <= SessionShare.version else { throw SessionSharingError.newerVersion }

        return Opened(
            share: share, senderID: envelope.sender.id, senderKey: envelope.sender.key,
            recipientProfileID: recipient.0, sender: sender, acknowledgedKey: acknowledgedKey,
            acknowledgmentProved: sender != .new,
        )
    }

    /// What ``accept(_:directory:)`` did.
    struct Outcome: Equatable {
        let person: PiruPerson
        /// The recipient's session the share joined; `nil` when they logged
        /// nothing around that time.
        let linkedSessionID: UUID?
    }

    /// File `opened`: pair with the sender (or refresh their name and avatar),
    /// replace their side of the experience, and link the active profile's
    /// session from the same time. The recipient profile must be active.
    @discardableResult
    static func accept(
        _ opened: Opened, directory: ProfileDirectory = .shared, acknowledgments: SyncPairingAcknowledgments = .shared,
    ) throws -> Outcome {
        precondition(opened.recipientProfileID == directory.activeProfileID, "Switch to the recipient before accepting")
        let person = try directory.savePerson(
            personID: opened.senderID,
            name: opened.share.sender.name,
            avatar: opened.share.sender.avatar,
            publicKey: opened.senderKey,
            pairedAs: opened.recipientProfileID,
        )
        if let key = opened.acknowledgedKey {
            _ = try? acknowledgments.record(person.id, key: key, proved: opened.acknowledgmentProved)
        }
        guard let container = directory.container(for: person.id, writable: true) else {
            throw SessionSharingError.damaged
        }
        // A person whose journal is shared with this device's owner fills their store through sync.
        if !SyncLinkedSharers.all.contains(person.id) {
            try ProfileScope.$pinned.withValue(person.id) {
                try store(opened.share.side, in: container.mainContext)
            }
            // Doses written by another device's app: the launch's arrival passes take them.
            LaunchPassGate.recordArrivals(in: person.id)
        }
        DoseLogService.shared.changed(in: person.id)
        let linked = try link(opened.share.side, directory: directory)
        SharedExperienceStore.shared.invalidate()
        return Outcome(person: person, linkedSessionID: linked)
    }

    /// Replace everything `context` holds for `side.experienceID` with `side`.
    static func store(_ side: SessionShare.Side, in context: ModelContext) throws {
        let experience: UUID? = side.experienceID
        let sessionID = side.sessionID
        let previous = try context.fetch(FetchDescriptor<Session>(
            predicate: #Predicate { $0.sharedExperienceID == experience || $0.id == sessionID },
        ))
        for session in previous {
            for dose in session.doses ?? [] {
                context.delete(dose)
            }
            context.delete(session)
        }
        try context.save()

        let session = Session(id: side.sessionID, startDate: side.startDate, title: side.title, note: side.summary)
        session.sharedExperienceID = side.experienceID
        context.insert(session)

        var tints: [String: P3Color] = [:]
        for dose in side.doses {
            let entry = dose.detachedEntry()
            context.insert(entry)
            entry.session = session
            tints[dose.substance.lowercased()] = dose.tint
        }
        let colors = try context.fetch(FetchDescriptor<SubstanceColor>())
        for (substance, tint) in tints {
            if let row = colors.first(where: { $0.substance.lowercased() == substance }) {
                row.set(tint, usesDefault: false)
            } else {
                context.insert(SubstanceColor(substance: substance, tint: tint, usesDefault: false))
            }
        }
        for note in side.notes {
            SessionNoteService.add(to: session, timestamp: note.timestamp, text: note.text)
        }
        session.refreshDoseBounds()

        if let weight = side.weightKg {
            if let record = try context.fetch(FetchDescriptor<UserProfileRecord>()).first {
                record.bodyWeightKg = weight
            } else {
                context.insert(UserProfileRecord(bodyWeightKg: weight))
            }
        }
        try context.save()
    }

    /// Give the active profile's session from the time of `side` its
    /// experience id, folding any experience it already had into that one.
    private static func link(_ side: SessionShare.Side, directory: ProfileDirectory) throws -> UUID? {
        let times = side.doses.map(\.timestamp)
        guard let first = times.min(), let last = times.max() else { return nil }
        let context = directory.activeContainer.mainContext
        guard let mine = SharedExperienceLinker.overlappingSession(DateInterval(start: first, end: last), in: context) else {
            return nil
        }
        switch mine.sharedExperienceID {
        case side.experienceID:
            break
        case let other?:
            try SharedExperienceLinker.retag(other, to: side.experienceID, directory: directory)
        case nil:
            mine.sharedExperienceID = side.experienceID
            try context.save()
            DoseLogService.shared.changed(in: directory.activeProfileID)
        }
        return mine.id
    }

    /// Whether `code` was shown back to the active profile after its owner
    /// scanned this profile's code, so pairing with it completes both sides.
    /// `anyProfile` accepts a code shown back to any of this phone's profiles.
    static func completesBothWays(
        _ code: PairingCode,
        anyProfile: Bool = false,
        directory: ProfileDirectory = .shared,
        identities: ShareIdentityStore = .shared,
    ) -> Bool {
        guard let shownTo = code.shownTo else { return false }
        let profiles = anyProfile ? directory.profiles.map(\.id) : [directory.activeProfileID]
        return profiles.contains { identities.existingIdentity(for: $0)?.personID == shownTo }
    }

    /// How far a pairing reached, as far as this phone can tell.
    enum Reach: Equatable {
        /// A code shown back to this profile and scanned with the camera in
        /// person: they hold this side's key.
        case bothWays
        /// A code that says it was shown back, but arrived as a link or a
        /// picture, which anyone can make.
        case claimedBothWays
        /// A first code: they may not hold this side's key yet.
        case oneWay
    }

    /// The reach of pairing with `code`. Only a camera scan is believed when
    /// it says it was shown back, and then to whichever profile it names.
    static func reach(
        of code: PairingCode, scanned: Bool,
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
    ) -> Reach {
        guard completesBothWays(code, anyProfile: scanned, directory: directory, identities: identities) else {
            return .oneWay
        }
        return scanned ? .bothWays : .claimedBothWays
    }

    /// What the pairing prompt asks for `code`. A link's id, name and avatar
    /// are whatever its sender wrote, so anything that looks like someone
    /// already paired is said out loud rather than paired quietly.
    enum Prompt: Equatable {
        case new
        /// The same person and key: pairing again changes nothing.
        case alreadyPaired(PiruPerson)
        /// Someone already paired, with a new key.
        case keyChanged(PiruPerson)
        /// Another person with the same name, emoji or key as someone already
        /// paired.
        case lookalike(PiruPerson)
    }

    static func prompt(for code: PairingCode, directory: ProfileDirectory = .shared) -> Prompt {
        if let person = directory.person(id: code.personID) {
            return person.publicKey == code.publicKey ? .alreadyPaired(person) : .keyChanged(person)
        }
        return lookalike(name: code.name, avatar: code.avatar, key: code.publicKey, directory: directory)
            .map(Prompt.lookalike) ?? .new
    }

    /// Someone already paired whom a newcomer could pass for: the same name
    /// to the eye as theirs or as the one this device shows them under, the
    /// same emoji in any skin tone or presentation, or the same key. A
    /// pairing link or a share from someone unpaired carries whatever name
    /// and emoji its sender chose.
    static func lookalike(
        name: String, avatar: ProfileAvatar, key: Data, directory: ProfileDirectory = .shared,
    ) -> PiruPerson? {
        let emoji = avatar.kind == .emoji ? PairingCode.emojiSkeleton(avatar.text) : nil
        return directory.people.first { person in
            PairingCode.namesLookAlike(person.theirName, name)
                || PairingCode.namesLookAlike(person.profile.name, name)
                || person.publicKey == key
                || (person.profile.avatar.kind == .emoji && PairingCode.emojiSkeleton(person.profile.avatar.text) == emoji)
        }
    }

    /// Pair with the person a code names. A code that gives a paired person a
    /// new key throws ``SessionSharingError/keyChanged(name:)`` unless
    /// `replacingKey`, which only the explicit re-pair prompt passes. A paired
    /// person's name and avatar change only through a share they sealed, so a
    /// code for someone already paired keeps theirs, with a new key or not.
    ///
    /// `scanned` is a camera scan in person; only then does a code shown back
    /// to one of this phone's profiles say which profile they paired with.
    /// `localName` is the name the user gave someone new on this device.
    @discardableResult
    static func pair(
        with code: PairingCode,
        replacingKey: Bool = false,
        scanned: Bool = false,
        localName: String? = nil,
        directory: ProfileDirectory = .shared,
        identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared,
    ) throws -> PiruPerson {
        let person = try file(
            code, replacingKey: replacingKey, scanned: scanned, localName: localName, directory: directory,
            identities: identities, acknowledgments: acknowledgments,
        )
        // The mailboxes shared with them are derived from the identity of the profile paired as,
        // which someone who opened an invite link has not made an invite from yet. A person filed
        // from another owner device's pairing is paired as that pairing's identity, which names
        // no profile here and is never minted on this device.
        if let pairedAs = person.pairedAs, directory.profiles.contains(where: { $0.id == pairedAs }) {
            _ = try? identities.identity(for: pairedAs)
        }
        return person
    }

    /// Throws what ``pair(with:replacingKey:scanned:localName:directory:identities:acknowledgments:)``
    /// refuses, and writes nothing: a code one of this device's profiles shows, or a person
    /// ``ProfileDirectory/checkPerson(personID:name:publicKey:replacingKey:)`` refuses to save.
    static func checkPairing(
        with code: PairingCode, replacingKey: Bool = false, scanned: Bool = false,
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
    ) throws {
        let own = directory.profiles.contains { identities.existingIdentity(for: $0.id)?.personID == code.personID }
        guard !own else { throw SessionSharingError.ownCode }
        if let existing = directory.person(id: code.personID), existing.publicKey == code.publicKey {
            let shownTo = shownProfile(code, scanned: scanned, directory: directory, identities: identities)
            guard shownTo != nil, shownTo != existing.pairedAs else { return }
            return try directory.checkPerson(personID: existing.id, name: existing.theirName, publicKey: existing.publicKey)
        }
        let known = directory.person(id: code.personID)
        try directory.checkPerson(
            personID: code.personID, name: known?.theirName ?? code.name, publicKey: code.publicKey,
            replacingKey: replacingKey,
        )
    }

    /// The profile a scanned code says it was shown back to, when it is one of this device's.
    private static func shownProfile(
        _ code: PairingCode, scanned: Bool, directory: ProfileDirectory, identities: ShareIdentityStore,
    ) -> UUID? {
        guard scanned else { return nil }
        return code.shownTo.flatMap { id in
            directory.profiles.first { identities.existingIdentity(for: $0.id)?.personID == id }?.id
        }
    }

    /// Files the person `code` names, or the one already filed for it.
    private static func file(
        _ code: PairingCode, replacingKey: Bool, scanned: Bool, localName: String?,
        directory: ProfileDirectory, identities: ShareIdentityStore, acknowledgments: SyncPairingAcknowledgments,
    ) throws -> PiruPerson {
        try checkPairing(
            with: code, replacingKey: replacingKey, scanned: scanned, directory: directory, identities: identities,
        )
        let shownTo = shownProfile(code, scanned: scanned, directory: directory, identities: identities)
        if let existing = directory.person(id: code.personID), existing.publicKey == code.publicKey {
            guard let shownTo, shownTo != existing.pairedAs else { return existing }
            return try directory.savePerson(
                personID: existing.id, name: existing.theirName, avatar: existing.profile.avatar,
                publicKey: existing.publicKey, pairedAs: shownTo,
            )
        }
        let known = directory.person(id: code.personID)
        let person = try directory.savePerson(
            personID: code.personID, name: known?.theirName ?? code.name, avatar: known?.profile.avatar ?? code.avatar,
            publicKey: code.publicKey, pairedAs: shownTo, replacingKey: replacingKey, localName: localName,
        )
        // Someone added after the profile's key was rotated was shown its current invite: that is
        // the key they hold, kept unproved, so it never reaches the owner's other devices.
        if known == nil, let profile = person.pairedAs, identities.epoch(for: profile) > 0,
           let current = identities.existingIdentity(for: profile) {
            _ = try? acknowledgments.record(person.id, key: current.publicKey.rawRepresentation, proved: false)
        }
        return person
    }
}
