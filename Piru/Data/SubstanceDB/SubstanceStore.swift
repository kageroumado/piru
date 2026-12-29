import Foundation
import GRDB
import Observation
import os
import Synchronization

/// The multi-source substance store. Replaces ``SubstanceLibrary``.
///
/// ## Two databases
///
/// **Bundled `piru-substances.sqlite`** — ships with the app, read-only,
/// replaced atomically on opt-in update. Holds every fact-bearing row from
/// every source with explicit `source_id` attribution. Schema documented in
/// the bundled DB's own `.schema` output.
///
/// **User `piru-user-prefs.sqlite`** — lives in `Documents/`, writable, survives
/// bundled-DB updates. Holds the user's source-priority order and any per-field
/// overrides.
///
/// ## Source-priority resolution
///
/// Most public methods return ``Substance`` values whose fields have been
/// resolved according to the user's enabled-source priority. The resolver runs
/// per-route / per-field SQL with `ORDER BY user.source_preferences.priority
/// ASC LIMIT 1`, so a single indexed query yields the highest-priority value
/// the user trusts for that field.
///
/// ## Concurrency
///
/// Public API is `@MainActor`. Queries are **synchronous blocking reads** —
/// `DatabaseQueue.read` blocks the calling thread until the SQL completes;
/// there is no hop to GRDB's queue and back. The in-memory caches
/// (`resolvedCache`, the batch projection, …) and the off-main launch prewarm keep the
/// hot paths off SQLite, but an uncached query issued from the main actor
/// still pays its full cost there — don't add main-actor call sites assuming
/// reads are free.
@MainActor
@Observable
final class SubstanceStore {
    // MARK: - Lifecycle

    static let shared = SubstanceStore()

    /// Foreground (UI-interactive) connection. Per-field `resolveSubstance`
    /// reads, category counts, lookups — the queries a tap is waiting on — go
    /// here.
    let substancesDB: DatabaseQueue
    /// Second read-only connection to the **same** bundled file, reserved for
    /// the heavy off-main batch reads (the launch `prewarmTask`, the lazy
    /// `categorySummary`/`all` materialization). A `DatabaseQueue` serializes
    /// *all* access through one SQLite connection, so the ~500 ms batch resolve
    /// run on `substancesDB` would block every foreground read (a tab switch, a
    /// detail push) behind it. Both connections open the file `immutable` (see
    /// ``immutableSQLiteURI(for:)``), so they read concurrently without taking
    /// a lock, and a detail push resolves while the prewarm is still running.
    let substancesBatchDB: DatabaseQueue
    /// The user's source-priority table (`piru-user-prefs.sqlite`) and the bundled defaults it is
    /// seeded from. See ``SourcePreferenceStore``.
    private let sourcePreferenceStore: SourcePreferenceStore

    #if DEBUG
        /// Close the user-prefs connection so a test can delete its temp directory
        /// without unlinking a file SQLite still holds open (`BUG IN CLIENT OF
        /// libsqlite3.dylib: vnode unlinked while in use`). Unusable afterwards —
        /// teardown only, last.
        func closeUserPrefsForTesting() {
            sourcePreferenceStore.close()
        }

        /// The prefs store's `PRAGMA journal_mode`, for the test that pins WAL.
        func userPrefsJournalModeForTesting() -> String? {
            sourcePreferenceStore.journalMode()
        }
    #endif

    /// Ordered list of enabled source slugs (highest priority first). Re-read
    /// on every priority change. Bundled defaults seed the user DB on first
    /// launch.
    private(set) var enabledSourceOrder: [String] = []

    /// What the store has read from the bundled database or derived from it, held until its inputs
    /// change. See ``SubstanceStoreMemo``.
    @ObservationIgnored let memo = SubstanceStoreMemo()

    /// Cached resolved substances keyed by canonical name (case-insensitive).
    /// Cleared when the user changes source priority.
    ///
    /// `@ObservationIgnored`: this (and every cache below) is internal
    /// memoization, not observable UI state. It is filled *lazily inside a
    /// getter* (``resolveSubstance``), so without this a SwiftUI body that read
    /// the getter while the cache was cold would write an observed property
    /// mid-`body` — the AttributeGraph `precondition_failure` crash seen in the
    /// `HalfLifeCalculatorView` → `lookup` path. The sole *observable* input the
    /// resolved values derive from is ``enabledSourceOrder``; the body-reachable
    /// getters read it explicitly so source-priority changes still re-render.
    @ObservationIgnored private var resolvedCache: [String: Substance] = [:]

    /// Substance row id → resolved molar mass (`molecular_weight`). Backs the lean
    /// ``molarMass(forSubstanceName:)`` so the tolerance/PD engine can read one
    /// column without paying a full ``resolveSubstance`` (≈18 SQL + chem/effects
    /// decode) per dosed substance. Source-independent (the column is fixed for the
    /// DB's lifetime), so unlike `resolvedCache` it is *not* cleared on a source
    /// reorder; it is naturally discarded when the store is rebuilt for a DB update.
    @ObservationIgnored var molarMassByID: [Int64: Double?] = [:]

    /// Memoized ``pharmacologyParameters(forSubstanceName:)`` per substance name, for the
    /// main-actor readers (effect attenuation, combined depression, session resolve, blood
    /// alcohol). Uncached, each read is a fresh `pk_routes` + `bindings` + `metabolism` SQL
    /// fetch and row decode. The reference dose, metabolites and equivalence factors are
    /// ranked by source priority, so a source reorder clears it with the other
    /// source-derived caches.
    @ObservationIgnored var pharmacologyParamsByName: [String: PharmacologyParameters] = [:]

    /// Memoized ``pkInteractions(forSubstanceName:)`` per substance row id. A
    /// session's detail checks every logged substance, and the same few
    /// substances recur across sessions. Ranked by source priority, so a
    /// source reorder clears it with the other source-derived caches.
    @ObservationIgnored var pkInteractionsByID: [Int64: [PKInteractionHit]] = [:]

