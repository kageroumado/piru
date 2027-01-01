import Foundation
import Observation
import os
import SwiftData

/// The people on this device and the store each one's journal lives in.
///
/// Owns the registry (``ProfileRegistry``), which profile is active, and the
/// open `ModelContainer`s: the active one the root view hands to SwiftUI, and
/// other profiles' stores opened on demand through
/// ``container(for:writable:)`` and kept for the rest of the process.
///
/// Changing the active profile is ``ProfileSwitcher``'s job; this type only
/// opens the store and records the choice.
///
/// **The lens.** The directory holds every profile on the device, and shows
/// them through one ``JournalLens``: the user's own journals, or the decoy
/// journal alone. ``profiles``, ``owner``, ``people`` and ``everyone`` are all
/// derived through it, so whatever lists profiles (the switcher, backups,
/// exports, the watch binding, reminder sync) shows one lens's people and can
/// never show the other's. Only ``DecoyJournal`` changes the lens, and only
/// the members under "Behind the lens" see past it.
@Observable
@MainActor
final class ProfileDirectory {
    static let shared = ProfileDirectory()

    enum DirectoryError: Error, LocalizedError {
        case ownerCannotBeDeleted
        case unknownProfile
        case emptyName

        var errorDescription: String? {
            switch self {
            case .ownerCannotBeDeleted: String(localized: "This device's own profile can't be deleted.")
            case .unknownProfile: String(localized: "That profile no longer exists.")
            case .emptyName: String(localized: "A profile needs a name.")
            }
        }
    }

    /// Every profile on the device whatever the lens, the owner first.
    private var registry: [PiruProfile] {
        didSet { if registry != oldValue { everyoneRevision &+= 1 } }
    }
    /// Everyone paired with, whatever the lens.
    private var pairedPeople: [PiruPerson] {
        didSet { if pairedPeople != oldValue { everyoneRevision &+= 1 } }
    }
    /// Which journal shows. Changed by ``setLens(_:)`` alone.
    private(set) var lens: JournalLens {
        didSet { if lens != oldValue { everyoneRevision &+= 1 } }
    }
    /// Moves whenever a profile or a paired person changes, or the lens does: work keyed on
    /// who is in ``everyone`` keys on this rather than on the lists, which subscribes a view to
    /// every name and photo in them.
    private(set) var everyoneRevision = 0
    /// Moves when the active profile's store is opened again in place
    /// (``reopenAfterUnlock()``), so the root rebuilds on it.
    private(set) var storeEpoch = 0
    private(set) var activeProfileID: UUID
    /// Whether a linked profile is the one on screen (``activeLinkedPerson``), as a value of
    /// its own: a view that only hides what a linked profile has no part in reads this, and is
    /// left alone when a person's name or photo changes.
    private(set) var showsLinkedProfile = false
    /// Which rows of the journal on screen this device may change (``JournalEditor``), held in
    /// memory as a value of its own. A row asks it in its body: ``JournalEditor/of(_:)`` reads
    /// the profile registry's files on every call, which a scrolling list cannot afford.
    private(set) var shownJournalEditor = JournalEditor.everything
    /// Moves when the people who share their journal with the owner change
    /// (``SyncLinkedSharers``, kept in UserDefaults): what lists them reads it to redraw.
    private(set) var linkedSharersRevision = 0

    /// Every profile of the journal that is showing, its owner first.
    var profiles: [PiruProfile] {
        ProfileRegistry.visible(registry, lens: lens)
    }

    /// People on other devices this one has paired with, in the journal that
    /// is showing. Their profiles hold what they share and draw like anyone's
    /// on a shared session. One who shares their journal with the owner opens
    /// as a linked profile (``linkedMirrors``, ``activeLinkedPerson``); the
    /// rest are no journal here.
    var people: [PiruPerson] {
        let shown = profiles.first?.lens ?? .real
        return pairedPeople.filter { $0.profile.lens == shown }
    }
    /// The store on screen: the active profile's, set by ``openActiveStore()``
    /// before any view reads it, or the demo journal while it shows
    /// (``showDemo(_:)``).
    private(set) var openedActiveContainer: ModelContainer?
    /// The active profile's own store while the demo journal stands in for it.
    private var standingInFor: ModelContainer?
    /// The demo store after it leaves the screen, kept until the next demo replaces it. Never
    /// release it at the swap: the tree that showed it still updates for a moment after, and a
    /// `@Query` updating against a released container traps.
    @ObservationIgnored private var retiredDemo: ModelContainer?

    @ObservationIgnored private var openContainers: [OpenKey: ModelContainer] = [:]
    /// The photos written ahead of the profile that will name them: one picked in an editor that
    /// has yet to save, a backup's while its profiles are restored one by one. The sweep keeps
    /// each until a profile or person names it, so a registry write in between (a paired
    /// person's card arriving under an open editor) leaves the file in place.
    @ObservationIgnored private var heldPhotos: Set<String> = []
    @ObservationIgnored private let directory: URL

