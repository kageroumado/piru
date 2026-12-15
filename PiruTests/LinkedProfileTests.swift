import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

/// A linked profile: the profile of someone who shares their journal with the owner, on screen in
/// place of the owner's. The choice lives in this process alone, sync keeps running over the
/// owner's store, and only the rows the owner authored can change.
@Suite("Profiles — a linked profile on screen", .serialized, .ownLinkedProfile)
@MainActor
struct LinkedProfileTests {
    private struct Fixture {
        let directory: ProfileDirectory
        let folder: URL
        let defaults: UserDefaults
        let link: SyncLinkedJournal
    }

    /// A directory with one paired person whose journal is shared with the owner. Every test
    /// clears the shared state it sets with ``tearDown()``.
    private func makeFixture() throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("linked-profile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.linked-profile.\(UUID().uuidString)"))
        let directory = ProfileDirectory(
            directory: folder, defaults: defaults, identities: ShareIdentityStore(storage: InMemoryShareIdentityStorage()),
        ) { _, url in
            StoreRecovery.openContainer(at: url).container
        }
        directory.openActiveStore()
        let sam = ShareIdentity.make()
        let person = try directory.savePerson(
            personID: sam.personID, name: "Sam", avatar: .monogram(for: "Sam"), publicKey: sam.publicKey.rawRepresentation,
            pairedAs: directory.owner.id,
        )
        let link = SyncLinkedJournal(
            journal: UUID(), sharer: person.id, me: UUID(), sharerName: "Sam", sharerKey: sam.publicKey.rawRepresentation,
        )
        SyncLinkedSharers.record([link])
        return Fixture(directory: directory, folder: folder, defaults: defaults, link: link)
    }

    private func tearDown() {
        ProfileScope.linkedProfile = nil
        SyncLinkedSharers.record([])
    }

    @Test
    func `Activating a linked profile shows the sharer's journal and records it in this process alone`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let owner = directory.owner
        #expect(directory.linkedMirrors.map(\.id) == [fixture.link.sharer])

        #expect(directory.activate(fixture.link.sharer) != nil)
        #expect(directory.activeProfileID == fixture.link.sharer)
        #expect(directory.activeProfile.id == fixture.link.sharer)
        #expect(directory.activeLinkedPerson?.id == fixture.link.sharer)
        #expect(ProfileScope.linkedProfile?.id == fixture.link.sharer)
        #expect(ProfileScope.currentID == fixture.link.sharer)
        #expect(ProfileScope.$pinned.withValue(owner.id) { ProfileScope.currentID } == owner.id)

        // profiles.json keeps the owner: a launch opens the owner's journal.
        #expect(ProfileRegistry.activeProfileID(defaults: fixture.defaults, directory: fixture.folder) == owner.id)

        #expect(directory.activate(owner.id) != nil)
        #expect(directory.activeLinkedPerson == nil)
        #expect(ProfileScope.linkedProfile == nil)
        #expect(directory.activeProfile.id == owner.id)
    }

    @Test
    func `Only a linked mirror activates among the paired people`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let other = try fixture.directory.savePerson(
            personID: UUID(), name: "Ely", avatar: .monogram(for: "Ely"), publicKey: Data(repeating: 2, count: 32),
            pairedAs: fixture.directory.owner.id,
        )
        #expect(fixture.directory.activate(other.id) == nil)
        #expect(!ProfileSwitcher.isSwitchable(other.id, directory: fixture.directory))
        #expect(ProfileSwitcher.isSwitchable(fixture.link.sharer, directory: fixture.directory))
    }

    @Test
    func `Sync keeps running over the owner's store while a linked profile shows`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let ownerStore = directory.activeContainer
        #expect(directory.syncsOwnerJournal == SyncCoordinator.isConfigured)
        #expect(directory.showsSyncedOwnerJournal == SyncCoordinator.isConfigured)

        let mirror = try #require(directory.activate(fixture.link.sharer))
        #expect(directory.syncsOwnerJournal == SyncCoordinator.isConfigured)
        #expect(!directory.showsSyncedOwnerJournal)
        #expect(directory.linkedMirrors.map(\.id) == [fixture.link.sharer])
        #expect(directory.syncContainer === ownerStore)
        #expect(AppLaunch.syncedJournal(opened: mirror, directory: directory) === ownerStore)

        // A local profile of the owner's takes no sync, as before.
        let alice = try directory.addProfile(name: "Alice")
        let aliceStore = try #require(directory.activate(alice.id))
        #expect(!directory.syncsOwnerJournal)
        #expect(!directory.showsSyncedOwnerJournal)
        #expect(directory.linkedMirrors.isEmpty)
        #expect(AppLaunch.syncedJournal(opened: aliceStore, directory: directory) === aliceStore)
    }

    @Test
    func `In a linked journal only the rows the owner authored can change`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let link = fixture.link
        let mine = SyncAuthorship.id(for: link.me)
        let theirs = UUID()

        let editor = JournalEditor.of(link.sharer)
        #expect(editor == .authoredBy(link.me))
        #expect(editor.canEdit(mine))
        #expect(!editor.canEdit(theirs))
        #expect(!editor.canEditAll([mine, theirs]))
        #expect(JournalEditor.of(fixture.directory.owner.id) == .everything)

        let mineEntry = DoseEntry(substance: "Mine", amount: 1)
        mineEntry.id = mine
        let theirEntry = DoseEntry(substance: "Sam's", amount: 1)
        ProfileScope.$pinned.withValue(link.sharer) {
            #expect(mineEntry.isEditableHere)
            #expect(!theirEntry.isEditableHere)
        }
        #expect(theirEntry.isEditableHere)

        // A linked profile on screen whose owner id is not known lets nothing change.
        SyncLinkedSharers.record([])
        ProfileScope.linkedProfile = fixture.directory.person(id: link.sharer)?.profile
        #expect(JournalEditor.of(link.sharer) == .nothing)
    }

    /// The Journal's list and timeline rebuild the whole journal on screen when their key moves.
    @Test
    func `A commit to another journal leaves the revision of the journal on screen`() {
        let log = DoseLogService.shared
        let other = UUID()
        defer { ProfileRegistry.groupDefaults.removeObject(forKey: ProfileScope.key("doseLogStoreGeneration", for: other)) }
        let all = log.revision
        let shown = log.shownRevision

        log.changed(in: other)
        #expect(log.revision == all + 1)
        #expect(log.shownRevision == shown)

        log.changed(in: ProfileScope.activeID)
        #expect(log.shownRevision == shown + 1)
        log.changed()
        #expect(log.shownRevision == shown + 2)
        log.storeSwitched()
        #expect(log.revision == all + 4)
        #expect(log.shownRevision == shown + 3)
    }

    /// Rows ask the directory in their bodies; services ask ``JournalEditor/of(_:)``. Both give one answer.
    @Test
    func `The directory holds the editor of the journal on screen`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let link = fixture.link
        let mine = SyncAuthorship.id(for: link.me)
        #expect(directory.shownJournalEditor == .everything)
        #expect(directory.canEditShown(UUID()))

        #expect(directory.activate(link.sharer) != nil)
        #expect(directory.shownJournalEditor == .authoredBy(link.me))
        #expect(directory.shownJournalEditor == JournalEditor.of())
        #expect(directory.canEditShown(mine))
        #expect(!directory.canEditShown(UUID()))

        let session = Session(id: mine, startDate: .now)
        #expect(directory.canEditShownThroughout(session) == session.isEditableThroughout)
        #expect(!directory.canEditShownThroughout(Session(id: UUID(), startDate: .now)))

        // The sharer's record of the owner goes: nothing in the linked journal can change.
        SyncLinkedSharers.record([])
        directory.linkedSharersChanged()
        #expect(directory.shownJournalEditor == .nothing)
        #expect(directory.shownJournalEditor == JournalEditor.of())

        #expect(directory.activate(directory.owner.id) != nil)
        #expect(directory.shownJournalEditor == .everything)
    }

    /// The For chip and a linked profile on screen both log through ``DoseLogService/logBatch``:
    /// the dose and the session it opens are the owner's in the sharer's journal, and no live
    /// session of the owner's takes it. The check-ins, reminders and inventory it skips act on
    /// systems this harness does not reach.
    @Test
    func `A dose logged in a linked profile is the owner's and joins no live session`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let mirror = try #require(fixture.directory.activate(fixture.link.sharer))
        #expect(!DoseLogService.takesBookkeeping(ProfileScope.currentID))
        let context = mirror.mainContext
        let entry = DoseEntry(substance: "Caffeine", amount: 100)

        DoseLogService.shared.logBatch([(entry: entry, substance: nil)], colors: [], in: context)

        let saved = try #require(ModelContext(mirror).fetch(FetchDescriptor<DoseEntry>()).first { $0.id == entry.id })
        #expect(SyncAuthorship.isBound(saved.id, to: fixture.link.me))
        #expect(entry.isEditableHere)
        let session = try #require(entry.session)
        #expect(SyncAuthorship.isBound(session.id, to: fixture.link.me))
        #expect(session.isEditableHere)
        let joinedLiveSession = ActiveSessionManager.shared.activeEntries.contains { $0.snapshot.id == entry.id }
        #expect(!joinedLiveSession)
    }

    /// A note and a summary the owner writes in a linked journal are bound to the owner, so the
    /// owner can edit them; a sharer's session gets no summary note from this device.
    @Test
    func `A note the owner adds in a linked journal stays the owner's to edit`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let context = try #require(fixture.directory.activate(fixture.link.sharer)).mainContext
        let mine = Session(id: SyncAuthorship.id(for: fixture.link.me), startDate: .now.addingTimeInterval(-3600))
        let theirs = Session(startDate: .now.addingTimeInterval(-7200), note: "Their summary")
        context.insert(mine)
        context.insert(theirs)
        try context.save()

        let note = try #require(SessionNoteService.add(to: mine, timestamp: .now, text: "Felt it"))
        #expect(SyncAuthorship.isBound(note.id, to: fixture.link.me))
        #expect(note.isEditableHere)

        SessionNoteService.setSummary("A good one", for: mine)
        let summary = try #require(SessionNoteService.summaryNote(of: mine))
        #expect(SyncAuthorship.isBound(summary.id, to: fixture.link.me))
        #expect(summary.isEditableHere)

        #expect(SessionNoteService.add(to: theirs, timestamp: .now, text: "Not mine") == nil)
        #expect(SessionNoteService.ensureSummaryNote(for: theirs) == nil)
        #expect((theirs.notes ?? []).isEmpty)
    }

    /// Splitting one of the owner's sessions in a linked journal makes a session bound to the
    /// owner, which stays editable with everything moved into it.
    @Test
    func `A session the owner splits in a linked journal stays the owner's to edit`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let context = try #require(fixture.directory.activate(fixture.link.sharer)).mainContext
        let me = fixture.link.me
        let session = Session(id: SyncAuthorship.id(for: me), startDate: .now.addingTimeInterval(-7200))
        context.insert(session)
        let first = DoseEntry(substance: "Caffeine", amount: 100, timestamp: .now.addingTimeInterval(-7200))
        let second = DoseEntry(substance: "Caffeine", amount: 50, timestamp: .now.addingTimeInterval(-3600))
        for dose in [first, second] {
            dose.id = SyncAuthorship.id(for: me)
            context.insert(dose)
            dose.session = session
        }
        try context.save()
        #expect(session.isEditableThroughout)

        let split = try #require(SessionService.split(session, at: second, in: context))
        #expect(SyncAuthorship.isBound(split.id, to: me))
        #expect(split.isEditableHere)
        #expect(split.isEditableThroughout)
        let moved = split.orderedDoses.map(\.id)
        #expect(moved == [second.id])
    }

    @Test
    func `Ending the mirror on screen switches to the owner first`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let owner = directory.owner
        _ = try #require(directory.activate(fixture.link.sharer))

        try SyncLinkedMirror.endMirror(fixture.link, directory: directory)
        #expect(directory.activeProfileID == owner.id)
        #expect(directory.activeLinkedPerson == nil)
        #expect(ProfileScope.linkedProfile == nil)
    }

    @Test
    func `Leaving another sharer's profile leaves the one on screen`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        _ = try #require(directory.activate(fixture.link.sharer))
        ProfileSwitcher.leaveLinkedProfile(UUID(), directory: directory)
        #expect(directory.activeProfileID == fixture.link.sharer)
    }

    /// Add People adds a linked profile to the owner's session and takes them out, with no session
    /// of theirs needed. A local profile is linked by its session instead, and a linked profile on
    /// screen holds no audience.
    @Test
    func `Add People adds a linked profile to a session and takes them out`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let context = directory.activeContainer.mainContext
        let session = Session(startDate: .now)
        context.insert(session)
        try context.save()
        #expect(SessionAudience.linkedPeople(directory: directory).map(\.id) == (SyncCoordinator.isConfigured ? [sam] : []))

        try SessionAudience.add(sam, to: session, directory: directory)
        try SessionAudience.add(sam, to: session, directory: directory)
        #expect(session.audiencePeople == [sam])
        #expect(try context.fetch(FetchDescriptor<SessionAudienceMember>()).count == 1)

        let alice = try directory.addProfile(name: "Alice")
        try SessionAudience.add(alice.id, to: session, directory: directory)
        #expect(session.audiencePeople == [sam])

        try SessionAudience.remove(sam, from: session, directory: directory)
        #expect(session.audiencePeople.isEmpty)
        #expect(try context.fetch(FetchDescriptor<SessionAudienceMember>()).isEmpty)

        _ = try #require(directory.activate(sam))
        #expect(!SessionAudience.canHold(sam, directory: directory))
    }

    /// Add People is offered with a linked person, whatever they see of the journal.
    @Test
    func `Add People is offered for a linked person who sees everything`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        guard SyncCoordinator.isConfigured else {
            #expect(!SessionAudience.offersAddPeople(directory: directory))
            return
        }
        // Someone who sees the whole journal is still offered: adding marks who the owner was with.
        #expect(SessionAudience.offersAddPeople(directory: directory))
    }

    /// A dose logged For a linked profile during the owner's live session joins their session to it
    /// as one shared experience and adds them to the live session's audience. Taking them out takes
    /// the owner's experience out of their journal, so the session stops reaching them.
    @Test
    func `The For chip adds a linked profile to the live session's audience`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let context = directory.activeContainer.mainContext
        let live = Session(startDate: .now)
        context.insert(live)
        try context.save()

        let recipient = try #require(DoseRecipient.other(sam, directory: directory))
        recipient.log([(entry: DoseEntry(substance: "Caffeine", amount: 100), substance: nil)], liveSession: live)

        #expect(live.audiencePeople == [sam])
        let experience = try #require(live.sharedExperienceID)
        let theirs = try recipient.context.fetch(FetchDescriptor<Session>())
        #expect(theirs.map(\.sharedExperienceID) == [experience])
        let saved = try #require(ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>()).first)
        #expect(saved.person == sam)
        #expect(saved.session?.id == live.id)

        try SessionAudience.remove(sam, from: live, directory: directory)
        #expect(live.sharedExperienceID == nil)
        let after = try #require(directory.container(for: sam, writable: false)).mainContext
        let theirsAfter = try after.fetch(FetchDescriptor<Session>()).compactMap(\.sharedExperienceID)
        #expect(theirsAfter.count == 1)
        #expect(!theirsAfter.contains(experience))
    }

    /// A session of `person`'s in their journal: one dose, `minutes` from now.
    @discardableResult
    private func theirSession(
        _ person: UUID, minutes: Double, experience: UUID? = nil, directory: ProfileDirectory,
    ) throws -> Session {
        let container = try #require(directory.container(for: person, writable: true))
        let context = container.mainContext
        let when = Date.now.addingTimeInterval(minutes * 60)
        let session = Session(startDate: when)
        session.sharedExperienceID = experience
        context.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: when)
        context.insert(dose)
        dose.session = session
        session.refreshDoseBounds()
        try ProfileScope.$pinned.withValue(person) { try context.save() }
        return session
    }

    /// The owner's session with one dose, `minutes` from now.
    private func ownSession(minutes: Double, directory: ProfileDirectory) throws -> Session {
        let context = directory.activeContainer.mainContext
        let when = Date.now.addingTimeInterval(minutes * 60)
        let session = Session(startDate: when)
        context.insert(session)
        let dose = DoseEntry(substance: "Caffeine", amount: 100, timestamp: when)
        context.insert(dose)
        dose.session = session
        session.refreshDoseBounds()
        try context.save()
        return session
    }

    /// Marking someone the owner was with shows the session they logged around then on the graph
    /// and the Journal row, with nothing written to their journal; taking them out ends it.
    @Test
    func `Marking a linked profile shows their session from that time`() async throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let mine = try ownSession(minutes: -60, directory: directory)
        let theirs = try theirSession(sam, minutes: -50, directory: directory)
        try theirSession(sam, minutes: -60 * 30, directory: directory)

        try SessionAudience.add(sam, to: mine, directory: directory)
        let experience = try #require(mine.sharedExperienceID)
        #expect(theirs.sharedExperienceID == nil)

        let store = SharedExperienceStore(directory: directory)
        let participants = await store.participants(for: experience)
        #expect(participants.map(\.id) == [sam])
        #expect(participants.first?.snapshot.sessionID == theirs.id)
        await store.refreshIndex()
        #expect(store.participantsBySession == [mine.id: [sam]])

        try SessionAudience.remove(sam, from: mine, directory: directory)
        #expect(mine.sharedExperienceID == nil)
        store.invalidate()
        await store.refreshIndex()
        #expect(store.participantsBySession.isEmpty)
    }

    /// A session someone was marked in before marking gave it a shared experience gets one at
    /// launch, so the other person's session shows on it; an unmarked session gets none.
    @Test
    func `A marked session without a shared experience gets one at launch`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let marked = try ownSession(minutes: -120, directory: directory)
        let alone = try ownSession(minutes: -60 * 30, directory: directory)
        marked.addToAudience(fixture.link.sharer)
        try directory.activeContainer.mainContext.save()
        #expect(marked.sharedExperienceID == nil)

        SessionAudience.giveMarkedSessionsExperiences(in: directory.activeContainer.mainContext)
        #expect(marked.sharedExperienceID != nil)
        #expect(alone.sharedExperienceID == nil)
    }

    /// Someone who marked the owner first carries a shared experience on their session. Marking them
    /// back never takes their id, which would send the session to whoever else's journal carries
    /// it, and they still show by time.
    @Test
    func `Marking a linked profile never takes the experience their session carries`() async throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let theirID = UUID()
        let mine = try ownSession(minutes: -60, directory: directory)
        let theirs = try theirSession(sam, minutes: -40, experience: theirID, directory: directory)

        try SessionAudience.add(sam, to: mine, directory: directory)
        let experience = try #require(mine.sharedExperienceID)
        #expect(experience != theirID)
        #expect(await SharedExperienceStore(directory: directory).participants(for: experience).map(\.id) == [sam])

        try SessionAudience.remove(sam, from: mine, directory: directory)
        #expect(mine.sharedExperienceID == nil)
        #expect(theirs.sharedExperienceID == theirID)
        #expect(TogetherQuestion.declined().contains(TogetherQuestion.key(session: mine.id, person: sam)))
    }

    /// The Journal asks whether the live session is with someone who logged around then, until it
    /// is answered: Yes marks them, No keeps it from coming back for that session.
    @Test
    func `The Journal asks about someone who logged around the live session`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let live = try ownSession(minutes: -30, directory: directory)
        guard SyncCoordinator.isConfigured else {
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: []) == nil)
            return
        }
        #expect(TogetherQuestion.ask(about: live, directory: directory, declined: []) == nil)

        try theirSession(sam, minutes: -20, directory: directory)
        let ask = try #require(TogetherQuestion.ask(about: live, directory: directory, declined: []))
        #expect(ask.sessionID == live.id && ask.person.id == sam)
        let no: Set = [TogetherQuestion.key(session: live.id, person: sam)]
        #expect(TogetherQuestion.ask(about: live, directory: directory, declined: no) == nil)

        try TogetherQuestion.accept(ask, in: directory.activeContainer.mainContext, directory: directory)
        #expect(live.audiencePeople == [sam])
        #expect(TogetherQuestion.ask(about: live, directory: directory, declined: []) == nil)
    }

    @Test
    func `The With chip marks a linked profile in the session the doses join`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let context = directory.activeContainer.mainContext
        let recipient = DoseRecipient(
            profileID: directory.owner.id, context: context, colors: [], recentEntries: [], isActive: true, directory: directory,
        )
        let entry = DoseEntry(substance: "Caffeine", amount: 100)
        recipient.log([(entry: entry, substance: nil)], liveSession: nil, together: [sam])

        let session = try #require(entry.session)
        #expect(session.audiencePeople == [sam])
        #expect(session.sharedExperienceID != nil)
        let saved = try ModelContext(directory.activeContainer).fetch(FetchDescriptor<SessionAudienceMember>())
        #expect(saved.map(\.person) == [sam])
    }

    @Test
    func `The Journal leaves out someone who logged a place far from the live session's`() throws {
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let live = try ownSession(minutes: -30, directory: directory)
        let theirs = try theirSession(sam, minutes: -20, directory: directory)
        #expect(!TogetherQuestion.wereApart(live, theirs))

        // Paris and, 1 km away, still Paris; then Lyon.
        live.doses?.first?.latitude = 48.8566
        live.doses?.first?.longitude = 2.3522
        #expect(!TogetherQuestion.wereApart(live, theirs))
        theirs.doses?.first?.latitude = 48.8656
        theirs.doses?.first?.longitude = 2.3522
        #expect(!TogetherQuestion.wereApart(live, theirs))
        theirs.doses?.first?.latitude = 45.7640
        theirs.doses?.first?.longitude = 4.8357
        #expect(TogetherQuestion.wereApart(live, theirs))
    }

    @Test
    func `The Journal asks nothing once the question is switched off`() throws {
        let defaults = try #require(UserDefaults(suiteName: "piru.tests.together.\(UUID().uuidString)"))
        #expect(TogetherQuestion.isEnabled(defaults))
        let fixture = try makeFixture()
        defer { tearDown() }
        let directory = fixture.directory
        let sam = fixture.link.sharer
        let live = try ownSession(minutes: -30, directory: directory)
        try theirSession(sam, minutes: -20, directory: directory)
        if SyncCoordinator.isConfigured {
            #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: defaults) != nil)
        }
        defaults.set(false, forKey: TogetherQuestion.enabledKey)
        #expect(!TogetherQuestion.isEnabled(defaults))
        #expect(TogetherQuestion.ask(about: live, directory: directory, declined: [], defaults: defaults) == nil)
    }

    /// Every pass a store takes as it opens, and whether it writes: a pass added without an
    /// answer here fails, and a linked profile takes only the ones that write nothing.
    @Test
    func `A linked profile takes no open pass that writes`() {
        let writes: [AppLaunch.OpenPass: Bool] = [
            .duplicateEntryIDs: true,
            .substanceColorRefresh: true,
            .substanceColorMint: true,
            .sessions: true,
            .identityBackfills: true,
            .sessionRecovery: true,
            .inventory: true,
            .medsFold: true,
            .sync: false,
            .medReminders: true,
        ]
        #expect(Set(writes.keys) == Set(AppLaunch.OpenPass.allCases))
        for pass in AppLaunch.OpenPass.allCases {
            #expect(pass.writesJournal == writes[pass], "\(pass)")
        }
        #expect(AppLaunch.openPasses(linkedProfile: true) == [.sync])
        #expect(AppLaunch.openPasses(linkedProfile: false) == AppLaunch.OpenPass.allCases)
        let storePassesWrite = AppLaunch.OpenPass.store.allSatisfy(\.writesJournal)
        #expect(storePassesWrite)
    }
}

/// Runs each test with a linked-profile slot of its own, so the linked profile one shows is never
/// the profile a test running beside it reads its scoped keys under.
struct OwnLinkedProfileTrait: SuiteTrait, TestTrait, TestScoping {
    let isRecursive = true

    func provideScope(
        for _: Test, testCase _: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void,
    ) async throws {
        try await ProfileScope.$linkedSlot.withValue(ProfileScope.LinkedSlot()) {
            try await function()
        }
    }
}

extension Trait where Self == OwnLinkedProfileTrait {
    static var ownLinkedProfile: Self { Self() }
}
