import Foundation
import Observation
import os
import StoreKit
import SwiftUI
import WidgetKit

/// What this person owns from the App Store, and the way to buy more.
///
/// Every feature of Piru is free. Skins are the one thing sold, as a way to
/// support the project, so this store gates nothing but which skins
/// ``SkinStore`` will wear. Ownership is read from StoreKit's on-device verified
/// entitlements — there is no server and no receipt leaves the device — and
/// mirrored into the app group so the widget and Live Activity, which have no
/// StoreKit, resolve the same skin through ``SkinDefaults/usable(_:in:)``.
@Observable
@MainActor
final class SkinShop {
    static let shared = SkinShop(
        defaults: UserDefaults(suiteName: SkinDefaults.suite) ?? .standard,
        skins: .shared,
    )

    enum Activity: Equatable {
        case idle
        case purchasing(productID: String)
        case restoring
    }

    /// The outcome of the last purchase or restore that the UI has to say
    /// something about. A cancelled sheet is not one of them.
    enum Notice: Equatable {
        /// Ask to Buy, or a bank's confirmation: the purchase will arrive
        /// through `Transaction.updates` if it is approved.
        case pending
        case failed
        case nothingToRestore
    }

    /// Loaded products by identifier; empty until the App Store answers.
    private(set) var products: [String: Product] = [:]
    private(set) var owned: Set<String>
    private(set) var activity: Activity = .idle
    var notice: Notice?
    /// Where this build came from and which TestFlight skins it left behind;
    /// ``SkinHandover/unknown`` until ``handoverResolved()`` returns.
    private(set) var handover = SkinHandover.unknown

    private let defaults: UserDefaults
    private let skins: SkinStore
    private var updates: Task<Void, Never>?
    private var handoverCheck: Task<Void, Never>?

    init(defaults: UserDefaults, skins: SkinStore) {
        self.defaults = defaults
        self.skins = skins
        owned = SkinDefaults.ownedProducts(in: defaults)
    }

    // MARK: - Ownership

    func owns(_ skin: Skin) -> Bool {
        SkinDefaults.usable(skin, owned: owned)
    }

    var ownsEverything: Bool {
        owned.contains(SkinProducts.everything)
    }

    /// The product that unlocks `skin` alone, once loaded.
    func product(for skin: Skin) -> Product? {
        skin.productID.flatMap { products[$0] }
    }

    var everythingProduct: Product? {
        products[SkinProducts.everything]
    }

