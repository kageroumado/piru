import Foundation
import Observation

/// The people who took the owner's invite and wait for the owner's answer
/// (``SyncIntroduction``), for the screens that list them and the question that adds them.
@Observable
@MainActor
final class SyncIntroductionsModel {
    static let shared = SyncIntroductionsModel()

    /// Everyone waiting, oldest first, as of the last ``load()``.
    private(set) var waiting: [SyncIntroduction] = []
    @ObservationIgnored private let store: SyncHelloStore

    init(store: SyncHelloStore = .shared) {
        self.store = store
    }

    /// The first person the owner has not been asked about yet.
    var nextToAsk: SyncIntroduction? {
        waiting.first { !$0.asked }
    }

    func load() {
        let kept = store.introductions()
        if kept != waiting {
            waiting = kept
        }
    }

    /// Sync read a hello from someone new. `asks` when it said something the kept introduction
    /// did not, which raises the question.
    func arrived(asks: Bool) {
        load()
        if asks {
            askIfFree()
        }
    }

    /// Raises the question about ``nextToAsk`` while the owner's own journal is on screen with no
    /// sheet over it. Under a sheet it waits: the add screen takes it in place, and any other
    /// sheet is left alone. Each person is raised this way once, and a few a day at most
    /// (``SyncHelloStore/maxRaises``); after that they stay listed.
    func askIfFree(navigator: AppNavigator = .shared, directory: ProfileDirectory = .shared) {
        guard directory.showsSyncedOwnerJournal, navigator.sheetStack.isEmpty, let next = nextToAsk, store.takeRaise()
        else { return }
        ask(next)
    }

    /// Raises the question whether to add `introduction`.
    func ask(_ introduction: SyncIntroduction) {
        markAsked(introduction.person)
        ShareInbox.shared.introduce(introduction.code)
    }

    /// The question about `person` is on screen.
    func markAsked(_ person: UUID) {
        store.markAsked(person)
        load()
    }

    /// The owner added `person`, or said no.
    func settle(_ person: UUID) {
        store.removeIntroduction(person)
        load()
    }
}
