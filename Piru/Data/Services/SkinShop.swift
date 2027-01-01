import Foundation
import Observation
import os
import StoreKit
import SwiftUI
import WidgetKit

/// What this person owns from the App Store, and the way to buy more.
///
/// Manages skins, Piru Pro, and the off-sale "Everything, Forever" through
/// StoreKit's on-device verified entitlements — no receipt leaves the device.
/// Owned identifiers are mirrored into the app group so the widget and Live
/// Activity, which have no StoreKit, resolve the same skin through
/// ``SkinDefaults/usable(_:in:)``.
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

    /// Verified install metadata read from `AppTransaction.shared`.
    nonisolated struct AppTransactionInfo: Equatable, Sendable {
        var channel: SkinHandover.Channel
        var originalAppVersion: String?
        var originalPurchaseDate: Date?
    }

    /// Loaded products by identifier; empty until the App Store answers.
    private(set) var products: [String: Product] = [:]
    /// Whether the Apple Account is eligible for the annual Piru Pro introductory free trial.
    private(set) var isAnnualTrialEligible: Bool?
    private(set) var owned: Set<String>
    private(set) var activity: Activity = .idle
    var notice: Notice?
    /// Where this build came from and which TestFlight skins it left behind;
    /// ``SkinHandover/unknown`` until ``handoverResolved()`` returns.
    private(set) var handover = SkinHandover.unknown
    /// Original app version from `AppTransaction.shared` (`CFBundleVersion` on
    /// iOS, `CFBundleShortVersionString` on macOS).
    private(set) var originalAppVersion: String?
    /// When this Apple Account first acquired Piru, from `AppTransaction.shared`.
    private(set) var originalPurchaseDate: Date?

    private let defaults: UserDefaults
    private let skins: SkinStore
    private var updates: Task<Void, Never>?
    private var handoverCheck: Task<Void, Never>?

    init(defaults: UserDefaults, skins: SkinStore) {
        self.defaults = defaults
        self.skins = skins
        owned = SkinDefaults.ownedProducts(in: defaults)
        originalAppVersion = Self.launchOriginalAppVersionOverride(in: ProcessInfo.processInfo.arguments)
    }

    // MARK: - Ownership

    func owns(_ skin: Skin) -> Bool {
        SkinDefaults.usable(skin, owned: owned, isProOpen: isProOpen)
    }

    /// Whether Pro is open for this shop's owner. Only the shared shop knows the
    /// 30-day gift and the channel; another one goes by what it owns.
    private var isProOpen: Bool {
        PiruClub.isMember(owning: owned) || (self === SkinShop.shared && PiruClub.standing != .visitor)
    }

    /// Whether Pro is held bought once, so there is no subscription to manage.
    var ownsProForever: Bool {
        owned.contains(ClubProducts.forever)
    }

    var ownsEverything: Bool {
        owned.contains(SkinProducts.everything)
    }

    /// The product that unlocks `skin` alone, once loaded.
    func product(for skin: Skin) -> Product? {
        skin.productID.flatMap { products[$0] }
    }

    /// Replaces the owned set, mirrors it for the extensions, and lets
    /// ``SkinStore`` re-resolve the skin it is wearing.
    func setOwned(_ productIDs: Set<String>) {
        guard productIDs != owned else { return mirrorProOpen() }
        owned = productIDs
        defaults[.skinOwnedProducts] = productIDs.sorted()
        defaults[.proOpen] = isProOpen
        skins.ownershipChanged()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Mirrors whether Pro is open, which the 30-day gift changes with no
    /// purchase, and lets ``SkinStore`` re-resolve a Pro skin it is wearing.
    func mirrorProOpen() {
        let open = isProOpen
        guard defaults[.proOpen] != open else { return }
        defaults[.proOpen] = open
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
        // The channel comes first: a TestFlight or direct build owns nothing,
        // whatever cached purchases it holds.
        handoverCheck = Task(name: "Skin handover") {
            let info = await Self.appTransactionInfo()
            applyAppTransaction(info)
            if self === SkinShop.shared {
                PiruClub.syncPreProGrantIfNeeded()
            }
            await refreshOwned()
            await resolveHandover(channel: info.channel, lastOwned: lastOwned)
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
            if let annual = products[ClubProducts.annual], let subscription = annual.subscription {
                isAnnualTrialEligible = await subscription.isEligibleForIntroOffer
            } else {
                isAnnualTrialEligible = false
            }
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

    /// Whether this build sells skins and Pro. TestFlight builds carry only
    /// sandbox copies, and direct-download Mac builds ship outside the App Store.
    var sellsSkins: Bool {
        handover.channel != .testFlight && handover.channel != .direct
    }

    func applyAppTransaction(_ info: AppTransactionInfo) {
        originalAppVersion = info.originalAppVersion
        originalPurchaseDate = info.originalPurchaseDate
        handover = SkinHandover(channel: info.channel, stranded: [], strandedWorn: nil)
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

    nonisolated static func channel(for environment: AppStore.Environment) -> SkinHandover.Channel {
        switch environment {
        case .production: .appStore
        case .sandbox: sandboxChannel
        case .xcode: .development
        default: .unknown
        }
    }

    /// An archive built with `PIRU_SANDBOX_STORE` sells in TestFlight the way
    /// the App Store build does, with sandbox purchases, so the store can be
    /// tried before a release. Release archives never set it: a TestFlight
    /// purchase never reaches the App Store install.
    private nonisolated static var sandboxChannel: SkinHandover.Channel {
        #if PIRU_SANDBOX_STORE
            .appStore
        #else
            .testFlight
        #endif
    }

    nonisolated static func resolveAppTransactionInfo(
        environment: AppStore.Environment?,
        verifiedOriginalAppVersion: String?,
        verifiedOriginalPurchaseDate: Date?,
        missingChannel: SkinHandover.Channel,
        arguments: [String] = [],
    ) -> AppTransactionInfo {
        let channelOverride = launchChannelOverride(in: arguments)
        let versionOverride = launchOriginalAppVersionOverride(in: arguments)
        let resolvedChannel = channelOverride ?? environment.map(channel(for:)) ?? missingChannel
        return AppTransactionInfo(
            channel: resolvedChannel,
            originalAppVersion: versionOverride ?? verifiedOriginalAppVersion,
            originalPurchaseDate: verifiedOriginalPurchaseDate,
        )
    }

    private nonisolated static func launchChannelOverride(in arguments: [String]) -> SkinHandover.Channel? {
        #if DEBUG
            // `-piruStoreChannel appStore|testFlight|development|direct` runs a
            // debug build as that channel, to see its notices and shop lines.
            if let i = arguments.firstIndex(of: "-piruStoreChannel"), arguments.indices.contains(i + 1) {
                switch arguments[i + 1] {
                case "appStore": return .appStore
                case "testFlight": return .testFlight
                case "development": return .development
                case "direct": return .direct
                default: break
                }
            }
        #endif
        return nil
    }

    private nonisolated static func launchOriginalAppVersionOverride(in arguments: [String]) -> String? {
        #if DEBUG
            // `-piruOriginalAppVersion <ver>` simulates an existing install from
            // an earlier App Store version for grace-grant and Founder checks.
            if let i = arguments.firstIndex(of: "-piruOriginalAppVersion"), arguments.indices.contains(i + 1) {
                return arguments[i + 1]
            }
        #endif
        return nil
    }

    private static func appTransactionInfo(
        arguments: [String] = ProcessInfo.processInfo.arguments,
    ) async -> AppTransactionInfo {
        #if os(iOS) || os(macOS)
            let missingChannel: SkinHandover.Channel = {
                #if os(macOS)
                    .direct
                #else
                    .unknown
                #endif
            }()
            // The environment is read from the payload whether or not it
            // verifies: it decides which notice shows, never what is owned.
            // Original version and purchase date require verification because
            // they feed entitlement grants.
            guard let transaction = try? await AppTransaction.shared else {
                return resolveAppTransactionInfo(
                    environment: nil,
                    verifiedOriginalAppVersion: nil,
                    verifiedOriginalPurchaseDate: nil,
                    missingChannel: missingChannel,
                    arguments: arguments,
                )
            }
            var verifiedVersion: String?
            var verifiedDate: Date?
            if case let .verified(verified) = transaction {
                verifiedVersion = verified.originalAppVersion
                verifiedDate = verified.originalPurchaseDate
            }
            return resolveAppTransactionInfo(
                environment: transaction.unsafePayloadValue.environment,
                verifiedOriginalAppVersion: verifiedVersion,
                verifiedOriginalPurchaseDate: verifiedDate,
                missingChannel: missingChannel,
                arguments: arguments,
            )
        #else
            return resolveAppTransactionInfo(
                environment: nil,
                verifiedOriginalAppVersion: nil,
                verifiedOriginalPurchaseDate: nil,
                missingChannel: .unknown,
                arguments: arguments,
            )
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
