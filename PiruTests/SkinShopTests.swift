import Foundation
import StoreKit
import Testing
@testable import Piru

@MainActor
@Suite("Skin shop")
struct SkinShopTests {
    /// A throwaway suite per test so runs never see each other's state.
    private func freshDefaults() -> UserDefaults {
        let name = "test.skinshop.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeShop(_ defaults: UserDefaults) -> (shop: SkinShop, skins: SkinStore) {
        let skins = SkinStore(defaults: defaults)
        return (SkinShop(defaults: defaults, skins: skins), skins)
    }

    private var paidSkins: [Skin] {
        Skin.allCases.filter { $0.tier != .free }
    }

    // MARK: - Tiers

    @Test
    func `The house skins and the partnership skins are free`() {
        for skin in [Skin.piru, .graphite, .elyPink, .doseWiki, .substanceWiki] {
            #expect(skin.tier == .free)
            #expect(skin.productID == nil)
        }
    }

    @Test
    func `The still palettes are sold`() {
        for skin in [Skin.linen, .slate] {
            #expect(skin.tier == .palette)
            #expect(skin.productID == "\(AppIdentity.bundleID).skin.\(skin.rawValue)")
        }
    }

    @Test
    func `The vanity skins are sold, and gilded`() {
        for skin in [Skin.gatsby, .irie] {
            #expect(skin.tier == .vanity)
            #expect(skin.productID == "\(AppIdentity.bundleID).skin.\(skin.rawValue)")
            #expect(skin.gilding != nil)
        }
    }

    @Test
    func `dose.wiki is second in the picker, after the app's own look`() {
        #expect(Array(Skin.available.prefix(2)) == [.piru, .doseWiki])
    }

    @Test
    func `The picker offers every skin that is not shelved, once, and the still palettes last`() {
        let offered = Set(Skin.allCases).subtracting(Skin.shelved)
        #expect(Set(Skin.available) == offered)
        #expect(Skin.available.count == offered.count)
        #expect(Array(Skin.available.suffix(3)) == [.graphite, .linen, .slate])
        #expect(Set(Skin.showcase) == offered)
        #expect(Skin.showcase.first == Skin.available[2])
    }

    @Test
    func `A paid skin's product is named after it`() {
        #expect(Skin.jellyfish.productID == "\(AppIdentity.bundleID).skin.jellyfish")
        #expect(!paidSkins.isEmpty)
    }

    // MARK: - Ownership

    @Test
    func `With nothing owned, free skins can be worn and paid ones cannot`() {
        let (shop, skins) = makeShop(freshDefaults())
        for skin in Skin.allCases {
            #expect(shop.owns(skin) == (skin.tier == .free))
        }
        skins.setSkin(.jellyfish)
        #expect(skins.current == SkinDefaults.skinDefault)
        skins.setSkin(.graphite)
        #expect(skins.current == .graphite)
    }

