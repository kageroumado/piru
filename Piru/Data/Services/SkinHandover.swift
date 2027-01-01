import Foundation

/// Where this build came from, and which skins it can no longer wear.
///
/// A TestFlight purchase is a free sandbox copy that the App Store never sees.
/// An App Store install that replaces a TestFlight one keeps the journal and
/// every setting, mirrored owned set and chosen skin included, and owns none of
/// the skins. A TestFlight build owns no paid skin at all: they are sold in the
/// App Store version only. ``SkinShop`` resolves this once per launch and the
/// launch notices read it.
nonisolated struct SkinHandover: Equatable {
    enum Channel: Equatable {
        case appStore
        case testFlight
        /// Run from Xcode, with or without a StoreKit configuration.
        case development
        /// Direct-download Mac build outside the App Store.
        case direct
        /// Channel unresolved, or an unrecognized store environment.
        case unknown

        /// Whether an App Store offer code can be redeemed here. TestFlight
        /// builds see only sandbox purchases, so a code redeemed in one does
        /// nothing there.
        var redeemsCodes: Bool {
            self == .appStore || self == .development
        }
    }

    var channel: Channel
    /// Paid skins the last run could wear that this build cannot: on the App
    /// Store, the ones this account has never held; on TestFlight, every one.
    var stranded: [Skin]
    /// The stranded skin still stored as the choice: the one the app took off.
    var strandedWorn: Skin?

    static let unknown = SkinHandover(channel: .unknown, stranded: [], strandedWorn: nil)

    /// - Parameters:
    ///   - lastOwned: the owned set the last run mirrored, read before this run
    ///     refreshes it. After a TestFlight build that sold skins, its test copies.
    ///   - storedChoice: the skin stored as chosen, ownership ignored. It
    ///     outlives the refresh that drops its skin, so it still names the skin
    ///     an App Store build that predates this check took off.
    ///   - owned: what this build may wear now; nothing on TestFlight.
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
        guard channel == .appStore || channel == .testFlight, !everHeld.contains(SkinProducts.everything) else {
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
