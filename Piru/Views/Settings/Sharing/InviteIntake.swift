import Foundation
import Observation

/// Someone's invite, taken by the add screen from the camera, a photo or a paste, until they are
/// added: the question a look-alike or a changed key asks first, then "What they see". An invite
/// carries whatever name and picture its sender wrote, so anything that looks like someone already
/// added is asked about rather than added quietly.
@Observable
@MainActor
final class InviteIntake {
    /// What the add screen shows after an invite is taken.
    enum Step: Identifiable, Equatable {
        /// An invite that arrived as a link, from someone new: it waits for a yes.
        case confirm(PairingCode, scanned: Bool)
        /// The invite's name or picture looks like `existing`'s, who was added already.
        case sameName(PairingCode, existing: PiruPerson, scanned: Bool)
        /// The invite is from `existing`, with a key that is not the one they were added with.
        case keyChanged(PairingCode, existing: PiruPerson, scanned: Bool)
        /// `person` was just added. `reach` says whether they hold this side's invite already, or
        /// learn of this side from a hello; `asksSwitch` is set when Send & Receive Journal was
        /// left off for the person to turn on.
        case added(PiruPerson, reach: ShareReceiver.Reach, scanned: Bool, asksSwitch: Bool)

        var id: UUID {
            // One id per person, so the sheet stays up from the question to "What they see".
            switch self {
            case let .confirm(code, _), let .sameName(code, _, _), let .keyChanged(code, _, _): code.personID
            case let .added(person, _, _, _): person.id
            }
        }
    }

    /// An alert in place of a step.
    enum Notice: Identifiable, Equatable {
        case notFound(InviteImportMiss)
        /// The invite is from someone added already, with the same key.
        case alreadyAdded(name: String)
        /// The invite is from someone who shares through another server. Nothing was added.
        case otherServer
        case failed(String)

        var id: String {
            switch self {
            case let .notFound(miss): "notFound-\(miss)"
            case let .alreadyAdded(name): "already-\(name)"
            case .otherServer: "otherServer"
            case let .failed(message): "failed-\(message)"
            }
        }
    }

    var step: Step?
    var notice: Notice?
    /// An invite is being added.
    private(set) var isAdding = false
    /// The invite in hand is an introduction (``SyncIntroduction``): its person took the owner's
    /// invite and said hello, so they hold this side's key already.
    private(set) var introduced = false

    /// Takes the invite at `url`. `scanned` is a camera scan in person; a pasted or pictured invite
    /// could come from anyone.
    func take(_ url: URL, scanned: Bool, directory: ProfileDirectory = .shared) {
        guard let code = PairingCode(url: url) else {
            notice = .notFound(scanned ? .image : .text)
            return
        }
        take(code, scanned: scanned, directory: directory)
    }

    /// Takes `code`. Someone new is added at once from the add screen, where taking their invite
    /// is the yes; `asksFirst` is an invite that arrived as a link, or an introduction
    /// (`introduced`), which waits for one.
    func take(
        _ code: PairingCode, scanned: Bool, asksFirst: Bool = false, introduced: Bool = false,
        directory: ProfileDirectory = .shared,
    ) {
        self.introduced = introduced
        // Sharing runs through one server: an invite from another is added nowhere, and nothing
        // of it but this fact reaches the screen. A hello that arrived came over this server.
        if !introduced, directory.syncsOwnerJournal, let mine = SyncServerChoice.inUse, !code.isOn(mine) {
            notice = .otherServer
            return
        }
        switch ShareReceiver.prompt(for: code, directory: directory) {
        case .new where asksFirst:
            step = .confirm(code, scanned: scanned)
        case .new:
            Task(name: "Add someone") { await add(code, scanned: scanned, introduced: introduced) }
        case let .alreadyPaired(person):
            // A scan in person still says which profile they hold an invite from.
            if scanned {
                _ = try? ShareReceiver.pair(with: code, scanned: true, directory: directory)
            }
            if introduced {
                // Added another way since their hello arrived: nothing is left to ask.
                SyncIntroductionsModel.shared.settle(person.id)
                return
            }
            // Taking their invite again tells them again, for a device of theirs that lost this side.
            if SyncHelloIntake.oweAgain(for: code, person: person, directory: directory) {
                Task(name: "Sync after taking an invite again") { await SyncCoordinator.shared.pass() }
            }
            notice = .alreadyAdded(name: person.profile.name)
        case let .keyChanged(person):
            if introduced {
                // Added under another key since their hello arrived. Only an invite taken in
                // hand replaces a key.
                SyncIntroductionsModel.shared.settle(person.id)
                return
            }
            step = .keyChanged(code, existing: person, scanned: scanned)
        case let .lookalike(person):
            step = .sameName(code, existing: person, scanned: scanned)
        }
    }

