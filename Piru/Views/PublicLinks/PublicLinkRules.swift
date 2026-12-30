import Foundation

/// How long a public link has left, as the Public Web Link card words it.
nonisolated enum PublicLinkExpiry: Equatable, Sendable {
    /// No fixed end: the server removes the link once nobody has opened it for ``idleDays``.
    case whileViewed
    case days(Int)
    case hours(Int)
    case underAnHour
    case ended

    /// Days without a view after which Piru's share server removes a link that has no fixed end.
    static let idleDays = 30

    private static let hour: TimeInterval = 3_600
    private static let hoursPerDay = 24

    /// The time left until `expiresAt`, in whole units rounded down: a 30-day link made a
    /// moment ago reads 29 days, since the server ends it at the first whole hour after 30 days.
    static func of(expiresAt: Date?, now: Date) -> PublicLinkExpiry {
        guard let expiresAt else { return .whileViewed }
        let left = expiresAt.timeIntervalSince(now)
        guard left > 0 else { return .ended }
        let hours = Int(left / hour)
        if hours >= hoursPerDay { return .days(hours / hoursPerDay) }
        if hours >= 1 { return .hours(hours) }
        return .underAnHour
    }
}

/// The lifetimes a new link is offered with.
nonisolated enum PublicLinkLifetime: String, CaseIterable, Identifiable, Sendable {
    case untilIdle
    case day
    case week
    case month

    private static let daySeconds = 86_400

    var id: Self {
        self
    }

    var lifetime: PublicShareClient.Lifetime {
        switch self {
        case .untilIdle: .untilIdle
        case .day: .seconds(Self.daySeconds)
        case .week: .seconds(7 * Self.daySeconds)
        case .month: .seconds(30 * Self.daySeconds)
        }
    }
}

/// Why a public link was not created, changed or checked, in the terms the person acts on.
nonisolated enum PublicLinkProblem: Equatable, Sendable {
    case notOffered
    /// The device syncs through a relay of the user's own and no share server is named.
    case noShareServer
    /// The device does not know its relay's address.
    case serverAddressUnknown
    case nothingToPublish
    /// The session is past the largest link. `fitsWithout` is an option whose removal alone
    /// brings it under, when one does.
    case tooLarge(fitsWithout: PublicShareTooLarge.Option?)
    case busy
    case linkGone
    case unauthorized
    /// The server takes smaller links than this build makes.
    case serverTakesLess
    case rateLimited(minutes: Int?)
    case serverBusy(minutes: Int?)
    case noFreeID
    case needsNewerPiru
    case notShareServer
    case certificate
    case unreachable
    case refused(status: Int)
    case notSaved
    case unexpected

    private static let secondsPerMinute = 60.0

    /// `nil` for a cancellation, which is no problem to show.
    init?(_ error: any Error) {
        if error is CancellationError { return nil }
        guard let failure = error as? PublicShareFailure else {
            self = .unexpected
            return
        }
        self.init(failure)
    }

    init(_ failure: PublicShareFailure) {
        switch failure {
        case .notOffered: self = .notOffered
        case .noServer(.unnamed): self = .noShareServer
        case .noServer: self = .serverAddressUnknown
        case .nothingToPublish: self = .nothingToPublish
        case let .tooLarge(detail): self = .tooLarge(fitsWithout: detail.savings.first(where: \.fits)?.option)
        case .busy: self = .busy
        case .linkGone: self = .linkGone
        case let .server(error): self.init(error)
        case .storage: self = .notSaved
        }
    }

    init(_ error: PublicShareError) {
        switch error {
        case .gone: self = .linkGone
        case .unauthorized: self = .unauthorized
        case .tooLarge: self = .serverTakesLess
        case let .rateLimited(seconds): self = .rateLimited(minutes: Self.minutes(seconds))
        case let .unavailable(seconds): self = .serverBusy(minutes: Self.minutes(seconds))
        case .idTaken: self = .noFreeID
        case .proofOfWork: self = .needsNewerPiru
        case .notShareServer: self = .notShareServer
        case .certificate: self = .certificate
        case .noAnswer: self = .unreachable
        case let .refused(status): self = .refused(status: status)
        }
    }

    /// Whole minutes a server asked to wait, rounded up, at least one.
    private static func minutes(_ seconds: Int?) -> Int? {
        seconds.map { max(1, Int((Double($0) / secondsPerMinute).rounded(.up))) }
    }

    /// Whether the problem is about the publishing and not about the session: another server, or
    /// an offline link, could still carry the session.
    var isAboutServer: Bool {
        switch self {
        case .notOffered, .nothingToPublish, .tooLarge, .busy: false
        default: true
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .notOffered: "Public links are made from your own journal."
        case .noShareServer: "Your own relay has no share server set."
        case .serverAddressUnknown: "This device has lost its server address. Set it in Settings to make links."
        case .nothingToPublish: "With these choices, the link would show no doses."
        case .tooLarge(fitsWithout: .notes): "This session is too long for a link. It fits without notes."
        case .tooLarge(fitsWithout: .backgroundMeds): "This session is too long for a link. It fits without background meds."
        case .tooLarge(fitsWithout: .heartRate): "This session is too long for a link. It fits without heart rate."
        case .tooLarge(fitsWithout: nil): "This session is too long for a link."
        case .busy: "This link is already being updated."
        case .linkGone: "The link is gone from the server. It expired or was deleted on another device."
        case .unauthorized: "The server didn't accept this device's key for the link."
        case .serverTakesLess: "This session is larger than the server accepts."
        case let .rateLimited(minutes?): "Too many links from this network. Try again in ^[\(minutes) minute](inflect: true)."
        case .rateLimited(nil): "Too many links from this network. Try again later."
        case let .serverBusy(minutes?): "The server is busy. Try again in ^[\(minutes) minute](inflect: true)."
        case .serverBusy(nil): "The server is busy. Try again later."
        case .noFreeID: "The server couldn't make a new link. Try again."
        case .needsNewerPiru: "This server needs a newer version of Piru."
        case .notShareServer: "That address doesn't answer as a Piru share server."
        case .certificate: "The server has a certificate this device doesn't trust."
        case .unreachable: "The server didn't answer. Check your connection and try again."
        case let .refused(status): "The server refused the request (error \(status))."
        case .notSaved: "Piru couldn't save the link. Try again."
        case .unexpected: "Something went wrong. Try again."
        }
    }
}