    @Test
    func `Owning one skin unlocks that skin alone`() throws {
        let (shop, skins) = makeShop(freshDefaults())
        try shop.setOwned([#require(Skin.jellyfish.productID)])
        #expect(shop.owns(.jellyfish))
        #expect(!shop.owns(.tsuki))
        skins.setSkin(.jellyfish)
        #expect(skins.current == .jellyfish)
    }

    /// Written over `allCases` so a skin added later is covered the day it lands:
    /// "everything, forever" has to keep meaning it.
    @Test
    func `Owning everything unlocks every skin there is`() {
        let (shop, _) = makeShop(freshDefaults())
        shop.setOwned([SkinProducts.everything])
        #expect(shop.ownsEverything)
        for skin in Skin.allCases {
            #expect(shop.owns(skin))
        }
    }

    @Test
    func `The owned set reaches the app group for the extensions`() throws {
        let defaults = freshDefaults()
        let (shop, _) = makeShop(defaults)
        let productID = try #require(Skin.kumo.productID)
        shop.setOwned([productID])
        #expect(SkinDefaults.ownedProducts(in: defaults) == [productID])
        #expect(SkinDefaults.usable(.kumo, in: defaults))
        #expect(makeShop(defaults).shop.owns(.kumo))
    }

    // MARK: - Refund and restore

    @Test
    func `A refunded skin falls back to the default and returns when restored`() throws {
        let defaults = freshDefaults()
        let (shop, skins) = makeShop(defaults)
        let productID = try #require(Skin.tsuki.productID)
        shop.setOwned([productID])
        skins.setSkin(.tsuki)

        shop.setOwned([])
        #expect(skins.current == SkinDefaults.skinDefault)
        #expect(SkinDefaults.storedSkin(in: defaults) == SkinDefaults.skinDefault)
        // The choice itself is kept, so restoring the purchase restores the skin.
        #expect(defaults[.skin] == .tsuki)

        shop.setOwned([productID])
        #expect(skins.current == .tsuki)
    }

    // MARK: - Try-on

    @Test
    func `Trying a skin on dresses the app and never reaches the app group`() {
        let defaults = freshDefaults()
        let (_, skins) = makeShop(defaults)
        skins.tryOn(.jellyfish)
        #expect(skins.current == .jellyfish)
        #expect(skins.chosen == SkinDefaults.skinDefault)
        #expect(!defaults.contains(.skin))
        #expect(SkinDefaults.storedSkin(in: defaults) == SkinDefaults.skinDefault)

        skins.tryOn(nil)
        #expect(skins.current == SkinDefaults.skinDefault)
    }

    @Test
    func `Settling keeps a skin that can be worn and drops one that cannot`() throws {
        let (shop, skins) = makeShop(freshDefaults())
        skins.tryOn(.jellyfish)
        skins.settleTryOn()
        #expect(skins.current == SkinDefaults.skinDefault)

        skins.tryOn(.graphite)
        skins.settleTryOn()
        #expect(skins.chosen == .graphite)

        try shop.setOwned([#require(Skin.jellyfish.productID)])
        skins.tryOn(.jellyfish)
        skins.settleTryOn()
        #expect(skins.chosen == .jellyfish)
        #expect(skins.tryingOn == nil)
    }

    // MARK: - Channel and AppTransaction metadata

    @Test
    func `AppStore environment maps cleanly and missing transactions fall back per platform`() {
        #expect(SkinShop.channel(for: .production) == .appStore)
        #expect(SkinShop.channel(for: .sandbox) == .testFlight)
        #expect(SkinShop.channel(for: .xcode) == .development)

        let macDirect = SkinShop.resolveAppTransactionInfo(
            environment: nil,
            verifiedOriginalAppVersion: nil,
            verifiedOriginalPurchaseDate: nil,
            missingChannel: .direct,
        )
        #expect(macDirect.channel == .direct)
        #expect(macDirect.originalAppVersion == nil)
        #expect(macDirect.originalPurchaseDate == nil)

        let iosUnknown = SkinShop.resolveAppTransactionInfo(
            environment: nil,
            verifiedOriginalAppVersion: nil,
            verifiedOriginalPurchaseDate: nil,
            missingChannel: .unknown,
        )
        #expect(iosUnknown.channel == .unknown)
    }

    @Test
    func `Direct and TestFlight builds do not sell skins while App Store and development builds do`() {
        let (shop, _) = makeShop(freshDefaults())
        let purchaseDate = Date(timeIntervalSince1970: 1_750_000_000)

        for (channel, expectedSells) in [
            (SkinHandover.Channel.appStore, true),
            (.development, true),
            (.unknown, true),
            (.testFlight, false),
            (.direct, false),
        ] {
            shop.applyAppTransaction(
                SkinShop.AppTransactionInfo(
                    channel: channel,
                    originalAppVersion: "1.19",
                    originalPurchaseDate: purchaseDate,
                ),
            )
            #expect(shop.handover.channel == channel)
            #expect(shop.sellsSkins == expectedSells)
            #expect(shop.originalAppVersion == "1.19")
            #expect(shop.originalPurchaseDate == purchaseDate)
        }
    }

    @Test
    func `Debug launch arguments override channel and original app version`() {
        let purchaseDate = Date(timeIntervalSince1970: 1_750_000_000)
        let overridden = SkinShop.resolveAppTransactionInfo(
            environment: .xcode,
            verifiedOriginalAppVersion: "1.20",
            verifiedOriginalPurchaseDate: purchaseDate,
            missingChannel: .direct,
            arguments: ["-piruStoreChannel", "appStore", "-piruOriginalAppVersion", "1.19"],
        )
        #expect(overridden.channel == .appStore)
        #expect(overridden.originalAppVersion == "1.19")
        #expect(overridden.originalPurchaseDate == purchaseDate)

        let directOverride = SkinShop.resolveAppTransactionInfo(
            environment: .production,
            verifiedOriginalAppVersion: "1.19",
            verifiedOriginalPurchaseDate: nil,
            missingChannel: .unknown,
            arguments: ["-piruStoreChannel", "direct"],
        )
        #expect(directOverride.channel == .direct)
        #expect(directOverride.originalAppVersion == "1.19")
    }

    // MARK: - The StoreKit test catalog

    private struct Catalog: Decodable {
        struct Product: Decodable {
            let productID: String
            let type: String
        }

        let products: [Product]
    }

    /// Catches a mistyped identifier here, before App Store Connect does. The
    /// catalog also holds what is off sale and only restored: the Pro skins'
    /// own products and Everything, Forever.
    @Test
    func `The StoreKit catalog holds what the app sells and what it restores`() throws {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "StoreKit/Skins.storekit")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        let restored = Skin.allCases.filter { $0.tier == .pro }.compactMap(\.productID) + [SkinProducts.everything]
        // `pipeline/xc.py` runs the tests under a bundle identifier of its own.
        let expected = (SkinProducts.all + [ClubProducts.forever] + restored)
            .map { $0.replacing(AppIdentity.bundleID, with: "glass.kagerou.piru", maxReplacements: 1) }
        #expect(Set(catalog.products.map(\.productID)) == Set(expected))
        #expect(catalog.products.allSatisfy { $0.type == "NonConsumable" })
        #expect(!SkinProducts.all.contains(SkinProducts.everything))
    }

    @Test
    func `A Pro skin comes with any way of holding Pro`() {
        for product in ClubProducts.all + [SkinProducts.everything] {
            let (shop, _) = makeShop(freshDefaults())
            shop.setOwned([product])
            #expect(shop.owns(.jellyfish) && shop.owns(.hotaru), "\(product)")
            #expect(product == SkinProducts.everything || !shop.owns(.tsuki), "\(product)")
        }
        let (shop, _) = makeShop(freshDefaults())
        #expect(!shop.owns(.jellyfish))
        #expect(SkinDefaults.usable(.jellyfish, owned: [], isProOpen: true))
        #expect(!SkinDefaults.usable(.tsuki, owned: [], isProOpen: true))
    }

    /// The 30-day gift shows in no product id, so the extensions read the mirror.
    @Test
    func `The extensions draw a Pro skin while Pro is open`() {
        let defaults = freshDefaults()
        #expect(!SkinDefaults.usable(.jellyfish, in: defaults))
        defaults[.proOpen] = true
        #expect(SkinDefaults.usable(.jellyfish, in: defaults))
        #expect(!SkinDefaults.usable(.kumo, in: defaults))
    }
}
