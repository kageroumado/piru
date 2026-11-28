import Foundation

/// Where this build came from, and what the move from TestFlight to the App
/// Store did to this person's skins.
///
/// A TestFlight purchase is a free sandbox copy that the App Store never sees.
/// An App Store install that replaces a TestFlight one keeps the journal and
/// every setting, mirrored owned set and chosen skin included, and owns none of
/// the skins. ``SkinShop`` resolves this once per launch and the launch
/// notices read it.
nonisolated struct SkinHandover: Equatable {
    enum Channel: Equatable {
        case appStore
        case testFlight
        /// Run from Xcode, with or without a StoreKit configuration.
        case development
        /// Not resolved yet, or a build no store distributed (the Mac's DMG).
        case unknown

        /// Whether an App Store offer code can be redeemed here. TestFlight
        /// builds see only sandbox purchases, so a code redeemed in one does
        /// nothing there.
        var redeemsCodes: Bool {
            self == .appStore || self == .development
        }
    }

    var channel: Channel
    /// Paid skins the last run could wear that this App Store account has
    /// never held.
    var stranded: [Skin]
    /// The stranded skin still stored as the choice: the one the app took off.
    var strandedWorn: Skin?

    static let unknown = SkinHandover(channel: .unknown, stranded: [], strandedWorn: nil)

    /// - Parameters:
    ///   - lastOwned: the owned set the last run mirrored, read before this run
    ///     refreshes it. After a TestFlight install, its test copies.
    ///   - storedChoice: the skin stored as chosen, ownership ignored. It
    ///     outlives the refresh that drops its skin, so it still names the skin
    ///     an App Store build that predates this check took off.
    ///   - owned: what this App Store account owns now.
    ///   - everHeld: every product with a transaction on this account, refunded
    ///     and revoked ones included. A skin that left through a refund was
    ///     bought here and is no TestFlight copy.
    static func resolve(
        channel: Channel,
        lastOwned: Set<String>,
        storedChoice: Skin?,
        owned: Set<String>,
        everHeld: Set<String>,
    ) -> SkinHandover {
        guard channel == .appStore, !everHeld.contains(SkinProducts.everything) else {
            return SkinHandover(channel: channel, stranded: [], strandedWorn: nil)
        }
        let stranded = Skin.allCases.filter { skin in
            guard let productID = skin.productID, !Skin.shelved.contains(skin), !everHeld.contains(productID) else { return false }
            let couldWear = skin == storedChoice || SkinDefaults.usable(skin, owned: lastOwned)
            return couldWear && !SkinDefaults.usable(skin, owned: owned)
        }
        return SkinHandover(
            channel: channel,
            stranded: stranded,
            strandedWorn: stranded.first { $0 == storedChoice },
        )
    }
}