/// What the screen that makes a link offers, given where links go and what the last try did.
nonisolated struct PublicLinkOffer: Equatable, Sendable {
    /// Whether Create Link is there: a share server is known.
    let canCreate: Bool
    /// Whether the offline link is offered: no share server is named, or publishing failed for
    /// a reason another way of sending could get around, and the session fits one.
    let offersOfflineLink: Bool
    /// Whether a line points to Settings ▸ Server, where links' server is chosen.
    let pointsToSettings: Bool

    static func make(
        resolution: PublicShareHost.Resolution, problem: PublicLinkProblem?, offlineLinkFits: Bool,
    ) -> PublicLinkOffer {
        let failed = problem?.isAboutServer == true
        let canChangeServer = resolution.server != PublicShareServer.piru
        return PublicLinkOffer(
            canCreate: resolution.server != nil,
            offersOfflineLink: offlineLinkFits && resolution != .unknown && (resolution == .unnamed || failed),
            pointsToSettings: resolution.server == nil || (failed && canChangeServer),
        )
    }
}

/// What the person is told when public links outlive the journal they were deleted with: Delete
/// Everything, or a profile's deletion.
@MainActor
enum PublicLinksStillUp {
    /// How long the deletion waits for the servers before it counts what is still up.
    static let wait: Duration = .seconds(5)

    struct Notice: Equatable {
        let title: String
        let message: String
    }

    /// The notice for the links still owed a deletion once their servers have been asked,
    /// `nil` when none is.
    static func notice(service: PublicShareService = .shared) -> Notice? {
        let count = service.unrevokedLinkCount
        guard count > 0 else { return nil }
        let message = service.holdsUnrecordedLinks
            ? String(inflecting: "^[\(count) public web link](inflect: true) couldn't be deleted from the server yet. Piru keeps asking while it stays open.")
            : String(inflecting: "^[\(count) public web link](inflect: true) couldn't be deleted from the server yet. Piru asks again the next time it opens with a connection.")
        return Notice(title: String(localized: "Public Links Still Up"), message: message)
    }
}