    /// The batch projection of the whole catalog and the browse views over it, so the Library tab
    /// does not resolve the whole catalog on every body invalidation. Dropped in lockstep with
    /// `resolvedCache`. See ``CatalogProjection``.
    @ObservationIgnored private let projection = CatalogProjection()
    /// The curated tables read whole and held. See ``CuratedTableCache``.
    @ObservationIgnored private let curatedTables: CuratedTableCache
    /// Schema v7 catalog caches (combination products, mechanistic DDI tables,
    /// country common medications, alias metadata). See `SubstanceStore+OpenPharmaV7.swift`.
    @ObservationIgnored let v7Cache = OpenPharmaV7Cache()

    /// The in-flight (or finished) off-main prefill of the batch projection started in
    /// `init`. ``ensureAllLoaded()`` awaits it so the journal derive resolves
    /// from the batch cache (dict hits) instead of paying ~50 cold heavy reads
    /// on the main actor at launch.
    @ObservationIgnored private var prewarmTask: Task<Void, Never>?

    /// The name, alias, form and family maps, read once in `init`. See ``SubstanceIdentityIndex``.
    private var identity = SubstanceIdentityIndex()
    /// The per-product and per-route tables, read once in `init`. See ``ProductIndexes``.
    private var products = ProductIndexes()

    /// See ``SubstanceIdentityIndex/nameIndex``.
    var nameIndex: [String: Int64] {
        identity.nameIndex
    }

    /// See ``SubstanceIdentityIndex/aliasIndex``.
    var aliasIndex: [String: Int64] {
        identity.aliasIndex
    }

    /// See ``SubstanceIdentityIndex/stubIDs``.
    var stubIDs: Set<Int64> {
        identity.stubIDs
    }

    /// See ``SubstanceIdentityIndex/aliasDisplayIndex``.
    var aliasDisplayIndex: [String: String] {
        identity.aliasDisplayIndex
    }

    /// See ``SubstanceIdentityIndex/aliasIsomerIndex``.
    var aliasIsomerIndex: [String: String] {
        identity.aliasIsomerIndex
    }

    /// See ``SubstanceIdentityIndex/aliasReleaseFormIndex``.
    var aliasReleaseFormIndex: [String: String] {
        identity.aliasReleaseFormIndex
    }

    /// See ``SubstanceIdentityIndex/aliasSaltFormIndex``.
    var aliasSaltFormIndex: [String: String] {
        identity.aliasSaltFormIndex
    }

    /// See ``ProductIndexes/strengths``.
    var productStrengthIndex: [String: ProductStrengths] {
        products.strengths
    }

    /// See ``ProductIndexes/durations``.
    var productDurationIndex: [String: DurationProfile] {
        products.durations
    }

    /// See ``ProductIndexes/release``.
    var productReleaseIndex: [String: ProductRelease] {
        products.release
    }

    /// See ``ProductIndexes/effectCourses``.
    var productEffectCourseIndex: [String: [EffectCourse.Point]] {
        products.effectCourses
    }

    /// Composite lookup key for per-route cited pharmacokinetic Tmax values (`pk_routes`).
    nonisolated struct PKRouteKey: Hashable, Sendable {
        let substanceID: Int64
        let route: RouteOfAdministration
    }

    /// See ``ProductIndexes/pkRouteTmax``.
    var pkRouteTmaxIndex: [PKRouteKey: Double] {
        products.pkRouteTmax
    }

    /// See ``ProductIndexes/esterPK``.
    var esterPKIndex: [String: EsterPKRecord] {
        products.esterPK
    }

    /// See ``SubstanceIdentityIndex/formTitleIndex``.
    var formTitleIndex: [FormKey: String] {
        identity.formTitleIndex
    }

    /// See ``SubstanceIdentityIndex/defaultStereoIndex``.
    var defaultStereoIndex: [Int64: String] {
        identity.defaultStereoIndex
    }

    /// PSID FAMILY (`substance_uid`) → its branded products, flagships first. Feeds
    /// the QuickLog brand picker, whose selection sets `productName` (the key every
    /// downstream brand surface — curve, tablet chips, title — already reads).
    ///
    /// Read from the database once, on first use. A store that prewarms starts
    /// that read off the main actor in `init`, and a reader that arrives while
    /// it runs waits for it.
    var brandProductsByUID: [String: [BrandProduct]] {
        brandProductIndex?.value() ?? [:]
    }

    /// Holds ``brandProductsByUID`` and the read that fills it.
    @ObservationIgnored private var brandProductIndex: BrandProductIndex?

    /// See ``SubstanceIdentityIndex/idToUIDIndex``.
    var idToUIDIndex: [Int64: String] {
        identity.idToUIDIndex
    }

    var allNames: [String] {
        identity.allNames
    }

    /// Designated initializer — the testability seam. Tests construct an
    /// isolated store pointing at the (read-only) bundled substances DB and a
    /// temp-directory user-prefs DB so priority/profile mutations never touch
    /// the shared singleton or the real `Documents/piru-user-prefs.sqlite`.
    /// Production goes through the `private convenience init()` below, which
    /// resolves the real paths and keeps the prewarm enabled.
    ///
    /// - Parameters:
    ///   - substancesDBURL: SQLite file holding the substance facts. Opened
    ///     read-only; must exist.
    ///   - userPrefsDBURL: Writable SQLite file for source priorities, profile
    ///     and overrides. Created (schema + bundled-default seed) if missing.
    ///   - prewarmsAllCache: Whether to fire the detached background task that
    ///     prefills the batch projection, and the one that loads the brand products.
    ///     Defaults to `true` (production behavior); tests pass `false` so
    ///     short-lived instances don't pay a ~600 ms batch resolve they never
    ///     read, and read their brand products on first use.
    /// Whether `init` fired the off-main batch prefill — the production
    /// configuration. Gates the cold-`all` tripwire below: a store built
    /// without the prewarm (tests) reaches the cold arm by design.
    private let prewarmsAllCache: Bool

