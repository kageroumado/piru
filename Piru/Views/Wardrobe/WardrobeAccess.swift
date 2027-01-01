import Foundation

/// What someone may wear: the earned track by pages, Pro's collections while
/// Pro is open, and every other collection with Everything, Forever. A piece
/// earned before is kept whatever it belongs to.
nonisolated struct WardrobeAccess: Equatable {
    enum Lock: Equatable {
        case pages(Int)
        case pro
        /// In a collection that is not on sale; only someone who has it sees the piece.
        case unsold
    }

    let track: DiaryTrack
    let isProOpen: Bool
    let hasEverything: Bool

    /// Whether the piece is on a shelf at all. A collection that is not on sale
    /// shows only to someone who has it.
    func shows(_ piece: WardrobeCatalog.Piece) -> Bool {
        switch piece.kind {
        case nil, .pro: true
        case .shop, .season: hasEverything || track.earned.contains(piece.id)
        }
    }

    /// What stands between this person and the piece; `nil` when they can wear it.
    /// The earned track goes by pages alone, whatever was bought.
    func lock(on piece: WardrobeCatalog.Piece) -> Lock? {
        if track.earned.contains(piece.id) { return nil }
        switch piece.kind {
        case nil:
            let toGo = track.pagesToGo(piece.prize)
            return toGo > 0 ? .pages(toGo) : nil
        case .pro:
            return isProOpen || hasEverything ? nil : .pro
        case .shop, .season:
            return hasEverything ? nil : .unsold
        }
    }

    func canWear(_ id: String) -> Bool {
        WardrobeCatalog.byID[id].map { lock(on: $0) == nil } ?? false
    }

    func shows(_ id: String) -> Bool {
        WardrobeCatalog.byID[id].map(shows) ?? false
    }

    /// Of these pieces, the one furthest away: a closed collection's before any
    /// number of pages, then the most pages to go. `nil` when all can be worn.
    func furthest(of ids: [String]) -> WardrobeCatalog.Piece? {
        func distance(_ lock: Lock?) -> Int {
            switch lock {
            case nil: -1
            case let .pages(toGo): toGo
            case .pro, .unsold: .max
            }
        }
        return ids.compactMap { WardrobeCatalog.byID[$0] }
            .filter { lock(on: $0) != nil }
            .max { distance(lock(on: $0)) < distance(lock(on: $1)) }
    }

    /// Whether the scene can be behind Piru. A scene in no collection is free.
    func opens(_ scenery: MascotScenery) -> Bool {
        guard let collection = WardrobeCatalog.shared.collections.first(where: { $0.scene == scenery.rawValue }) else { return true }
        return hasEverything || (collection.kind == .pro && isProOpen)
    }

    /// Whether the scene is offered at all: free, Pro's, or had.
    func shows(_ scenery: MascotScenery) -> Bool {
        WardrobeCatalog.shared.collections.first { $0.scene == scenery.rawValue }.map { $0.kind == .pro || hasEverything } ?? true
    }

    /// The outfit as Piru wears it: a collection's piece that rests while its
    /// collection is closed is left off, and the outfit keeps it for when it opens.
    func drawn(_ outfit: Outfit) -> Outfit {
        var drawn = outfit
        drawn.pieces = outfit.pieces.filter { id in
            guard let piece = WardrobeCatalog.byID[id] else { return false }
            return piece.kind == nil || lock(on: piece) == nil
        }
        if let scenery = MascotScenery(rawValue: outfit.scenery), !opens(scenery) { drawn.scenery = Outfit.sceneryDefault }
        return drawn
    }
}

extension WardrobeAccess {
    /// This person's access now, for a screen that knows the page count.
    @MainActor
    init(pages: Int) {
        self.init(
            track: DiaryTrack(pages: pages, earned: OutfitStore.shared.outfit.earned),
            isProOpen: PiruClub.isOpen,
            hasEverything: PiruClub.hasEverything,
        )
    }

    /// For drawing the outfit, where the page count does not matter: a track
    /// piece on Piru was earned to be put on.
    @MainActor
    static var drawing: WardrobeAccess {
        WardrobeAccess(pages: 0)
    }
}

extension OutfitStore {
    /// The outfit as Piru is drawn in it now.
    var drawn: Outfit {
        WardrobeAccess.drawing.drawn(outfit)
    }
}