    /// Replaces the owned set, mirrors it for the extensions, and lets
    /// ``SkinStore`` re-resolve the skin it is wearing.
    func setOwned(_ productIDs: Set<String>) {
        guard productIDs != owned else { return }
        owned = productIDs
        defaults.set(productIDs.sorted(), forKey: SkinDefaults.ownedProductsKey)
        skins.ownershipChanged()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Lifecycle

    /// Call once at launch. Listens for transactions that arrive outside a
    /// purchase call (Ask to Buy approvals, refunds, another device), then
    /// reads the current entitlements and the catalog.
    func start() {
        guard updates == nil else { return }
        // Read before the first refresh rewrites the mirror: what the last run
        // could wear, which after a TestFlight install is its test copies.
        let lastOwned = owned
        // The channel comes first: a TestFlight build owns nothing, whatever
        // sandbox purchases it holds.
        handoverCheck = Task(name: "Skin handover") {
            let channel = await Self.channel()
            handover = SkinHandover(channel: channel, stranded: [], strandedWorn: nil)
            await refreshOwned()
            await resolveHandover(channel: channel, lastOwned: lastOwned)
        }
        updates = Task(name: "Skin transactions") { [weak self] in
            for await update in Transaction.updates {
                if case let .verified(transaction) = update { await transaction.finish() }
                await self?.refreshOwned()
            }
        }
        Task(name: "Skin catalog") {
            await handoverResolved()
            await loadProducts()
        }
    }

    func loadProducts() async {
        guard sellsSkins else { return }
        do {
            let onSale = SkinProducts.all + (PiruClub.isOnSale ? ClubProducts.all : [])
            let loaded = try await Product.products(for: onSale)
            products = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
        } catch {
            Logger.skinShop.error("Product request failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func refreshOwned() async {
        var current: Set<String> = []
        if sellsSkins {
            for await entitlement in Transaction.currentEntitlements {
                guard case let .verified(transaction) = entitlement, transaction.revocationDate == nil else { continue }
                current.insert(transaction.productID)
            }
        }
        #if DEBUG
            // `-piruOwnEverything` wears any skin without a purchase, for
            // screenshots and for looking at a paid skin on a device.
            if ProcessInfo.processInfo.arguments.contains("-piruOwnEverything") {
                current.insert(SkinProducts.everything)
            }
        #endif
        // A refresh that began before the launch learned it is a TestFlight
        // build still ends owning nothing.
        setOwned(sellsSkins ? current : [])
    }

    // MARK: - Handover

    /// Returns once ``handover`` and ``owned`` are both settled for this
    /// launch, so a launch notice reads neither half-loaded.
    func handoverResolved() async {
        await handoverCheck?.value
    }

    /// Whether this build sells skins. TestFlight builds do not: their
    /// purchases are free sandbox copies, so paid skins live in the App Store
    /// version, and TestFlight offers them only to try on.
    var sellsSkins: Bool {
        handover.channel != .testFlight
    }

    private func resolveHandover(channel: SkinHandover.Channel, lastOwned: Set<String>) async {
        var owned: Set<String> = []
        var everHeld: Set<String> = []
        if channel == .appStore {
            for await entitlement in Transaction.currentEntitlements {
                guard case let .verified(transaction) = entitlement, transaction.revocationDate == nil else { continue }
                owned.insert(transaction.productID)
            }
            for await result in Transaction.all {
                if case let .verified(transaction) = result { everHeld.insert(transaction.productID) }
            }
        }
        handover = SkinHandover.resolve(
            channel: channel,
            lastOwned: lastOwned,
            storedChoice: SkinDefaults.storedChoice(in: defaults),
            owned: owned,
            everHeld: everHeld,
        )
    }

    private static func channel() async -> SkinHandover.Channel {
        #if DEBUG
            // `-piruStoreChannel appStore|testFlight` runs a debug build as
            // that channel, to see its notices and shop lines.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-piruStoreChannel"), args.indices.contains(i + 1) {
                switch args[i + 1] {
                case "appStore": return .appStore
                case "testFlight": return .testFlight
                default: break
                }
            }
        #endif
        #if os(iOS)
            // The environment is read from the payload whether or not it
            // verifies: it decides which notice shows, never what is owned.
            guard let transaction = try? await AppTransaction.shared else { return .unknown }
            switch transaction.unsafePayloadValue.environment {
            case .production: return .appStore
            case .sandbox: return .testFlight
            case .xcode: return .development
            default: return .unknown
            }
        #else
            // The Mac app ships as a Developer ID DMG, outside any store.
            return .unknown
        #endif
    }

    // MARK: - Buying

    func purchase(_ product: Product) async {
        guard activity == .idle, sellsSkins else { return }
        activity = .purchasing(productID: product.id)
        defer { activity = .idle }
        do {
            switch try await product.purchase() {
            case let .success(.verified(transaction)):
                await transaction.finish()
                await refreshOwned()
            case .success(.unverified):
                notice = .failed
            case .pending:
                notice = .pending
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            Logger.skinShop.error("Purchase failed: \(error.localizedDescription, privacy: .public)")
            notice = .failed
        }
    }

    /// Buys from a button, then runs `then` whatever the outcome; the caller
    /// reads ``owns(_:)`` to see what the purchase changed.
    func buy(_ product: Product, then: @escaping () -> Void = {}) {
        Task(name: "Buy skin") {
            await purchase(product)
            then()
        }
    }

    /// Restore Purchases. `AppStore.sync()` asks for the Apple Account password,
    /// so it runs only from the button and never at launch.
    func restore() async {
        guard activity == .idle, sellsSkins else { return }
        activity = .restoring
        defer { activity = .idle }
        do {
            try await AppStore.sync()
            await refreshOwned()
            if owned.isEmpty { notice = .nothingToRestore }
        } catch {
            // Dismissing the sign-in sheet throws; that is a cancel, not a failure.
            if case StoreKitError.userCancelled = error { return }
            Logger.skinShop.error("Restore failed: \(error.localizedDescription, privacy: .public)")
            notice = .failed
        }
    }
}

// MARK: - Offer codes

extension View {
    /// Apple's sheet for redeeming an App Store offer code. A redeemed skin
    /// arrives through `Transaction.updates`, like any other purchase.
    func skinCodeRedemption(isPresented: Binding<Bool>) -> some View {
        offerCodeRedemption(options: [], isPresented: isPresented) { _ in }
    }
}