    init(substancesDBURL: URL, userPrefsDBURL: URL, prewarmsAllCache: Bool = true) {
        self.prewarmsAllCache = prewarmsAllCache
        let connections = SubstanceConnections(url: substancesDBURL)
        self.substancesDB = connections.foreground
        self.substancesBatchDB = connections.batch
        self.sourcePreferenceStore = SourcePreferenceStore(userPrefsDBURL: userPrefsDBURL, substancesDB: connections.foreground)
        self.curatedTables = CuratedTableCache(db: connections.foreground)

        sourcePreferenceStore.seedIfNeeded()
        DatabaseSuspension.adoptCurrentState()
        reloadSourceOrder()
        buildIndexes()
        // A store that prewarms loads the brand products off the main actor
        // (below) through a connection of their own: on the foreground one a
        // main-actor read would wait behind the load, and on the batch one the
        // load would wait behind the prewarm.
        var brandDB = substancesDB
        if prewarmsAllCache, let dedicated = connections.dedicated(label: "piru-substances-brands") {
            brandDB = dedicated
        }
        let brandProducts = BrandProductIndex(db: brandDB, formTitles: Set(formTitleIndex.values.map { $0.lowercased() }))
        brandProductIndex = brandProducts
        Logger.substanceStore.info("SubstanceStore opened: \(self.allNames.count) substances, \(self.enabledSourceOrder.count) enabled sources")
        // Eager-prefill the `all` cache *off the main thread*: a synchronous
        // resolve of the whole catalog on the main actor costs ~660 ms,
        // which the first Library-tab tap — and, more visibly, the first
        // quick-log open — would otherwise pay. The batch loader does its SQL
        // and struct building off the main actor; only publishing the finished
        // array into the cache runs on main.
        if prewarmsAllCache {
            // Brand products are read from a search hit, a substance page, the
            // inventory form and the staged dose editor, all past the launch,
            // so their load runs beside it at utility priority. A reader that
            // arrives before the load ends waits on its lock, which on Apple
            // platforms lends the load that reader's priority.
            Task(name: "Load brand products", priority: .utility) { @concurrent in
                _ = brandProducts.value()
            }
            // Read on the dedicated batch connection so this ~500 ms resolve
            // never blocks a foreground per-field read on `substancesDB`.
            let prewarmDB = substancesBatchDB
            let prewarmOrder = enabledSourceOrder
            prewarmTask = Task(name: "Prewarm substance catalog", priority: .userInitiated) { [weak self] in
                let resolved = await Self.loadBatch(db: prewarmDB, order: prewarmOrder)
                // Drop the prefill if the user reordered/toggled sources while
                // it ran — `reloadSourceOrder()` drops the projection, so the nil
                // check alone would publish a batch resolved with stale order.
                guard let self, self.projection.rows == nil, self.enabledSourceOrder == prewarmOrder else { return }
                self.publishBatch(resolved)
            }
        }
    }

