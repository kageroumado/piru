import Foundation

/// Piru Club: who is in it, and what only it opens.
///
/// Club pays for the Diary's larger wardrobe, for scenes and icons, and for the
/// reviews that turn weeks of pages into a question worth asking. Nothing that
/// keeps someone safe, and nothing that was free before Club existed, is ever
/// asked about here.
///
/// A membership is an App Store subscription, or the "Everything, forever" some
/// people bought before there was a Club; both are read through ``SkinShop``.
@MainActor
enum PiruClub {
    /// Whether Club is sold. Off until its two products exist in App Store
    /// Connect and the people who make Piru have set what is in it. While it is
    /// off nothing is locked, and the screens say so.
    nonisolated static let isOnSale = false

    enum Standing {
        /// Club is not sold in this build: everything in it is open.
        case open
        case member
        case visitor
    }

    static var standing: Standing {
        #if DEBUG
            // `-piruClub open|member|visitor` stands in for a purchase, to see
            // either side of the door.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-piruClub"), args.indices.contains(i + 1) {
                switch args[i + 1] {
                case "open": return .open
                case "member": return .member
                case "visitor": return .visitor
                default: break
                }
            }
        #endif
        #if os(Android)
            return .open
        #else
            // TestFlight sells nothing, so it closes nothing.
            guard isOnSale, SkinShop.shared.sellsSkins else { return .open }
            return isMember(owning: SkinShop.shared.owned) ? .member : .visitor
        #endif
    }

    static var isOpen: Bool {
        standing != .visitor
    }

    nonisolated static func isMember(owning products: Set<String>) -> Bool {
        !products.isDisjoint(with: ClubProducts.all) || products.contains(SkinProducts.everything)
    }
}

/// App Store product identifiers of the two subscriptions.
nonisolated enum ClubProducts {
    static let monthly = "\(AppIdentity.bundleID).club.monthly"
    static let annual = "\(AppIdentity.bundleID).club.annual"
    static let all = [annual, monthly]
}