    /// Takes the invite in copied text.
    func paste(_ text: String?) {
        if let link = text.flatMap(PairingCode.link(in:)) {
            take(link, scanned: false)
        } else {
            notice = .notFound(.text)
        }
    }

    /// Don't Add: closes the question in hand. For an introduction it is the owner's no, and
    /// the person stops waiting.
    func dontAdd() {
        if introduced {
            switch step {
            case let .confirm(code, _), let .sameName(code, _, _):
                SyncIntroductionsModel.shared.settle(code.personID)
            case .keyChanged, .added, nil:
                break
            }
        }
        step = nil
    }

    /// Adds the look-alike `code` names under `name`, which has to set them apart: cleaned, and
    /// reading as no name someone added already shows under. Anything else adds nobody.
    func addLookalike(_ code: PairingCode, scanned: Bool, as name: String) async {
        let cleaned = PairingCode.cleanName(name)
        guard !cleaned.isEmpty, !ProfileDirectory.shared.isPersonNameTaken(cleaned) else { return }
        await add(code, scanned: scanned, localName: cleaned)
    }

    /// Adds the person `code` names, under `localName` on this device when given, then turns Send &
    /// Receive Journal on, or asks to. `introduced` says whether `code` is an introduction; left
    /// out, it is what the invite in hand was taken as.
    func add(
        _ code: PairingCode, scanned: Bool, replacingKey: Bool = false, localName: String? = nil, introduced: Bool? = nil,
    ) async {
        guard !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
        let introduced = introduced ?? self.introduced
        let directory = ProfileDirectory.shared
        let person: PiruPerson
        do {
            person = try ShareReceiver.pair(
                with: code, replacingKey: replacingKey, scanned: scanned, localName: localName, directory: directory,
            )
        } catch {
            step = nil
            notice = .failed(error.localizedDescription)
            return
        }
        SyncIntroductionsModel.shared.settle(person.id)
        // Someone introduced holds this side's key; anyone else whose invite names a hello
        // mailbox is told of this side by the pass that follows. Neither needs an invite back.
        let saysHello = !introduced && SyncHelloIntake.owe(for: code, person: person, directory: directory)
        let traded = ShareReceiver.reach(of: code, scanned: scanned, directory: directory)
        let reach = introduced || saysHello ? .bothWays : traded
        step = .added(person, reach: reach, scanned: scanned, asksSwitch: false)
        // The step is set again only while it still shows this person.
        guard await SyncPeopleModel.shared.personAdded(),
              case let .added(shown, _, _, _) = step, shown.id == person.id
        else { return }
        // The hello leaves on a pass, and there is none while the switch stays off: the invite
        // back is offered beside the switch.
        step = .added(shown, reach: saysHello ? traded : reach, scanned: scanned, asksSwitch: true)
    }
}

/// What a photo or a paste of their invite lacked.
enum InviteImportMiss: Hashable {
    case image
    case text

    var message: LocalizedStringResource {
        switch self {
        case .image: "This picture has no Piru invite in it."
        case .text: "The copied text has no Piru invite in it."
        }
    }
}