    private convenience init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        self.init(
            substancesDBURL: Self.resolveSubstancesDBURL(),
            userPrefsDBURL: docs.appendingPathComponent("piru-user-prefs.sqlite"),
        )
    }

    // MARK: - Source priority

    private func reloadSourceOrder() {
        enabledSourceOrder = sourcePreferenceStore.enabledOrder()
        resolvedCache.removeAll(keepingCapacity: true)
        projection.drop()
        memo.dropBatchDerived()
        curatedTables.dropSourceRanked()
        pkInteractionsByID.removeAll(keepingCapacity: true)
        pharmacologyParamsByName.removeAll(keepingCapacity: true)
        memo.dropSourceRanked()
        InteractionChecker.invalidateClassCache()
    }

    /// The whole catalog in one batch read on `db`, off the main actor.
    @concurrent
    private nonisolated static func loadBatch(db: DatabaseQueue, order: [String]) async -> [Substance] {
        SubstanceReadModel.loadAllSubstancesBatch(db: db, order: order)
    }

    /// Re-resolve everything cached in the previous app language. The new batch
    /// is built off the main actor first and swapped in with the caches
    /// cleared, so no reader between the two finds the catalog cold.
    func reloadForLanguageChange() async {
        let db = substancesBatchDB
        let order = enabledSourceOrder
        let resolved = await Self.loadBatch(db: db, order: order)
        reloadSourceOrder()
        guard enabledSourceOrder == order else { return }
        projection.publish(resolved)
    }

    /// Set the user's source priority order (highest priority first). Cleared
    /// `resolvedCache` so the next lookup re-resolves with the new order.
    func setSourcePriority(orderedSlugs: [String]) {
        if sourcePreferenceStore.setPriority(orderedSlugs: orderedSlugs) { reloadSourceOrder() }
    }

    /// Reset every source to its bundled default priority + enabled state — the
    /// recommended order. Fixes prefs that went stale after a default changed
    /// (a source promoted in the defaults while an install kept its earlier rank).
    func resetSourcePriorityToDefaults() {
        if sourcePreferenceStore.resetToDefaults() { reloadSourceOrder() }
    }

    /// The user's source-priority table as stored, for a backup.
    func sourcePreferences() -> [SourcePreference] {
        sourcePreferenceStore.preferences()
    }

    /// Whether every source still sits at its bundled default priority and
    /// enabled state — the user has never reordered or toggled one.
    func sourcePreferencesAreDefault() -> Bool {
        sourcePreferenceStore.areDefault()
    }

    /// Writes a backed-up source-priority table over this one. Slugs this
    /// build's bundle does not know are skipped; sources the backup lacks
    /// keep their current rank. A table that changes nothing leaves the
    /// resolved caches warm.
    func restoreSourcePreferences(_ preferences: [SourcePreference]) {
        if sourcePreferenceStore.restore(preferences) { reloadSourceOrder() }
    }

    /// Enable or disable a specific source. Disabled sources never appear in
    /// resolved values; advanced search can still surface them with an
    /// `includeDisabled: true` flag.
    func setSource(_ slug: String, enabled: Bool) {
        if sourcePreferenceStore.setEnabled(slug, enabled: enabled) { reloadSourceOrder() }
    }

    func sourceStates() -> [SourceState] {
        sourcePreferenceStore.states()
    }

    // MARK: - Indexes

    /// Reads the identity and product indexes, and installs the tables whose readers are
    /// `nonisolated` code with no store reference. The installs run only when the identity read
    /// succeeded, before its index is published.
    private func buildIndexes() {
        if let identity = SubstanceIdentityIndex(db: substancesDB) {
            installNonisolatedCatalogs()
            self.identity = identity
        }
        products = ProductIndexes(db: substancesDB)
    }

    /// Hands every table read from `nonisolated` code its rows from this store's database.
    private func installNonisolatedCatalogs() {
        // Which spelling to display per region. Installed here because `displayTitle` reads it from
        // `nonisolated` code with no store reference — see `RegionalSubstanceName`.
        RegionalSubstanceName.load(SubstanceReadModel.regionalNames(db: substancesDB))
        // Curated regional flagship brands shown first in Medical mode — see `LocalBrandName`.
        LocalBrandName.load(SubstanceReadModel.localBrands(db: substancesDB))
        // Each substance's name in the app language, for the same reason — see `LocalizedSubstanceName`.
        LocalizedSubstanceName.load(SubstanceReadModel.localizedNames(db: substancesDB))
        // Which substances take a by-volume dose input. Installed here for the same reason:
        // `Substance.byVolumeDosing` is a computed property with no store reference.
        ByVolumeCatalog.load(SubstanceReadModel.byVolumeCapabilities(db: substancesDB))
        // The tolerance replay reads these from `nonisolated` off-main code with no store
        // reference, so they are installed once here — see `ToleranceModulation`.
        ToleranceModulation.load(SubstanceReadModel.toleranceModulationEdges(db: substancesDB))
        // Three more tables whose readers are `nonisolated` types with no store reference, installed
        // for the same reason and on the same connection.
        CompetingTransporter.load(SubstanceReadModel.attenuationBands(db: substancesDB))
        ActiveIngredient.load(SubstanceReadModel.activeIngredients(db: substancesDB))
        SubstanceModelDatabase.loadCalibrated(
            SubstanceReadModel.flaggedNames(
                PharmacologyParameters.Flag.modelCalibrated, db: substancesDB,
            ),
        )
        // The mechanistic engine's override layer + PD-inheritance relation, and the mechanism
        // category floor, all relocated from Swift literals into the bundled DB. Installed here
        // for the same reason as the calibrated set: they are read from `nonisolated` code with
        // no store reference (the effect builder, the elimination gate, the off-main Pharma seed).
        SubstanceModelDatabase.loadOverrides(SubstanceReadModel.modelOverrides(db: substancesDB))
        SubstanceModelDatabase.loadModelAliases(SubstanceReadModel.modelAliases(db: substancesDB))
        SubstanceModelDatabase.loadCYPRoles(SubstanceReadModel.modelCYPRoles(db: substancesDB))
        let floor = SubstanceReadModel.categoryFloor(db: substancesDB)
        MechanismOfActionDatabase.loadCategoryFloor(prose: floor.prose, bindings: floor.bindings)
        let commonMeds = SubstanceReadModel.loadCommonMedicationsByCountry(db: substancesDB)
        if !commonMeds.isEmpty {
            CountryCommonMedicationsCatalog.load(commonMeds)
        }
    }

    /// Distinguishes marketed enantiomer product names (`Dexedrine`, `Zenzedi`,
    /// `ProCentra`, `Focalin`, `Spravato`) from generic/chemical enantiomer names
    /// (`Dextroamphetamine`, `Dexamfetamine`, `S-(+)-amphetamine`, `Esketamine`)
    /// stored under `aliases.kind = 'distinct_substance'`.
    nonisolated static func isEnantiomerBrandAlias(
        _ alias: String,
        canonicalName: String,
        formTitles: Set<String>,
    ) -> Bool {
        let lower = alias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if formTitles.contains(lower) { return false }
        if lower.contains("(") || lower.contains("-") || lower.contains("hydrochloride") { return false }
        let canonicalLower = canonicalName.lowercased()
        if lower.hasSuffix(canonicalLower) || lower.hasSuffix("amfetamine") || lower.hasSuffix("metamfetamine") {
            return false
        }
        return true
    }

    /// Human-readable name for a source slug, preferring the short names in
    /// ``AppSources/slugToName`` ("peer-review-primary" → "PubMed") over the
    /// bundled `sources` table, and falling back to the slug itself if unknown.
    func sourceDisplayName(forSlug slug: String) -> String {
        AppSources.slugToName[slug] ?? identity.sourceDisplayNames[slug] ?? slug
    }

    // MARK: - Public lookup API

    /// Look up by exact canonical name (case-insensitive).
    ///
    /// **Raw library row — bypasses the user's custom-substance overlay.**
    /// App code must resolve through ``SubstanceLibrary/lookup(_:)`` instead;
    /// this stays `internal` (not `fileprivate`) only because
    /// `MechanismOfActionTests` exercises the raw store directly.
    func lookup(_ name: String) -> Substance? {
        guard let id = nameIndex[name.lowercased()] else { return nil }
        return resolveSubstance(id: id, canonicalName: name)
    }

    /// Look up by canonical name OR any alias (case-insensitive).
    ///
    /// **Raw library row — bypasses the user's custom-substance overlay.**
    /// App code must resolve through the overlay-aware ``SubstanceLibrary``
    /// façade, the only intended resolution path (it lives in its own file,
    /// so this is `internal`).
    func lookupByNameOrAlias(_ nameOrAlias: String) -> Substance? {
        guard let id = substanceID(forNameOrAlias: nameOrAlias) else { return nil }
        return resolveSubstance(id: id, canonicalName: nameOrAlias)
    }

    /// The canonical name of the substance a dose.wiki article slug names.
    ///
    /// **Raw library value** — bypasses the custom overlay; app code resolves
    /// through ``SubstanceLibrary/name(forDosewikiSlug:)``.
    func canonicalName(forDosewikiSlug slug: String) -> String? {
        reader.canonicalName(dosewikiSlug: slug)
    }

    /// Resolve a substance *name or alias* to its library id, mirroring
    /// ``lookupByNameOrAlias(_:)``'s canonical-then-alias precedence.
    ///
    /// The per-field pharmacology and detail accessors resolve through this rather
    /// than `nameIndex` alone, so a substance dosed or queried by an alias
    /// (e.g. a dose logged as `"Lysergic Acid Diethylamide"`, an alias of
    /// canonical `"LSD"`) still resolves its bindings / PK / molar-mass instead of
    /// returning empty. Without it the tolerance engine would see such a dose as
    /// having *no* pharmacology at all and silently drop it.
    func substanceID(forNameOrAlias name: String) -> Int64? {
        let key = name.lowercased()
        let byName = nameIndex[key]
        let byAlias = aliasIndex[key]
        // Canonical name wins — except when it names a data-less stub and the same
        // string also resolves, via the alias index, to a substance that has data.
        // `pyrls` ships "Dextroamphetamine-Amphetamine" as its own row with zero
        // dose, duration, PK and half-life rows; because `nameIndex` is consulted
        // first, logging that exact name resolved to the empty row and drew
        // nothing, while the alias "Adderall" resolved to Amphetamine and drew a
        // full curve.
        //
        // An alias key several substances claim already resolves to a non-stub
        // owner where one exists: the build ranks data over stubs when it picks
        // the key's owner.
        if let byName, !stubIDs.contains(byName) { return byName }
        if let byAlias, !stubIDs.contains(byAlias) { return byAlias }
        return byName ?? byAlias
    }

    /// The substance's dose.wiki page slug, for a name or alias, or `nil` when it
    /// does not resolve or dose.wiki has no page for it. One column read, so a
    /// caller that needs only the slug skips the ~21-query full resolve.
    func dosewikiSlug(forNameOrAlias name: String) -> String? {
        guard let id = substanceID(forNameOrAlias: name) else { return nil }
        if let held = memo.dosewikiSlugs[id] { return held }
        let read: String?
        do {
            read = try substancesDB.read { db in
                try String.fetchOne(db, sql: "SELECT dosewiki_slug FROM substances WHERE id = ?", arguments: [id])
            }
        } catch {
            return nil
        }
        let slug = read.flatMap { $0.isEmpty ? nil : $0 }
        memo.dosewikiSlugs[id] = .some(slug)
        return slug
    }

    // MARK: - PSID resolution (see SubstanceStore+PSID.swift for the name→uid maps)

    /// The fully-resolved substances sharing the PSID FAMILY `uid`; empty when
    /// unknown. **Raw library rows** — bypass the custom overlay; app code resolves
    /// through ``SubstanceLibrary/substances(uid:)``.
    func substances(uid: String) -> [Substance] {
        substanceIDs(forUID: uid).compactMap { resolveSubstance(id: $0, canonicalName: nil) }
    }

    /// See ``SubstanceIdentityIndex/uidIndex``.
    var uidToID: [String: [Int64]] {
        identity.uidIndex
    }

    /// All substances in the library. Lazily resolves on first access; the
    /// resolved array is *not* cached as a unit (resolvedCache caches per
    /// substance so partial fills still benefit from prior work).
    var all: [Substance] {
        // Register the observation dependency (on the reorder-able source order)
        // *before* the warm-cache early return — the projection is @ObservationIgnored,
        // so a body reading `all` would otherwise not re-render on a source reorder.
        let order = enabledSourceOrder
        if let cached = projection.rows { return cached }
        // Every production path must `await ensureAllLoaded()` before anything
        // that reads `all` — the cold arm below builds the whole batch
        // synchronously on the main actor (~500 ms) on the FOREGROUND
        // connection, blocking every other read behind it. The assertion turns
        // a missed await from a silent hang in the field into a caught bug in
        // development; release builds keep the fallback.
        if prewarmsAllCache {
            assertionFailure("Cold SubstanceStore.all on the main actor — await ensureAllLoaded() on this path first.")
        }
        let resolved = SubstanceReadModel.loadAllSubstancesBatch(db: substancesDB, order: order)
        publishBatch(resolved)
        // Intentionally NOT writing to resolvedCache: the batch path omits
        // mechanism / subjective effects / tolerance (loaded by lookup() on
        // demand for the detail view). Poisoning the per-substance cache
        // with partial data would make detail views miss those fields.
        return resolved
    }

    /// Whether the batch cache is already published — the cheap check for a
    /// synchronous caller that must not reach the cold arm of `all` (defer and
    /// retry after ``ensureAllLoaded()`` instead).
    var isBatchCacheWarm: Bool {
        projection.rows != nil
    }

    /// Await the off-main batch prefill started in `init` (or, if the
    /// prewarm was disabled or already dropped, resolve it now).
    /// The journal calls this before deriving so its per-entry resolution lands
    /// on the batch cache (``timelineRow(_:)``) rather than ~50 cold heavy
    /// `resolveSubstance` reads on the main actor at launch.
    func ensureAllLoaded() async {
        if projection.rows != nil { return }
        if let prewarmTask {
            await prewarmTask.value
            if projection.rows != nil { return }
        }
        // Cold path — the prewarm was disabled, or it published under a source
        // order that's since changed (`reloadSourceOrder` drops the projection).
        // Resolve off-main on the batch connection and publish; never pay the
        // ~500 ms batch build synchronously on the main actor.
        let db = substancesBatchDB
        let order = enabledSourceOrder
        let resolved = await Self.loadBatch(db: db, order: order)
        guard projection.rows == nil, enabledSourceOrder == order else { return }
        publishBatch(resolved)
    }

    /// Publishes a batch read into the projection and drops every value built from the last one.
    private func publishBatch(_ rows: [Substance]) {
        projection.publish(rows)
        memo.dropBatchDerived()
    }

    /// The name/alias-keyed view over the batch cache, built lazily on first
    /// use and reused until the projection is replaced.
    private func batchIndex() -> [String: Substance] {
        projection.nameIndex(rows: { all }, identity: { identity })
    }

    /// Row id → lightweight `Substance`, built once from the batch cache and the
    /// `nameIndex` (canonical name → id). Lets ``search`` resolve ranked ids
    /// without SQL. Warms `all` via ``batchIndex()`` on first use.
    func batchByIDIndex() -> [Int64: Substance] {
        projection.idIndex(rows: { all }, identity: { identity })
    }

    /// Lightweight library row for the journal/timeline path — category, routes,
    /// dose-ranges, durations, half-life, aliases — resolved from the batch
    /// cache without the heavy per-substance SQL. Returns `nil` only when the
    /// name matches no library substance (the caller then falls back to the full
    /// overlay-aware lookup, which also covers custom-only substances).
    func timelineRow(_ nameOrAlias: String) -> Substance? {
        batchIndex()[nameOrAlias.lowercased()]
    }

    /// Exact-canonical lightweight projection for the **detail shell** — the hot
    /// header/dose/duration fields from the warm batch cache, with **no** heavy
    /// per-field resolve. Returns `nil` unless the batch cache is already warm
    /// **and** the name is a canonical substance (same exactness as ``lookup``),
    /// so a detail push renders its header instantly from cache when it can, and
    /// the caller cleanly falls back to the full resolve otherwise. Never
    /// triggers a cold `all` build on the calling (main) actor.
    func shellRow(_ name: String) -> Substance? {
        guard projection.rows != nil, nameIndex[name.lowercased()] != nil else { return nil }
        return batchIndex()[name.lowercased()]
    }

    var count: Int {
        allNames.count
    }

    /// Browse-category histogram: for every category a card might show, the
    /// count of browse-surfacing substances that land in it (under their
    /// primary `category` **or** any curated `extraBrowseCategories`). This is
    /// exactly `substances(in: c).count` for each `c`, computed in **one**
    /// bucketing sweep over the batch projection instead of one `.filter` pass
    /// per category — so the Library cards' counts are a single dict lookup.
    ///
    /// Cheap on its own (no per-substance `resolveSubstance`), but it does read
    /// `all`. Call it after ``ensureAllLoaded()`` so the underlying batch cache
    /// is warm and this stays a pure in-memory bucketing — never a cold
    /// main-thread resolve.
    func categorySummary() -> [SubstanceCategory: Int] {
        // Read the observed source-order input *before* the warm-cache early
        // return so a SwiftUI body that reads this `@ObservationIgnored` cache
        // still re-renders when the user reorders sources (which clears the
        // cache via `reloadSourceOrder`). The accessor call is what registers
        // the observation dependency; the value itself isn't needed here.
        _ = enabledSourceOrder
        return projection.categorySummary(rows: { all })
    }

    /// Browse-surfacing substance count per metadata tag (`"common"`,
    /// `"research-chemical"`, …) — one bucketing sweep, so a tag card's count
    /// is a dict hit instead of an O(catalog) filter per body pass. Same
    /// warm-cache discipline as ``categorySummary()``.
    func tagSummary() -> [String: Int] {
        _ = enabledSourceOrder // observation dependency; see `categorySummary()`
        return projection.tagSummary(rows: { all })
    }

    /// Substances in a single category. Uses the per-substance category
    /// resolver, so a substance whose categories differ across sources lands
    /// in whichever category the highest-priority enabled source assigns.
    func substances(in category: SubstanceCategory) -> [Substance] {
        _ = enabledSourceOrder // observation dependency; see `categorySummary()`
        return projection.substances(in: category, rows: { all })
    }

    /// Every benzodiazepine carrying a cited diazepam-equivalence, name-sorted,
    /// for the equivalence converter tool. One batched window query picks the
    /// highest-priority enabled source per substance — the same resolution
    /// ``resolvedDiazepamEquivalent(db:substanceID:)`` does per detail, but
    /// without N+1-resolving every benzo's full record. Cached after first load.
    func benzoEquivalences() -> [BenzoEquivalence] {
        curatedTables.benzoEquivalences(order: { enabledSourceOrder })
    }

    /// Whether a substance carries one `substance_flags` flag, resolved by name or alias. Flags are
    /// model/logic gates rather than display vocabulary, which is why they are not projected onto
    /// ``Substance`` alongside `tags` — nothing renders one.
    func hasFlag(_ flag: String, forSubstanceName name: String) -> Bool {
        guard let id = substanceID(forNameOrAlias: name) else { return false }
        if let held = memo.flaggedIDs[flag] { return held.contains(id) }
        guard let ids = SubstanceReadModel.flaggedIDs(flag, db: substancesDB) else {
            return SubstanceReadModel.hasFlag(flag, substanceID: id, db: substancesDB)
        }
        memo.flaggedIDs[flag] = ids
        return ids.contains(id)
    }

    /// Every opioid carrying an MME row, in curated converter order (morphine, the reference
    /// standard, leads). The opioid counterpart of ``benzoEquivalences()`` and resolved the same way:
    /// one batched window query picking the highest-priority enabled source per substance. Cached
    /// after first load.
    ///
    /// A row that is not `linear` yields `mmePerMg == nil` — the un-convertible opioids stay in the
    /// list so the converter can *explain* why it will not convert them, which is the whole reason
    /// they are carried rather than omitted.
    func opioidEquivalences() -> [OpioidEquivalence] {
        curatedTables.opioidEquivalences(order: { enabledSourceOrder })
    }

    /// The curated metabolic-modulation rules — which drug or lifestyle context inhibits or induces
    /// which clearing enzyme. The substrate side is not stored: ``MetabolicModulation`` joins these
    /// against a substance's own `metabolism` rows, so one rule reaches every drug that enzyme clears.
    /// Not source-derived, so read once and never invalidated.
    func enzymeModulators() -> [MetabolicModulation.Modulator] {
        curatedTables.enzymeModulators()
    }

    /// Tag-derived enzyme interactions materialized by the pipeline: perpetrator→victim→interaction.
    /// Keyed by lowercased perpetrator name, then lowercased victim name for O(1) pair lookup.
    func tagEnzymeInteractions() -> [String: [String: TagEnzymeInteraction]] {
        curatedTables.tagEnzymeInteractions()
    }

    /// The curated pair-generated active species (cocaethylene, ethylphenidate) with their precursor
    /// slots. Read once and held; ``CombinationMetabolite`` matches against them.
    func combinationMetabolites() -> [CombinationMetabolite.Definition] {
        curatedTables.combinationMetabolites()
    }

    /// Whether a substance has at least one active metabolite in the `metabolism` table. The
    /// body-load readout qualifies "fully eliminated" when the parent cleared but a longer-lived
    /// active metabolite may persist. Not source-derived.
    func hasActiveMetabolite(_ canonicalName: String) -> Bool {
        curatedTables.hasActiveMetabolite(canonicalName)
    }

    /// The substances whose clearing enzyme saturates across their dose range, keyed by lowercased
    /// canonical name and by every alias — the answer to "does this substance get the dose-scaled
    /// linear-decline curve, and with what parameters". A handful of rows the timeline consults for
    /// every logged dose, so they are read once and held, and dropped with the equivalence tables on
    /// a source reorder.
    ///
    /// Each row is paired here with the substance's own resolved
    /// ``PharmacologyParameters/bioavailabilityFraction``: F is a `pk_routes` fact the resolver
    /// already picks a coherent row for, so the curve reads the same number the occupancy math does.
    func zeroOrderProfiles() -> [String: ZeroOrderProfile] {
        curatedTables.zeroOrderProfiles(
            order: { enabledSourceOrder },
            bioavailability: { pharmacologyParameters(forSubstanceName: $0).bioavailabilityFraction },
        )
    }

    /// The weight-scaled zero-order kinetics for a substance, or `nil` when it eliminates
    /// first-order like everything else — the switch the timeline, the phase bar and the elimination
    /// readout all consult.
    func zeroOrderKinetics(forSubstanceName name: String, weightKg: Double) -> PKModel.ZeroOrderKinetics? {
        guard let profile = zeroOrderProfiles()[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
        else { return nil }
        return PKModel.zeroOrderKinetics(
            vmaxMgPerMin: profile.row.vmaxMgPerMin,
            referenceWeightKg: profile.row.referenceWeightKg,
            kaPerMin: profile.row.kaPerMin,
            bioavailability: profile.bioavailability,
            weightKg: weightKg,
        )
    }

    /// How a full meal moves an oral dose of `name`: the logged product's own row ("Adderall XR"),
    /// else a product row the name itself is (a dose logged as "Marinol"), else the substance's
    /// base-form row, else the generic delay. `nil` only when the table has none of them.
    /// `food_effects` is curated from one source, so it is read once and never invalidated.
    func foodEffect(forSubstanceName name: String, product: String?) -> FoodEffect? {
        let table = curatedTables.foodEffects()
        let nameKey = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let productKey = product.map(EffectSubstanceCatalog.profileKey)
        return productKey.flatMap { table.byProduct[$0] }
            ?? table.byProduct[EffectSubstanceCatalog.profileKey(nameKey)]
            ?? table.bySubstance[nameKey]
            ?? table.generic
    }

    /// The curated antidepressant subclass for a substance, from `substances.drug_class` — a few
    /// dozen rows read whenever an antidepressant detail page draws its class card. Read once and
    /// held; not source-derived.
    func drugClass(forName name: String) -> CuratedDrugClass? {
        curatedTables.drugClass(forName: name)
    }

    /// The `class_reference_compounds` rungs of the benzodiazepine duration ladder, shortest-acting
    /// first. Six names read on every benzodiazepine detail page, held once read; an empty result is
    /// not held, since a ladder with no reference compounds is six facts missing rather than a ladder.
    func benzoLadderReferenceNames() -> [String] {
        curatedTables.benzoLadderReferenceNames()
    }

    /// `class_representatives` as substance id → the tolerance classes that substance stands in for.
    /// A handful of rows that every pharmacology resolve consults, so it is read once and held. Not
    /// source-derived (a representative's identity does not depend on the user's source order), so it
    /// is never invalidated.
    func classRepresentativeClasses() -> [Int64: Set<ReceptorClasses.ReceptorClass>] {
        curatedTables.classRepresentativeClasses()
    }

    /// `substance_interaction_classes` as lowercased name → the interaction classes that name carries,
    /// aliases included: what ``InteractionChecker`` resolves a logged name into. Read once and held.
    ///
    /// An empty result is not held: every override the checker has comes from this one read, so
    /// memoizing a failed one would silently return every barbiturate and beta-blocker to the
    /// interaction-invisible `other` class for the rest of the process.
    func interactionClasses() -> [String: [DrugClass]] {
        curatedTables.interactionClasses(reader: { reader })
    }

    /// `category_interaction_classes` as category raw value → the interaction class it falls back to.
    /// Read once and held; an empty result is not held, for the same reason as
    /// ``interactionClasses()``.
    func categoryInteractionClasses() -> [String: DrugClass] {
        curatedTables.categoryInteractionClasses(reader: { reader })
    }

    /// `saturable_kinetics` in full, in curated display order — the substances whose dose does not map
    /// proportionally onto exposure. Six rows the Ceiling-Effect tool reads on every appearance, held
    /// once read.
    func saturableKinetics() -> [SaturableKineticsRow] {
        curatedTables.saturableKinetics()
    }

    /// `bioavailability_by_dose` in full, keyed by lowercased canonical name and ascending by dose.
    /// Read by both the ceiling curves and the gabapentinoid comparison, which is why it is one table
    /// and one cache.
    func bioavailabilityByDose() -> [String: [BioavailabilityPoint]] {
        curatedTables.bioavailabilityByDose()
    }

    /// The canonical names of every class representative, for the tolerance recompute's batch request:
    /// their pharmacology must be resolved alongside the logged substances so the missing-PK fallback
    /// has each representative's PK template in hand.
    func classRepresentativeNames() -> [String] {
        if let held = memo.classRepresentativeNames { return held }
        let ids = Set(classRepresentativeClasses().keys)
        guard !ids.isEmpty else { return [] }
        guard let names = try? substancesDB.read({ db in
            try String.fetchAll(
                db,
                sql: "SELECT canonical_name FROM substances WHERE id IN (\(ids.map(String.init).joined(separator: ",")))",
            )
        }) else { return [] }
        memo.classRepresentativeNames = names
        return names
    }

    /// Categories that have at least one browsable substance after resolution.
    /// Derived from the ``categorySummary()`` histogram so it can never disagree
    /// with the cards' counts.
    var nonEmptyCategories: [SubstanceCategory] {
        _ = enabledSourceOrder // observation dependency; see `categorySummary()`
        return projection.nonEmptyCategories(rows: { all })
    }

    // MARK: - Substance resolver (source-priority aware)

    /// Test-only override for the resolved content language. nil = derive from
    /// the app's UI language (``SubstanceReadModel/contentLanguage``). Lets
    /// tests exercise the locale-first text resolution without changing the
    /// process locale.
    var languageOverride: ContentLanguage?

    /// The resolution engine bound to this store's current inputs: the
    /// foreground connection, the user's enabled-source order, and the content
    /// language (honoring ``languageOverride``). Constructing it reads
    /// ``enabledSourceOrder``, which registers the source-order observation
    /// dependency — a SwiftUI body that resolves through the reader re-renders
    /// when the user reorders sources.
    var reader: SubstanceReadModel {
        SubstanceReadModel(
            db: substancesDB,
            order: enabledSourceOrder,
            language: languageOverride ?? SubstanceReadModel.contentLanguage,
        )
    }

    /// Which additive editorial columns the opened `substances` table carries,
    /// probed once via `PRAGMA table_info` and cached. Checked per-column so a
    /// DB that has `popular_aliases`/`misconceptions` but predates
    /// `combinations`/`water_heat` still loads what it has.
    @ObservationIgnored private var editorialColumnSet: Set<String>?

    private func editorialColumns() -> Set<String> {
        if let editorialColumnSet { return editorialColumnSet }
        let all: Set = [
            "popular_aliases", "misconceptions", "combinations", "water_heat", "default_route",
            "is_approved_medicine", "medical_category", "atc_primary", "who_essential",
        ]
        let present: Set<String> = (try? substancesDB.read { db -> Set<String> in
            let names = try Row.fetchAll(db, sql: "PRAGMA table_info(substances)")
                .compactMap { $0["name"] as String? }
            return all.intersection(names)
        }) ?? []
        editorialColumnSet = present
        return present
    }

    private func resolveSubstance(id: Int64, canonicalName _: String?) -> Substance? {
        let reader = self.reader
        // Language is part of the cache key so a mid-session app-language change
        // re-resolves locale-first text instead of serving stale-language rows.
        let cacheKey = "\(id)|\(reader.language.rawValue)"
        if let cached = resolvedCache[cacheKey] { return cached }
        let resolved = reader.substance(id: id, editorialColumns: editorialColumns())
        if let resolved {
            resolvedCache[cacheKey] = resolved
        }
        return resolved
    }
}

