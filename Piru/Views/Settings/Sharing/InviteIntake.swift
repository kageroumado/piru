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
        /// The invite's name or picture looks like `existing`'s, who was added already.
        case sameName(PairingCode, existing: PiruPerson, scanned: Bool)
        /// The invite is from `existing`, with a key that is not the one they were added with.
        case keyChanged(PairingCode, existing: PiruPerson, scanned: Bool)
        /// `person` was just added. `reach` says whether they hold this side's invite already;
        /// `asksSwitch` is set when Send & Receive Journal was left off for the person to turn on.
        case added(PiruPerson, reach: ShareReceiver.Reach, scanned: Bool, asksSwitch: Bool)

        var id: String {
            switch self {
            case let .sameName(code, _, _): "sameName-\(code.personID)"
            case let .keyChanged(code, _, _): "keyChanged-\(code.personID)"
            case let .added(person, _, _, _): "added-\(person.id)"
            }
        }
    }

    /// An alert in place of a step.
    enum Notice: Identifiable, Equatable {
        case notFound(InviteImportMiss)
        /// The invite is from someone added already, with the same key.
        case alreadyAdded(name: String)
        case failed(String)

        var id: String {
            switch self {
            case let .notFound(miss): "notFound-\(miss)"
            case let .alreadyAdded(name): "already-\(name)"
            case let .failed(message): "failed-\(message)"
            }
        }
    }

    var step: Step?
    var notice: Notice?
    /// An invite is being added.
    private(set) var isAdding = false

    /// Takes the invite at `url`. `scanned` is a camera scan in person; a pasted or pictured invite
    /// could come from anyone.
    func take(_ url: URL, scanned: Bool, directory: ProfileDirectory = .shared) {
        guard let code = PairingCode(url: url) else {
            notice = .notFound(scanned ? .image : .text)
            return
        }
        switch ShareReceiver.prompt(for: code, directory: directory) {
        case .new:
            Task(name: "Add someone") { await add(code, scanned: scanned) }
        case let .alreadyPaired(person):
            // A scan in person still says which profile they hold an invite from.
            if scanned {
                _ = try? ShareReceiver.pair(with: code, scanned: true, directory: directory)
            }
            notice = .alreadyAdded(name: person.profile.name)
        case let .keyChanged(person):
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

    /// Adds the person `code` names, under `localName` on this device when given, then turns Send &
    /// Receive Journal on, or asks to.
    func add(_ code: PairingCode, scanned: Bool, replacingKey: Bool = false, localName: String? = nil) async {
        guard !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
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
        let reach = ShareReceiver.reach(of: code, scanned: scanned, directory: directory)
        step = .added(person, reach: reach, scanned: scanned, asksSwitch: false)
        // The step is set again only while it still shows this person.
        guard directory.offersSync, await SyncPeopleModel.shared.personAdded(),
              case let .added(shown, _, _, _) = step, shown.id == person.id
        else { return }
        step = .added(shown, reach: reach, scanned: scanned, asksSwitch: true)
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