    /// The folder holding `profiles.json`, every store and the photos.
    var containerURL: URL {
        directory
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let identities: ShareIdentityStore
    @ObservationIgnored private let opener: (PiruProfile, URL) -> ModelContainer
    /// What ``removePerson(id:)`` asks of sync while the person is still
    /// paired (``SyncPeopleModel/unpair(_:)``).
    @ObservationIgnored private let unpairing: @MainActor (UUID) async throws -> Void
    /// Reads a journal about to be deleted for what must outlive it
    /// (``PublicShareService/journalWillBeDeleted(in:)``).
    @ObservationIgnored private let journalWillBeDeleted: @MainActor (ModelContext) -> Void
    /// Whether the registry and the stores can be read yet. While they can't,
    /// the directory lists the owner alone and opens no store.
    @ObservationIgnored let protectedData: ProtectedData
    /// Whether ``profiles``, ``people`` and ``activeProfileID`` were read from
    /// disk, rather than standing in until the files can be read.
    @ObservationIgnored private var registryLoaded = false

    private struct OpenKey: Hashable {
        let id: UUID
        let writable: Bool
    }

    /// `opener` opens a profile's store for writing; the default runs the
    /// owner's recovery first and publishes an open failure the way launch
    /// always has. `unpairing` runs before a person is removed, and a throw
    /// keeps the person; the default is sync's. `journalWillBeDeleted` reads
    /// each journal before its store is deleted; the default owes its public
    /// links their deletion. Tests pass a directory and defaults of their own,
    /// and a `protectedData` they can hold locked.
    init(
        directory: URL = ProfileRegistry.containerURL,
        defaults: UserDefaults = ProfileRegistry.groupDefaults,
        identities: ShareIdentityStore = .shared,
        protectedData: ProtectedData = .shared,
        opener: ((PiruProfile, URL) -> ModelContainer)? = nil,
        unpairing: (@MainActor (UUID) async throws -> Void)? = nil,
        journalWillBeDeleted: (@MainActor (ModelContext) -> Void)? = nil,
    ) {
        self.directory = directory
        self.defaults = defaults
        // The choices kept on this device alone live in the same container.
        DeviceOnlyDefaults.pair(defaults, in: directory)
        self.identities = identities
        self.protectedData = protectedData
        self.opener = opener ?? Self.openStore
        self.unpairing = unpairing ?? { try await SyncPeopleModel.shared.unpair($0) }
        self.journalWillBeDeleted = journalWillBeDeleted ?? { PublicShareService.shared.journalWillBeDeleted(in: $0) }
        let standIn = PiruProfile.defaultOwner(name: ProfileRegistry.defaultOwnerName)
        registry = [standIn]
        pairedPeople = []
        lens = .real
        activeProfileID = standIn.id
        loadRegistryIfReadable()
    }

    /// Reads the registry once its files can be read. Read on a device not yet
    /// unlocked since it started, `profiles.json` and the App Group defaults
    /// answer as a fresh install would: the owner alone, under the legacy id.
    func loadRegistryIfReadable() {
        guard !registryLoaded, protectedData.isAvailable else { return }
        Self.migrateLegacyOwner(in: directory, defaults: defaults, identities: identities)
        Self.moveDeviceOnlyEntries(in: directory, defaults: defaults)
        Self.deleteSetAsideStores(in: directory)
        registry = ProfileRegistry.loadAll(from: directory)
        pairedPeople = PeopleRegistry.load(from: directory)
        lens = PrivacySettings.lens(defaults: defaults)
        activeProfileID = ProfileRegistry.activeProfileID(defaults: defaults, directory: directory)
        showsLinkedProfile = false
        shownJournalEditor = .everything
        registryLoaded = true
    }

    /// Gives an owner still on the legacy id an id of its own. Its store and
    /// every per-profile key go by the owner's role, so they stay; the sharing
    /// identity, kept by id, is copied to the new id before the registry names
    /// it and dropped from the old one after, so a launch cut short between the
    /// steps loses nothing. A copy that fails leaves the owner on the legacy id
    /// for a later launch to try again.
    private static func migrateLegacyOwner(in directory: URL, defaults: UserDefaults, identities: ShareIdentityStore) {
        guard ProfileRegistry.loadAll(from: directory)[0].id == PiruProfile.legacyOwnerID else { return }
        let newID = UUID()
        let legacy = PiruProfile.legacyOwnerID
        if let data = identities.storage.read(profileID: legacy) {
            do {
                try identities.storage.write(data, profileID: newID)
            } catch {
                Logger.storeRecovery.error(
                    "Owner id migration put off, sharing identity not copied: \(error.localizedDescription, privacy: .public)",
                )
                return
            }
        }
        defaults[.profilesLegacyOwnerSharesPending] = true
        do {
            guard try ProfileRegistry.migrateLegacyOwner(in: directory, newID: newID) != nil else {
                identities.forget(profileID: newID)
                defaults.remove(.profilesLegacyOwnerSharesPending)
                return
            }
            identities.forget(profileID: legacy)
            Logger.storeRecovery.notice("Gave the owner profile an id of its own")
        } catch {
            identities.forget(profileID: newID)
            Logger.storeRecovery.error("Owner id migration failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Moves the decoy journal's profiles, people, active profile and the
    /// keys kept per profile for them out of the files and defaults a device
    /// backup carries, where a build that kept them beside the user's own
    /// wrote them.
    private static func moveDeviceOnlyEntries(in directory: URL, defaults: UserDefaults) {
        do {
            try ProfileRegistry.moveDeviceOnlyProfiles(in: directory)
            try PeopleRegistry.moveDeviceOnlyPeople(in: directory)
        } catch {
            Logger.storeRecovery.error("Decoy entries not moved: \(error.localizedDescription, privacy: .public)")
        }
        ProfileRegistry.moveDeviceOnlyActiveProfile(defaults: defaults, directory: directory)
        let decoys = ProfileRegistry.loadAll(from: directory).filter(\.isDecoy).map(\.id)
            + PeopleRegistry.load(from: directory).filter(\.profile.isDecoy).map(\.id)
        ProfileScope.moveKeys(
            of: decoys, from: [(defaults, .appGroup), (.standard, .standard)],
            into: DeviceOnlyDefaults.beside(defaults).profileValues,
        )
    }

    /// Deletes the stores of deleted profiles and unpaired people that a
    /// build which moved them aside left in the folder
    /// (`<store>.profiledelete-<time>`), with the external-storage folder each
    /// left under its old name while no store of that name is back. They are
    /// told by that name alone, never by which stores the registry lists: a
    /// registry that failed to decode reads as the owner alone.
    private static func deleteSetAsideStores(in directory: URL) {
        let marker = ".profiledelete-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let stores = Set(names.compactMap { name -> String? in
            guard let range = name.range(of: ".store\(marker)") else { return nil }
            return String(name[..<range.lowerBound]) + ".store"
        })
        let orphanedSupport = Set(stores.filter { !names.contains($0) }.map(externalStorageFolder(ofStore:)))
        deleteFiles(in: directory) { $0.contains(".store\(marker)") || orphanedSupport.contains($0) }
    }

    /// The folder SwiftData keeps a store's `.externalStorage` values in, beside
    /// the store: `.<name>_SUPPORT` for `<name>.store`.
    nonisolated static func externalStorageFolder(ofStore storeName: String) -> String {
        let stem = storeName.hasSuffix(".store") ? String(storeName.dropLast(".store".count)) : storeName
        return ".\(stem)_SUPPORT"
    }

    /// Delete every file in `directory` whose name `matches`.
    private static func deleteFiles(in directory: URL, where matches: (String) -> Bool) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where matches(name) {
            do {
                try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            } catch {
                Logger.storeRecovery.error("\(name, privacy: .public) not deleted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Reading

    /// The profile on screen: a journal of this device's, or the linked
    /// profile while one shows (``activeLinkedPerson``).
    var activeProfile: PiruProfile {
        profiles.first { $0.id == activeProfileID } ?? activeLinkedPerson?.profile ?? owner
    }

    /// The paired person whose journal shows as the active profile: a linked
    /// profile, opened with ``activate(_:)`` from ``linkedMirrors``. The
    /// choice lives in this process alone, so a launch, the widgets, the
    /// watch and the extensions keep the journal `profiles.json` names.
    /// `nil` while a journal of this device's shows.
    var activeLinkedPerson: PiruPerson? {
        guard !profiles.contains(where: { $0.id == activeProfileID }) else { return nil }
        return people.first { $0.id == activeProfileID }
    }

    /// Whose device this is, in the journal that is showing: the owner, or
    /// the decoy while the decoy shows.
    var owner: PiruProfile {
        let shown = profiles
        return shown.first(where: \.isOwner) ?? shown.first ?? .defaultOwner(name: ProfileRegistry.defaultOwnerName)
    }

    var hasMultipleProfiles: Bool {
        profiles.count > 1
    }

    var activeContainer: ModelContainer {
        guard let openedActiveContainer else {
            preconditionFailure("ProfileDirectory.openActiveStore() must run before the store is read")
        }
        return openedActiveContainer
    }

    /// The active profile's own store, also while the demo journal shows in
    /// its place: what runs without the screen (a backup, a wake for sync, a
    /// reminder's answer) works in it.
    var journalContainer: ModelContainer? {
        standingInFor ?? openedActiveContainer
    }

    /// Whether the demo journal is on screen in place of the active profile's.
    var showsDemo: Bool {
        standingInFor != nil
    }

    // MARK: - Demo journal

    /// Shows `demo` in place of the active profile's store, which stays open
    /// and stays what ``container(for:writable:)`` answers for that profile, so
    /// sync, sharing and backups keep to the real journal. The root rebuilds
    /// on `demo`. ``DemoJournal`` calls this; nothing else may.
    func showDemo(_ demo: ModelContainer) {
        guard standingInFor == nil, let real = openedActiveContainer else { return }
        try? real.mainContext.save()
        standingInFor = real
        openedActiveContainer = demo
        storeEpoch += 1
    }

    /// Puts the active profile's own store back on screen. Returns it for the
    /// caller to bind, or `nil` when the demo journal was not showing.
    @discardableResult
    func hideDemo() -> ModelContainer? {
        guard let real = standingInFor else { return nil }
        retiredDemo = openedActiveContainer
        standingInFor = nil
        openedActiveContainer = real
        storeEpoch += 1
        return real
    }

    /// A journal's profile, or a paired person's. The legacy owner id finds
    /// the owner.
    func profile(id: UUID) -> PiruProfile? {
        let id = canonical(id)
        return profiles.first { $0.id == id } ?? people.first { $0.id == id }?.profile
    }

    /// `id`, or the owner's for the legacy owner id.
    func canonical(_ id: UUID) -> UUID {
        id == PiruProfile.legacyOwnerID ? owner.id : id
    }

    /// Every journal, then every paired person: whose stores a shared
    /// experience can span.
    var everyone: [PiruProfile] {
        profiles + people.map(\.profile)
    }

    func person(id: UUID) -> PiruPerson? {
        people.first { $0.id == id }
    }

    /// The color `personID` wears here: theirs when paired, else the one
    /// pairing would give them.
    func color(forNewPerson personID: UUID) -> ProfileColor {
        person(id: personID)?.profile.color ?? .next(after: everyone.map(\.color))
    }

    func isPerson(_ id: UUID) -> Bool {
        people.contains { $0.id == id }
    }

    func storeURL(for profile: PiruProfile) -> URL {
        profile.isOwner
            ? directory.appendingPathComponent(StoreRecovery.activeStoreName)
            : directory.appendingPathComponent(profile.storeFileName)
    }

    // MARK: - Behind the lens

    // The members here see past the lens. Each says why it must, and
    // `ProfileLensTests` keeps every other reader on the lensed members above.

    /// Show the other journal. ``DecoyJournal`` calls this, then switches to
    /// that journal's profile; nothing else may.
    func setLens(_ lens: JournalLens) {
        PrivacySettings.setLens(lens, defaults: defaults)
        self.lens = lens
        // Before the store opens, the lens alone decides which journal a
        // launch opens.
        if openedActiveContainer == nil {
            activeProfileID = ProfileRegistry.activeProfileID(defaults: defaults, directory: directory)
            showsLinkedProfile = false
            shownJournalEditor = .everything
        }
    }

    /// The decoy journal's own profile, shown or hidden.
    var decoyProfile: PiruProfile? {
        registry.first(where: \.isDecoy)
    }

    /// The profiles the lens hides right now: the entry and exit steps act on
    /// what belongs to them (pending reminders, caches).
    var hiddenProfiles: [PiruProfile] {
        let shown = Set(profiles.map(\.id))
        return registry.filter { !shown.contains($0.id) }
    }

    /// The store files of the user's own journals, whatever shows: the
    /// journals Piru's own backup carries (``DataExportImport/makeBackupFile(context:directory:forSealedBackup:)``),
    /// so they leave device backups when that backup can restore them
    /// (``DeviceBackupExclusion``).
    ///
    /// What paired people share stays in device backups unless the user wants
    /// nothing there (``pairedStoreFileNames``): Piru's own backup carries no
    /// paired person, so a device backup is its only copy.
    var backedUpStoreFileNames: [String] {
        registry.filter { !$0.isDecoy }.map { storeURL(for: $0).lastPathComponent }
    }

    /// Runs when a store of the user's own journals or a paired person's first
    /// opens in this process, so it takes its device-backup flag at once
    /// rather than at the next exclusion pass (``AppLaunch``).
    static var storeOpened: (@MainActor () -> Void)?

    /// Runs with the main context of each journal of this device's opened for writing, the
    /// decoy's aside, so whatever saves through it is seen by what follows its saves
    /// (``AppLaunch``).
    static var journalOpened: (@MainActor (ModelContext) -> Void)?

    /// The store files of the people paired with the user's own journals.
    /// Device backups carry them unless the user leaves everything out of
    /// those backups (``DeviceBackups/Choice/nothing``).
    var pairedStoreFileNames: [String] {
        pairedPeople.map(\.profile).filter { !$0.isDecoy }.map { storeURL(for: $0).lastPathComponent }
    }

    /// The store files of the decoy journal and of the people paired there,
    /// whatever shows. They are always out of device backups, as the decoy's
    /// profiles and choices are (``ProfileRegistry``, ``DeviceOnlyDefaults``):
    /// a store no backed-up registry lists would point at a decoy. After a
    /// restore Decoy Journal is off, and turning it on makes it again from
    /// its template.
    var decoyStoreFileNames: [String] {
        (registry + pairedPeople.map(\.profile)).filter(\.isDecoy).map { storeURL(for: $0).lastPathComponent }
    }

    /// Flag every file of the decoy's stores out of device backups. SQLite
    /// makes the `-wal` and `-shm` again as it runs, so this runs at every
    /// open of one of them and at every exclusion pass.
    func excludeDecoyStores() {
        DeviceBackupExclusion.apply(excluded: true, storeFileNames: decoyStoreFileNames, container: directory, caches: nil)
    }

    /// Make the decoy journal's profile. It wears the owner's name, avatar
    /// and color, so Settings ▸ Profiles reads the same in both journals.
    @discardableResult
    func addDecoyProfile() throws -> PiruProfile {
        if let decoyProfile { return decoyProfile }
        let realOwner = registry.first(where: \.isOwner) ?? .defaultOwner(name: ProfileRegistry.defaultOwnerName)
        let decoy = PiruProfile.new(
            name: realOwner.name, avatar: realOwner.avatar.withPhoto(nil), color: realOwner.color, role: .decoy,
        )
        try save(registry + [decoy])
        return decoy
    }

    /// The decoy journal's store, opened for writing while it is hidden: the
    /// routine is written into it before it first shows.
    func decoyContainer() -> ModelContainer? {
        decoyProfile.map(writableContainer(for:))
    }

    /// Remove the decoy journal and everything in its lens, with their
    /// stores. The user's own journal must be showing.
    /// Returns the ids of the journals it deleted.
    @discardableResult
    func removeDecoyJournal() throws -> [UUID] {
        precondition(lens == .real, "Show the real journal before removing the decoy")
        let decoys = registry.filter(\.isDecoy) + pairedPeople.map(\.profile).filter(\.isDecoy)
        let people = pairedPeople.filter { !$0.profile.isDecoy }
        try PeopleRegistry.save(people, to: directory)
        pairedPeople = people
        try save(registry.filter { !$0.isDecoy })
        decoys.forEach(deleteJournal(of:))
        #if os(iOS)
            // The watch logs into the decoy's own profile while the decoy
            // shows: the first of them, as ``decoyProfile`` is.
            if let decoy = decoys.first {
                WatchJournalBinding.forget(decoy.id, in: directory, defaults: defaults)
            }
        #endif
        return decoys.map(\.id)
    }

    // MARK: - Opening stores

    /// Open the active profile's store. Called once at launch, once
    /// ``protectedData`` says the files can be read: opened before that, the
    /// store would fall back to an empty in-memory journal.
    @discardableResult
    func openActiveStore() -> ModelContainer {
        assert(protectedData.isAvailable, "The journal opens only once its files can be read")
        loadRegistryIfReadable()
        let container = writableContainer(for: activeProfile)
        openedActiveContainer = container
        remapLegacyOwnerShares()
        return container
    }

    /// Points every inventory item shared with the owner under the legacy id
    /// at the owner's own, once. Only another profile's items can name the
    /// owner, so a device with one profile has nothing to open. A journal whose
    /// save fails keeps the repair pending for the next open.
    private func remapLegacyOwnerShares() {
        guard defaults[.profilesLegacyOwnerSharesPending] else { return }
        let legacy = PiruProfile.legacyOwnerID
        // A one-time repair of the user's own journals, whatever shows.
        let ownerID = ProfileRegistry.ownerID(in: directory)
        var remapped = true
        for profile in registry where !profile.isOwner && !profile.isDecoy {
            let context = writableContainer(for: profile).mainContext
            let items = (try? context.fetch(FetchDescriptor<InventoryItem>())) ?? []
            var changed = false
            for item in items where item.sharedWith.contains(legacy) {
                item.sharedWith = item.sharedWith.map { $0 == legacy ? ownerID : $0 }
                changed = true
            }
            if changed, !context.saveOrLog("remap legacy owner shares") { remapped = false }
        }
        if remapped { defaults.remove(.profilesLegacyOwnerSharesPending) }
    }

    /// A profile's store: the active container for the active profile,
    /// otherwise opened on first use and kept. A read-only request is answered
    /// by a writable container when one is open; a read-only open of a profile
    /// that has never written anything is an empty in-memory store, so reading
    /// someone's journal never creates a file. `nil` for an unknown id, and
    /// while the files can't be read yet (``protectedData``).
    func container(for id: UUID, writable: Bool) -> ModelContainer? {
        guard protectedData.isAvailable else { return nil }
        loadRegistryIfReadable()
        guard let profile = profile(id: id) else { return nil }
        let id = profile.id
        if id == activeProfileID, let journalContainer { return journalContainer }
        if let open = openContainers[OpenKey(id: id, writable: true)] { return open }
        if writable { return writableContainer(for: profile) }
        if let open = openContainers[OpenKey(id: id, writable: false)] { return open }
        let container = Self.openReadOnly(at: storeURL(for: profile))
        openContainers[OpenKey(id: id, writable: false)] = container
        return container
    }

    private func writableContainer(for profile: PiruProfile) -> ModelContainer {
        let key = OpenKey(id: profile.id, writable: true)
        if let open = openContainers[key] { return open }
        let container = ProfileScope.$pinned.withValue(profile.id) {
            opener(profile, storeURL(for: profile))
        }
        openContainers[key] = container
        if profile.isDecoy {
            excludeDecoyStores()
        } else {
            Self.storeOpened?()
            Self.journalOpened?(container.mainContext)
        }
        return container
    }

    /// The owner's store goes through recovery, exactly as launch always did;
    /// anyone else's just opens, creating the file the first time.
    private static func openStore(_ profile: PiruProfile, at url: URL) -> ModelContainer {
        // Sealed, on a locked phone: a stand-in that holds nothing, until the
        // unlock. Opening the real file would fail, and a failed open is how
        // a damaged store is told.
        if StoreSeal.isSealedShut(url) {
            StoreLaunchState.shared.sealedUntilUnlock = true
            return sealedStandIn()
        }
        if profile.isOwner {
            StoreRecovery.prepareCanonicalStore()
        }
        let opened = StoreRecovery.openContainer(at: url)
        if let detail = opened.failureDetail {
            StoreLaunchState.shared.failureDetail = detail
            StoreLaunchState.shared.storeUnavailable = true
        }
        return opened.container
    }

    private static func sealedStandIn() -> ModelContainer {
        do {
            return try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
            )
        } catch {
            fatalError("Failed to create even an in-memory ModelContainer: \(error)")
        }
    }

    /// The phone unlocked while the app was running on the sealed stand-in:
    /// open the real stores. Returns the active one for the caller to bind,
    /// or `nil` when nothing was sealed shut.
    func reopenAfterUnlock() -> ModelContainer? {
        guard StoreLaunchState.shared.sealedUntilUnlock, !StoreSeal.isSealedShut(storeURL(for: activeProfile)) else {
            return nil
        }
        StoreLaunchState.shared.sealedUntilUnlock = false
        openContainers.removeAll()
        let container = writableContainer(for: activeProfile)
        openedActiveContainer = container
        storeEpoch += 1
        return container
    }

    private static func openReadOnly(at url: URL) -> ModelContainer {
        if FileManager.default.fileExists(atPath: url.path), StoreHealth.isReadable(at: url),
           let container = try? ModelContainer(
               for: Schema(PiruSchema.models), configurations: StoreRecovery.probeConfiguration(at: url),
           ) {
            return container
        }
        do {
            return try ModelContainer(
                for: Schema(PiruSchema.models),
                configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
            )
        } catch {
            fatalError("Failed to create even an in-memory ModelContainer: \(error)")
        }
    }

    // MARK: - Activating

    /// Make `id` the active profile and open its store. Returns the store, or
    /// `nil` when `id` is already active or unknown, or the files can't be read
    /// yet. Binding the singletons and running the store's passes is
    /// ``ProfileSwitcher``'s.
    ///
    /// `id` is a journal of this device's, recorded in `profiles.json`, or a
    /// linked profile (one of ``linkedMirrors``), which is recorded in this
    /// process alone (``ProfileScope/linkedProfile``): `profiles.json` keeps
    /// the journal it named.
    func activate(_ id: UUID) -> ModelContainer? {
        guard protectedData.isAvailable else { return nil }
        loadRegistryIfReadable()
        let id = canonical(id)
        guard id != activeProfileID else { return nil }
        let linked = switchableLinkedProfiles.first { $0.id == id }
        guard let profile = profiles.first(where: { $0.id == id }) ?? linked else { return nil }
        // While the demo journal shows, the profile being left keeps its own store: the demo goes
        // with the switch and is never filed as anyone's.
        if let previous = standingInFor ?? openedActiveContainer {
            previous.mainContext.saveOrLog("switch profile")
            openContainers[OpenKey(id: activeProfileID, writable: true)] = previous
        }
        standingInFor = nil
        let container = writableContainer(for: profile)
        if linked == nil {
            ProfileRegistry.setActiveProfileID(id, defaults: defaults, directory: directory)
        }
        ProfileScope.linkedProfile = linked
        openedActiveContainer = container
        activeProfileID = id
        showsLinkedProfile = linked != nil
        refreshShownJournalEditor()
        return container
    }

    // MARK: - Editing

    /// Add a person. Their store is created the first time it is opened.
    @discardableResult
    func addProfile(name: String, avatar: ProfileAvatar? = nil, color: ProfileColor? = nil) throws -> PiruProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DirectoryError.emptyName }
        // A profile belongs to the journal it was added in.
        let profile = PiruProfile.new(
            name: trimmed,
            avatar: avatar ?? .monogram(for: trimmed),
            color: color ?? .next(after: profiles.map(\.color)),
            role: owner.role,
        )
        try save(registry + [profile])
        return profile
    }

    /// Replace a profile's name, avatar and color. The id and store stay.
    func update(_ profile: PiruProfile) throws {
        guard profiles.contains(where: { $0.id == profile.id }),
              let index = registry.firstIndex(where: { $0.id == profile.id }) else { throw DirectoryError.unknownProfile }
        var updated = profile
        updated.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.role = registry[index].role
        guard !updated.name.isEmpty else { throw DirectoryError.emptyName }
        var next = registry
        let previous = next[index]
        next[index] = updated
        try save(next)
        ownerCardChanged(from: previous, to: updated)
    }

    /// Remove a person and delete their journal. The active profile must be
    /// switched away from first.
    func deleteProfile(id: UUID) throws {
        guard let profile = profiles.first(where: { $0.id == canonical(id) }) else { throw DirectoryError.unknownProfile }
        guard profile.id != owner.id else { throw DirectoryError.ownerCannotBeDeleted }
        precondition(id != activeProfileID, "Switch away from a profile before deleting it")
        try save(registry.filter { $0.id != id })
        deleteJournal(of: profile)
        Logger.storeRecovery.notice("Deleted a profile")
    }

    /// Let go of `profile`'s store and delete what this device keeps for its
    /// journal: the store and whatever sits beside it under its name, its
    /// `-wal` and `-shm` among them, the folder its external-storage values
    /// are kept in, and the keys kept under its id. A journal the user
    /// deleted is never moved aside: nothing lists such a copy, so nothing
    /// would ever remove it.
    ///
    /// The journal is read first (``journalWillBeDeleted``), through the
    /// container already open for it or one opened to read it, so the public
    /// links it holds are owed their deletion before their rows are gone.
    private func deleteJournal(of profile: PiruProfile) {
        let url = storeURL(for: profile)
        let open = openContainers[OpenKey(id: profile.id, writable: true)]
            ?? openContainers[OpenKey(id: profile.id, writable: false)]
        if let container = open ?? (FileManager.default.fileExists(atPath: url.path) ? Self.openReadOnly(at: url) : nil) {
            journalWillBeDeleted(container.mainContext)
        }
        for writable in [true, false] {
            openContainers.removeValue(forKey: OpenKey(id: profile.id, writable: writable))
        }
        let store = storeURL(for: profile).lastPathComponent
        let support = Self.externalStorageFolder(ofStore: store)
        Self.deleteFiles(in: directory) { $0.hasPrefix(store) || $0 == support }
        StoreHealth.forgetCheck(ofStore: store, checkedFiles: DeviceOnlyDefaults.beside(defaults))
        for domain in [defaults, UserDefaults.standard] {
            ProfileScope.removeKeys(for: profile.id, from: domain)
        }
    }

    /// Put a backup's profile in place as `id`. An existing profile with that
    /// id keeps its store, and takes the backup's name, avatar and color only
    /// with `takingDetails`; any other id becomes a new profile on a store of
    /// its own.
    func restoreProfile(_ incoming: PiruProfile, as id: UUID, takingDetails: Bool) throws {
        var next = registry
        if let index = next.firstIndex(where: { $0.id == id }) {
            // A profile of the other journal is no profile here.
            guard takingDetails, profiles.contains(where: { $0.id == id }) else { return }
            next[index].name = incoming.name
            next[index].avatar = incoming.avatar
            next[index].color = incoming.color
        } else {
            var restored = incoming.reidentified(as: id, asOwner: false)
            restored.role = owner.role
            next.append(restored)
        }
        try save(next)
    }

    // MARK: - People

    /// Whether `name` reads as a name someone added already shows under, theirs or the one
    /// given them here. A second person is added only under a name this is false for, and a
    /// person's card renames them only to one (`besides` is that person).
    func isPersonNameTaken(_ name: String, besides person: UUID? = nil) -> Bool {
        people.contains {
            $0.id != person
                && (PairingCode.namesLookAlike($0.profile.name, name) || PairingCode.namesLookAlike($0.theirName, name))
        }
    }

    /// Whether `name` reads as the name of a profile kept on this device, the owner's included,
    /// whatever journal shows. A card never renames a person to one: the switcher lists them
    /// beside those profiles, and two entries that read alike would let one pass for the other.
    func isLocalProfileName(_ name: String) -> Bool {
        registry.contains { PairingCode.namesLookAlike($0.name, name) }
    }

    /// Throws what ``savePerson(personID:name:avatar:publicKey:pairedAs:replacingKey:localName:)``
    /// refuses, and writes nothing: a name that cleans to nothing, the id of a profile, someone
    /// paired in the other journal, or a new key for someone paired without `replacingKey`.
    func checkPerson(personID: UUID, name: String, publicKey: Data, replacingKey: Bool = false) throws {
        guard !PairingCode.cleanName(name).isEmpty else { throw DirectoryError.emptyName }
        guard personID != PiruProfile.legacyOwnerID, !registry.contains(where: { $0.id == personID }) else {
            throw DirectoryError.unknownProfile
        }
        guard let paired = pairedPeople.first(where: { $0.id == personID }) else { return }
        // Paired in the other journal: no person here.
        guard paired.profile.lens == owner.lens else { throw DirectoryError.unknownProfile }
        guard paired.publicKey == publicKey || replacingKey else {
            throw SessionSharingError.keyChanged(name: paired.profile.name)
        }
    }

    /// Pair with someone, or take a newer name and avatar for someone already
    /// paired. A person keeps the color this device gave them, and the name
    /// the user gave them here (``PiruPerson/localName``).
    ///
    /// A paired person's key changes only with `replacingKey`: anyone can make
    /// a code or a share that claims someone's person id, so a new key for a
    /// known person needs the user's explicit yes, never a silent overwrite.
    ///
    /// `pairedAs` is the local profile known to hold the key they have for
    /// this phone; `nil` keeps the one already recorded, or for someone new,
    /// takes the active profile, whose code is the one shown back to them.
    ///
    /// `localName` shows them under a name of the user's on this device from this save on
    /// (``PiruPerson/localName``); `nil` leaves the name they show under as it is.
    @discardableResult
    func savePerson(
        personID: UUID, name: String, avatar: ProfileAvatar, publicKey: Data, pairedAs: UUID? = nil,
        replacingKey: Bool = false, localName: String? = nil,
    ) throws -> PiruPerson {
        try checkPerson(personID: personID, name: name, publicKey: publicKey, replacingKey: replacingKey)
        let trimmed = PairingCode.cleanName(name)
        let shownAs = localName.map(PairingCode.cleanName).flatMap { $0.isEmpty ? nil : $0 }
        var next = pairedPeople
        var person: PiruPerson
        if let index = next.firstIndex(where: { $0.id == personID }) {
            var updated = next[index]
            updated.take(theirName: trimmed)
            // The photo comes only with the person's card (``take(_:photo:from:key:)``).
            updated.profile.avatar = PairingCode.cleanAvatar(avatar, name: trimmed).withPhoto(updated.profile.avatar.photo)
            person = PiruPerson(
                profile: updated.profile, ownName: updated.ownName, publicKey: publicKey, pairedAt: updated.pairedAt,
                pairedAs: pairedAs ?? updated.pairedAs,
            )
            if let shownAs { person.setLocalName(shownAs) }
            next[index] = person
        } else {
            var paired = PiruPerson.new(
                personID: personID,
                name: trimmed,
                avatar: PairingCode.cleanAvatar(avatar, name: trimmed),
                color: color(forNewPerson: personID),
                publicKey: publicKey,
            )
            // A person belongs to the journal they were paired in.
            paired.profile.role = owner.role
            paired.pairedAs = pairedAs ?? (activeLinkedPerson == nil ? activeProfileID : owner.id)
            if let shownAs { paired.setLocalName(shownAs) }
            person = paired
            next.append(person)
        }
        try PeopleRegistry.save(next, to: directory)
        pairedPeople = next
        refreshLinkedScope()
        return person
    }

    func linkedSharersChanged() {
        linkedSharersRevision &+= 1
        refreshShownJournalEditor()
    }

    /// Brings ``shownJournalEditor`` in line with the profile on screen and the sharers on record.
    private func refreshShownJournalEditor() {
        let next = SyncLinkedSharers.me(for: activeProfileID).map(JournalEditor.authoredBy)
            ?? (showsLinkedProfile ? .nothing : .everything)
        if next != shownJournalEditor { shownJournalEditor = next }
    }

    /// Keeps ``ProfileScope/linkedProfile`` in step with the linked profile on screen after its
    /// person record changed: notification titles and anything else that names it read it there.
    private func refreshLinkedScope() {
        guard let linked = activeLinkedPerson, ProfileScope.linkedProfile?.id == linked.id else { return }
        ProfileScope.linkedProfile = linked.profile
    }

    /// Shows `id` under `name` on this device, whatever they call themselves;
    /// `nil` or an empty name shows them under their own again.
    func setLocalName(_ name: String?, forPerson id: UUID) throws {
        guard let index = pairedPeople.firstIndex(where: { $0.id == id }), person(id: id) != nil else {
            throw DirectoryError.unknownProfile
        }
        let cleaned = name.map(PairingCode.cleanName) ?? ""
        var next = pairedPeople
        next[index].setLocalName(cleaned.isEmpty ? nil : cleaned)
        guard next[index] != pairedPeople[index] else { return }
        try PeopleRegistry.save(next, to: directory)
        pairedPeople = next
        refreshLinkedScope()
    }

    /// Names person `id` `name` on this device; emptied, they show under their own name. Saves
    /// nothing when the name shown would read as someone else's here: a name like another
    /// person's, or none while their own name is like another person's. `true` when it saved.
    @discardableResult
    func renamePerson(id: UUID, to name: String) -> Bool {
        guard let person = person(id: id) else { return false }
        let cleaned = PairingCode.cleanName(name)
        guard !isPersonNameTaken(cleaned.isEmpty ? person.theirName : cleaned, besides: id) else { return false }
        do {
            try setLocalName(cleaned.isEmpty ? nil : cleaned, forPerson: id)
        } catch {
            return false
        }
        return true
    }

    /// Unpair someone and delete what they shared. Sync first stops sharing the owner's
    /// journal with them and leaves any journal they share, while they are
    /// still paired. Their linked profile must be switched away from first
    /// (``ProfileSwitcher/leaveLinkedProfile(_:directory:)``).
    func removePerson(id: UUID) async throws {
        guard person(id: id) != nil else { throw DirectoryError.unknownProfile }
        if !owner.isDecoy {
            try await unpairing(id)
        }
        guard let person = person(id: id) else { return }
        // Their journal on screen is a store in use: it is left before its person goes, never
        // deleted under the screen.
        guard id != activeProfileID else { throw CancellationError() }
        let next = pairedPeople.filter { $0.id != id }
        try PeopleRegistry.save(next, to: directory)
        pairedPeople = next
        AlwaysTogether.stop(id, directory: self)
        AlwaysTogetherStore.shared.forget(id)
        SyncHelloStore.shared.forget(id)
        sweepPhotos()
        deleteJournal(of: person.profile)
    }

    /// Puts `person` in place of the paired person with their id, as it stands.
    func replacePerson(_ person: PiruPerson) throws {
        guard let index = pairedPeople.firstIndex(where: { $0.id == person.id }) else { throw DirectoryError.unknownProfile }
        var next = pairedPeople
        next[index] = person
        try PeopleRegistry.save(next, to: directory)
        pairedPeople = next
        refreshLinkedScope()
        sweepPhotos()
    }

    private func save(_ next: [PiruProfile]) throws {
        try ProfileRegistry.save(next, to: directory)
        registry = ProfileRegistry.normalized(next)
        sweepPhotos()
    }

    /// Writes a photo picked in an editor and answers its file name, which the profile takes on
    /// Save. Until then the sweep keeps the file (``heldPhotos``).
    func writePickedPhoto(_ data: Data, fileExtension: String) throws -> String {
        let name = try ProfilePhotoStore.write(data, fileExtension: fileExtension, in: directory)
        heldPhotos.insert(name)
        return name
    }

    /// Writes a backup's photo under the name its profile carries. The sweep keeps the file
    /// until that profile is restored (``heldPhotos``).
    func writeRestoredPhoto(_ data: Data, named name: String) throws {
        try ProfilePhotoStore.write(data, named: name, in: directory)
        heldPhotos.insert(name)
    }

    /// Removes the photos no profile or person names and none is held for (``heldPhotos``).
    /// Runs only after a write: a registry that failed to decode reads as the owner alone, and
    /// a sweep then would take everyone else's photo. Every profile's and person's photo is
    /// kept, whatever the lens shows.
    private func sweepPhotos() {
        let everyone = registry + pairedPeople.map(\.profile)
        heldPhotos.subtract(everyone.compactMap(\.avatar.photo))
        ProfilePhotoStore.sweep(keeping: everyone, and: heldPhotos, in: directory)
        // A photo only the decoy journal names would be a file no profile in
        // a device backup names.
        for name in everyone.filter(\.isDecoy).compactMap(\.avatar.photo) {
            var url = ProfilePhotoStore.url(named: name, in: directory)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }
}