/// The brand products by PSID family, and the one read that fills them.
/// The first caller of ``value()`` runs the read under the lock; a caller
/// that arrives meanwhile waits there and gets the same index. The connection
/// is released once the index is read.
private final nonisolated class BrandProductIndex: Sendable {
    private enum State: Sendable {
        /// The connection to read through, and the lowercased form titles
        /// that tell a marketed enantiomer brand from a chemical name.
        case unread(DatabaseQueue, formTitles: Set<String>)
        case read([String: [SubstanceStore.BrandProduct]])
    }

    private let lock: Mutex<State>

    init(db: DatabaseQueue, formTitles: Set<String>) {
        lock = Mutex(.unread(db, formTitles: formTitles))
    }

    /// Branded products (`aliases` kind='brand', plus marketed enantiomer brands
    /// stored as `distinct_substance` with `isomer IS NOT NULL`) grouped by FAMILY
    /// uid for the QuickLog brand picker, tagged with isomer, curve/strengths, and
    /// optional Schema v7 regulatory metadata. Empty when the read fails.
    func value() -> [String: [SubstanceStore.BrandProduct]] {
        lock.withLock { state -> [String: [SubstanceStore.BrandProduct]] in
            switch state {
            case let .read(index):
                return index
            case let .unread(db, formTitles):
                var index: [String: [SubstanceStore.BrandProduct]] = [:]
                do {
                    index = try SubstanceReadModel.loadBrandProducts(db: db, formTitles: formTitles)
                } catch {
                    Logger.substanceStore.warning("brand aliases unavailable (\(error.localizedDescription, privacy: .public)) — brand pill disabled")
                }
                state = .read(index)
                return index
            }
        }
    }
}
