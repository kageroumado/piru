import Foundation
import GRDB
import Observation
import os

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
/// (`resolvedCache`, `allCache`, …) and the off-main launch prewarm keep the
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
    /// Source priorities, profile and overrides. WAL mode, observing
    /// ``DatabaseSuspension``: reads keep working while the app is suspended in
    /// the background; writes are user-driven and foreground-only.
    private let userPrefsDB: DatabaseQueue

    #if DEBUG
        /// Close the user-prefs connection so a test can delete its temp directory
        /// without unlinking a file SQLite still holds open (`BUG IN CLIENT OF
        /// libsqlite3.dylib: vnode unlinked while in use`). Unusable afterwards —
        /// teardown only, last.
        func closeUserPrefsForTesting() {
            try? userPrefsDB.close()
        }

        /// The prefs store's `PRAGMA journal_mode`, for the test that pins WAL.
        func userPrefsJournalModeForTesting() -> String? {
            try? userPrefsDB.read { db in try String.fetchOne(db, sql: "PRAGMA journal_mode") }
        }
    #endif

    /// The `file:` URI that opens `url` with SQLite's `immutable=1` parameter:
    /// the file is declared unchanging, so SQLite takes no lock on it, reads no
    /// `-wal`, and creates no `-shm`. This is what keeps the substance
    /// connections out of the `0xdead10cc` suspension kill — there is no lock
    /// to be caught holding. Both files it is used on hold still: the bundled
    /// resource is immutable, and an applied update is replaced by unlink and
    /// rename, which leaves an open connection reading the old inode.
    /// Apple's SQLite is built with URI filenames enabled, so no open flag is
    /// needed. `?`, `#` and `%` in the path are percent-encoded, as the URI
    /// grammar requires.
    nonisolated static func immutableSQLiteURI(for url: URL) -> String {
        let path = url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
        return "file:\(path)?immutable=1"
    }

    /// Ordered list of enabled source slugs (highest priority first). Re-read
    /// on every priority change. Bundled defaults seed the user DB on first
    /// launch.
    private(set) var enabledSourceOrder: [String] = []

    /// Identity of the data every resolution reads: the substance database
    /// file in use (path, size, modification date), the enabled source order,
    /// the language titles and text resolve in, and whether a title is its
    /// local brand (``LibraryMode/medical``). Anything that keeps resolved
    /// values keys on this, so a database update, a source reorder, a
    /// language switch or a Library Mode switch misses instead of serving
    /// stale rows.
    var dataSignature: String {
        let url = Self.resolveSubstancesDBURL()
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let names = LocalizedSubstanceName.usesEnglishNames ? "en-names" : "local-names"
        let brands = LocalBrandName.isActive ? "brands" : "generics"
        return "\(url.lastPathComponent)|\(size)|\(modified)|\(enabledSourceOrder.joined(separator: ","))|\(ContentLanguage.current.rawValue)|\(names)|\(brands)"
    }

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

    /// Cached `all`/`substances(in:)` results, so the Library tab does not
    /// resolve the whole catalog on every body invalidation. Cleared in
    /// lockstep with `resolvedCache`.
    @ObservationIgnored private var allCache: [Substance]?
    @ObservationIgnored private var substancesByCategoryCache: [SubstanceCategory: [Substance]] = [:]
    @ObservationIgnored private var nonEmptyCategoriesCache: [SubstanceCategory]?
    /// Browse-category histogram — every category (primary + curated
    /// `extraBrowseCategories`) a browse-surfacing substance lands in, with its
    /// count. Drives the Library cards' counts and the `nonEmptyCategories` /
    /// `browsable` gating without per-category `.filter` passes over `all`.
    /// Built in one bucketing sweep; invalidated in lockstep with `allCache`.
    @ObservationIgnored private var categorySummaryCache: [SubstanceCategory: Int]?
    /// Browse-surfacing substance count per metadata tag — the tag cards'
    /// counterpart to `categorySummaryCache`, invalidated in lockstep.
    @ObservationIgnored private var tagSummaryCache: [String: Int]?
    /// Benzodiazepine diazepam-equivalences for the converter tool — one batched
    /// query, cached after first load. Cleared with the other source-derived caches.
    @ObservationIgnored private var benzoEquivalenceCache: [BenzoEquivalence]?
    /// Opioid MME rows for the converter tool — the opioid counterpart of
    /// ``benzoEquivalenceCache``, invalidated with it.
    @ObservationIgnored private var opioidEquivalenceCache: [OpioidEquivalence]?
    /// `class_representatives` in full: substance id → the tolerance classes it stands in for. A
    /// handful of rows that every pharmacology resolve consults, so it is read once and held. Not
    /// source-derived (a representative's identity does not depend on the user's source order), so it
    /// is never invalidated.
    @ObservationIgnored private var classRepresentativeCache: [Int64: Set<ReceptorClasses.ReceptorClass>]?
    /// `substances.drug_class` for every substance carrying one — a few dozen rows read whenever an
    /// antidepressant detail page draws its class card. Not source-derived, so never invalidated.
    @ObservationIgnored private var drugClassCache: [String: CuratedDrugClass]?
    /// The benzodiazepine duration ladder's rungs, in curated order. Six names read on every
    /// benzodiazepine detail page. Not source-derived, so never invalidated; an empty result is not
    /// held, since a ladder with no reference compounds is six facts missing rather than a ladder.
    @ObservationIgnored private var benzoLadderReferenceCache: [String]?
    /// `substance_interaction_classes` expanded across every alias, and the per-category fallbacks:
    /// what ``InteractionChecker`` resolves a logged name into. Whole-table lookups consulted on every
    /// pairing, so they are read once and held. Not source-derived, so never invalidated.
    @ObservationIgnored private var interactionClassCache: [String: [DrugClass]]?
    @ObservationIgnored private var categoryInteractionClassCache: [String: DrugClass]?
    /// `enzyme_modulators` in full — a dozen rules every substance page and the interaction checker
    /// join against. Not source-derived (a rule's identity is a curated id, not a substance), so it is
    /// read once and never invalidated. ``combinationMetaboliteCache`` is the same shape.
    @ObservationIgnored private var enzymeModulatorCache: [MetabolicModulation.Modulator]?
    @ObservationIgnored private var combinationMetaboliteCache: [CombinationMetabolite.Definition]?
    @ObservationIgnored private var tagEnzymeInteractionCache: [String: [String: TagEnzymeInteraction]]?
    /// Lowercased canonical names of substances carrying at least one `metabolism` row with
    /// `metabolite_active = 1`. The body-load readout qualifies "fully eliminated" when the
    /// parent cleared but a longer-lived active metabolite may persist. Not source-derived.
    @ObservationIgnored private var activeMetaboliteNamesCache: Set<String>?
    /// `zero_order_kinetics` in full, keyed by canonical name: which substances clear at a fixed
    /// mass-per-time, and the parameters their dose-scaled curve is drawn from. A handful of rows the
    /// timeline consults for every logged dose, so it is read once and held. Source-derived (both the
    /// row and the bioavailability it is paired with resolve by source priority), so it is cleared
    /// with the equivalence caches.
    @ObservationIgnored private var zeroOrderKineticsCache: [String: ZeroOrderProfile]?
    /// `food_effects` in full — a few rows every oral dose logged with a meal consults. Curated from
    /// one source, so it is never invalidated.
    @ObservationIgnored private var foodEffectsCache: FoodEffectTable?
    /// `saturable_kinetics` in full — six rows the Ceiling-Effect tool reads on every appearance. Not
    /// source-derived, so it is never invalidated.
    @ObservationIgnored private var saturableKineticsCache: [SaturableKineticsRow]?
    /// `bioavailability_by_dose` in full, keyed by lowercased canonical name. Read by both the ceiling
    /// curves and the gabapentinoid comparison, which is why it is one table and one cache.
    @ObservationIgnored private var bioavailabilityByDoseCache: [String: [BioavailabilityPoint]]?
    /// Schema v7 catalog caches (combination products, mechanistic DDI tables,
    /// country common medications, alias metadata). See `SubstanceStore+OpenPharmaV7.swift`.
    @ObservationIgnored let v7Cache = OpenPharmaV7Cache()

    /// Name/alias (lowercased) → lightweight batch row, derived from `allCache`.
    /// This is the journal/timeline resolution path: it carries everything
    /// `ActiveSubstanceState.from` and the category facet need (category,
    /// routes/dose-ranges, durations, half-life, aliases) **without** the heavy
    /// per-substance `resolveSubstance` SQL (mechanism, bindings, chem identity).
    /// Built lazily on first access; invalidated in lockstep with `allCache`.
    @ObservationIgnored private var batchByName: [String: Substance]?

    /// Row id → lightweight `Substance`, derived from the batch cache. Lets
    /// ``search(_:limit:)`` resolve its ranked ids from the warm cache instead of
    /// running the heavy per-substance ``resolveSubstance`` (≈21 SQL each) for
    /// every one of up to `limit` results — which made each settled keystroke
    /// fire ~1k SQL queries on the main actor. Invalidated with `batchByName`.
    @ObservationIgnored private var batchByID: [Int64: Substance]?

    /// The in-flight (or finished) off-main prefill of `allCache` started in
    /// `init`. ``ensureAllLoaded()`` awaits it so the journal derive resolves
    /// from the batch cache (dict hits) instead of paying ~50 cold heavy reads
    /// on the main actor at launch.
    @ObservationIgnored private var prewarmTask: Task<Void, Never>?

    /// All substance canonical names (lowercased) → row id. Built once at
    /// startup so `lookup` / `lookupByNameOrAlias` / `search` don't pay the
    /// full SQL scan tax.
    private(set) var nameIndex: [String: Int64] = [:]
    /// Normalized alias → the one substance it resolves to. A key several
    /// substances claim ("k": Ketamine and Clonazepam) maps to the claimant the
    /// build chose (`aliases.owns_key`, set by `resolve_alias_owners()`): a
    /// curated popular alias, then data over a stub, then popularity.
    private(set) var aliasIndex: [String: Int64] = [:]
    /// Row ids the build flagged `is_stub` — no dose, duration, protocol,
    /// half-life or binding data from any source. They stay in the library (their
    /// identifiers and aliases are still worth having) but lose name-resolution
    /// ties to a substance that actually carries data. A tie-break signal about
    /// this catalog, not a verdict on the molecule — the "Limited data" label has
    /// its own gate in `CompoundDisplayClass.mayReportLimitedData`.
    private(set) var stubIDs: Set<Int64> = []
    /// Normalized alias → the alias in its display casing ("concerta" → "Concerta").
    /// `alias_normalized` is the *pipeline's* normalization — Greek-cap folding and
    /// all — which `lowercased()` does not reproduce, so a search hit recovers its
    /// display form through this map rather than by re-deriving it. Read by
    /// ``rankedSearch`` to title a row with the name the user actually typed.
    private(set) var aliasDisplayIndex: [String: String] = [:]
    /// Normalized alias → isomer code, for the facet-annotated aliases only
    /// ("focalin" → "D", "esketamine" → "S"). Lets a logged brand/enantiomer
    /// string recover its form during the PSID backfill. Built from `aliases.isomer`.
    private(set) var aliasIsomerIndex: [String: String] = [:]
    /// Normalized alias → release-form code ("concerta"/"adderall xr" → "XR",
    /// "vivitrol" → "DEP"). The release sibling of ``aliasIsomerIndex``, built from
    /// `aliases.release_form`; an alias can carry both ("focalin xr" → D + XR).
    ///
    /// Identity/label only: no source carries a distinct extended-release dose or
    /// duration, so this recovers *which form a logged string named* — it never
    /// selects a dose ladder, and there is deliberately no release picker.
    private(set) var aliasReleaseFormIndex: [String: String] = [:]
    /// Normalized alias → injectable-ester label ("estradiol valerate" →
    /// "Valerate"), from `aliases.salt_form`. The salt/ester sibling of
    /// ``aliasReleaseFormIndex``: lets a search for "Estradiol Valerate" stage the
    /// dose with the ester pre-set on `saltForm`. Populated only for esters (mineral
    /// salts normalize onto the base and can't be tagged).
    private(set) var aliasSaltFormIndex: [String: String] = [:]
    /// Lowercased product name → the strengths it ships in (`product_strengths`).
    /// Lets a logged brand ("concerta") be entered as a *pill* by tapping a real
    /// strength. Display/entry only — see ``ProductStrengths``. Built at load by a
    /// small separate read so its absence in an older bundled DB degrades to "no
    /// chips" rather than failing the whole index build.
    private(set) var productStrengthIndex: [String: ProductStrengths] = [:]
    /// Lowercased product name → its duration-of-effect envelope
    /// (`product_durations`). Lets an extended-release brand ("concerta",
    /// "adderall xr") draw a curve of the labeled length instead of its parent's
    /// immediate-release curve. Keyed by the specific product, not the release-form
    /// umbrella. Built at load by a small separate read so its absence in an older
    /// bundled DB degrades to "base curve / marker" rather than failing the build.
    private(set) var productDurationIndex: [String: DurationProfile] = [:]
    /// Lowercased product name → how it releases its dose (`product_release`): the
    /// inputs the body-load model sums for a dose logged under the product. Built at
    /// load by a small separate read so its absence in an older bundled DB leaves the
    /// product on the single absorption rate fitted to its effect envelope.
    private(set) var productReleaseIndex: [String: ProductRelease] = [:]
    /// Lowercased product name → its measured time course of effect
    /// (`product_effect_course`): the points the timeline's effect curve passes for a
    /// dose logged under the product. Built at load by a small separate read so its
    /// absence in an older bundled DB leaves every product on its duration envelope.
    private(set) var productEffectCourseIndex: [String: [EffectCourse.Point]] = [:]
    /// Composite lookup key for per-route cited pharmacokinetic Tmax values (`pk_routes`).
    nonisolated struct PKRouteKey: Hashable, Sendable {
        let substanceID: Int64
        let route: RouteOfAdministration
    }

    /// `(substance_id, route)` → cited time-to-peak in minutes from `pk_routes.tmax_min`,
    /// preferring human study rows. Used by `PKResolver` when a substance has no acute
    /// `DurationProfile` (weekly GLP-1 peptides, chronic medications).
    private(set) var pkRouteTmaxIndex: [PKRouteKey: Double] = [:]
    /// `ester_id` → depot PK parameters for an injectable hormone ester
    /// (`ester_pk`). Feeds the Injection Levels tool's three-compartment serum-level
    /// curve. Built at load by a small separate read so its absence in an older
    /// bundled DB degrades to "tool shows no esters" rather than failing the build.
    private(set) var esterPKIndex: [String: EsterPKRecord] = [:]
    /// Composed form titles from `substance_forms` — "Methylphenidate",
    /// "Methylphenidate XR", "Dexmethylphenidate XR" (the cross-axis Focalin XR
    /// form), "Naltrexone Depot". The build composes these once, so the app never
    /// re-implements title assembly (or duplicates the curated `titleSuffix`
    /// vocabulary) and can't drift from the DB.
    ///
    /// Keyed by **row id**, not uid: fold-family siblings that are co-familied but
    /// unfolded (Etiracetam/Levetiracetam) share a uid while having different
    /// titles, so a uid key would collide. Salt is excluded from the key — the
    /// index covers only `salt='0'` rows, which is exhaustive for name resolution
    /// since salt is deliberately never alias-annotated (see `aliases.salt_form`).
    private(set) var formTitleIndex: [FormKey: String] = [:]
    /// Row id → the stereo facet of that row's default form. `"0"` for nearly
    /// every substance; an enantiomer the build keeps as its own row carries its
    /// own (Levetiracetam `"S"`), so a dose that names no isomer still lands on it.
    private(set) var defaultStereoIndex: [Int64: String] = [:]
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

    /// PSID FAMILY (`substances.substance_uid`) → member row ids. One-to-many:
    /// fold-family siblings (racemate + enantiomers, IR + XR) share a uid, so a
    /// FAMILY can map to several substance rows. Built once at init alongside
    /// ``nameIndex``. Drives ``substances(uid:)`` / ``substanceUID(forNameOrAlias:)``.
    private var uidIndex: [String: [Int64]] = [:]
    /// Reverse of ``uidIndex`` — row id → its FAMILY, for the O(1) name→uid path.
    private(set) var idToUIDIndex: [Int64: String] = [:]
    private(set) var allNames: [String] = []

    /// `source.slug` → `source.display_name`. Built once at init; consumed by
    /// the detail view's source-attribution rows so users see "TripSit
    /// factsheets" rather than the raw slug "tripsit".
    private var sourceDisplayNames: [String: String] = [:]

    /// The bundled substances DB the app shipped with. A missing resource is a
    /// build/packaging error — it is byte-identical for every install, so it
    /// can't be the device-specific launch crash; `fatalError` here asserts a
    /// true invariant (and would surface immediately in development).
    static func bundledSubstancesDBURL() -> URL {
        guard let bundleURL = Bundle.main.url(forResource: "piru-substances", withExtension: "sqlite") else {
            fatalError("Bundled piru-substances.sqlite missing from app bundle. Run `pipeline/build.sh` and add the result to the Piru target.")
        }
        return bundleURL
    }

    /// The SQLite file to open at launch: the database bundled with the app.
    static func resolveSubstancesDBURL() -> URL {
        removeDownloadedDatabaseCopy()
        return bundledSubstancesDBURL()
    }

    /// Frees the database copy a TestFlight build may have downloaded into
    /// `Documents/`, which is user-visible through file sharing.
    private static func removeDownloadedDatabaseCopy() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for name in ["piru-substances-updated.sqlite", "piru-substances-updated.manifest.json"] {
            try? FileManager.default.removeItem(at: documents.appendingPathComponent(name))
        }
    }

    /// Open the writable user-prefs DB, recovering from on-disk corruption. The
    /// prefs DB holds only source priorities / profile / overrides — all
    /// re-seedable from bundled defaults — so a corrupt file or a bad leftover
    /// `-wal`/`-shm` (commonly left when the app is killed mid-write) is deleted
    /// and recreated rather than crashing the app at launch.
    ///
    /// Only *corruption* (`SQLITE_NOTADB`, `SQLITE_CORRUPT`) earns the delete.
    /// The other reason an otherwise healthy sandbox refuses the open is Data
    /// Protection: when the app is launched into the background while the
    /// device is still locked (widget timeline refresh, background task), files
    /// with complete protection are unreadable and the open throws `EPERM`.
    /// That is transient — a plain foreground launch would have succeeded — so
    /// deleting the user's priorities over it would be data loss, and crashing
    /// would be a launch-time crash on every locked-device wake. Such an open
    /// falls through to an in-memory queue: prefs are non-persisted for that
    /// session (bundled-default source priorities) but the app runs, and the
    /// next disk open sees the untouched file.
    private static func openUserPrefs(at url: URL, configuration: Configuration) -> DatabaseQueue {
        var memoryConfiguration = configuration
        memoryConfiguration.journalMode = .default
        do {
            return try DatabaseQueue(path: url.path, configuration: configuration)
        } catch let error as DatabaseError where error.indicatesCorruption {
            Logger.substanceStore.error("user-prefs DB corrupt at \(url.path, privacy: .public) (\(error.description, privacy: .public)); recreating from bundled defaults")
            let fm = FileManager.default
            let siblings = [url, URL(fileURLWithPath: url.path + "-wal"), URL(fileURLWithPath: url.path + "-shm")]
            for sibling in siblings where fm.fileExists(atPath: sibling.path) {
                try? fm.removeItem(at: sibling)
            }
            do {
                return try DatabaseQueue(path: url.path, configuration: configuration)
            } catch {
                Logger.substanceStore.error("user-prefs DB unrecreatable at \(url.path, privacy: .public) (\(error.localizedDescription, privacy: .public)); falling back to an in-memory prefs store")
                return openInMemoryPrefs(configuration: memoryConfiguration, after: error)
            }
        } catch {
            Logger.substanceStore.error("user-prefs DB unopenable at \(url.path, privacy: .public) (\(error.localizedDescription, privacy: .public)); keeping the file and using an in-memory prefs store this session")
            return openInMemoryPrefs(configuration: memoryConfiguration, after: error)
        }
    }

    private static func openInMemoryPrefs(configuration: Configuration, after error: any Error) -> DatabaseQueue {
        if let memory = try? DatabaseQueue(named: nil, configuration: configuration) {
            return memory
        }
        fatalError("Failed to open even an in-memory user-prefs DB: \(error)")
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
    ///     prefills `allCache`, and the one that loads the brand products.
    ///     Defaults to `true` (production behavior); tests pass `false` so
    ///     short-lived instances don't pay a ~600 ms batch resolve they never
    ///     read, and read their brand products on first use.
    /// Whether `init` fired the off-main batch prefill — the production
    /// configuration. Gates the cold-`all` tripwire below: a store built
    /// without the prewarm (tests) reaches the cold arm by design.
    private let prewarmsAllCache: Bool

    init(substancesDBURL: URL, userPrefsDBURL: URL, prewarmsAllCache: Bool = true) {
        self.prewarmsAllCache = prewarmsAllCache
        // The substances DB is opened read-only and immutable, which makes it
        // lock-free: see `immutableSQLiteURI(for:)`.
        var bundleConfig = Configuration()
        bundleConfig.readonly = true
        bundleConfig.label = "piru-substances"
        #if DEBUG && !os(Android)
            PerfProbe.install(on: &bundleConfig)
        #endif
        // A database at any other URL (a test fixture) that fails to open falls
        // back to the bundled resource. A bundled-DB failure stays fatal (see
        // ``bundledSubstancesDBURL``).
        let openedSubstancesURL: URL
        do {
            self.substancesDB = try DatabaseQueue(path: Self.immutableSQLiteURI(for: substancesDBURL), configuration: bundleConfig)
            openedSubstancesURL = substancesDBURL
        } catch {
            let bundleURL = Self.bundledSubstancesDBURL()
            guard substancesDBURL != bundleURL else {
                fatalError("Failed to open bundled substances DB at \(substancesDBURL.path): \(error)")
            }
            Logger.substanceStore.error("Substances DB unopenable at \(substancesDBURL.path, privacy: .public) (\(error.localizedDescription, privacy: .public)); falling back to bundled DB")
            do {
                self.substancesDB = try DatabaseQueue(path: Self.immutableSQLiteURI(for: bundleURL), configuration: bundleConfig)
            } catch {
                fatalError("Failed to open bundled substances DB at \(bundleURL.path): \(error)")
            }
            openedSubstancesURL = bundleURL
        }

        // Second read-only connection for off-main batch reads (see the property
        // doc). Same file, same read-only config; a distinct `label` so it's
        // identifiable in Instruments / GRDB logs. Opens the file we just
        // verified openable above.
        var batchConfig = bundleConfig
        batchConfig.label = "piru-substances-batch"
        #if DEBUG && !os(Android)
            PerfProbe.install(on: &batchConfig)
        #endif
        do {
            self.substancesBatchDB = try DatabaseQueue(path: Self.immutableSQLiteURI(for: openedSubstancesURL), configuration: batchConfig)
        } catch {
            fatalError("Failed to open substances batch DB at \(openedSubstancesURL.path): \(error)")
        }

        var prefsConfig = Configuration()
        prefsConfig.label = "piru-user-prefs"
        #if DEBUG && !os(Android)
            PerfProbe.install(on: &prefsConfig)
        #endif
        prefsConfig.journalMode = .wal
        prefsConfig.observesSuspensionNotifications = true
        self.userPrefsDB = Self.openUserPrefs(at: userPrefsDBURL, configuration: prefsConfig)

        seedUserPrefsIfNeeded()
        DatabaseSuspension.adoptCurrentState()
        reloadSourceOrder()
        buildIndexes()
        // A store that prewarms loads the brand products off the main actor
        // (below) through a connection of their own: on the foreground one a
        // main-actor read would wait behind the load, and on the batch one the
        // load would wait behind the prewarm.
        var brandDB = substancesDB
        if prewarmsAllCache {
            var brandConfig = bundleConfig
            brandConfig.label = "piru-substances-brands"
            #if DEBUG && !os(Android)
                PerfProbe.install(on: &brandConfig)
            #endif
            if let dedicated = try? DatabaseQueue(path: Self.immutableSQLiteURI(for: openedSubstancesURL), configuration: brandConfig) {
                brandDB = dedicated
            }
        }
        let brandProducts = BrandProductIndex(db: brandDB, formTitles: Set(formTitleIndex.values.map { $0.lowercased() }))
        brandProductIndex = brandProducts
        Logger.substanceStore.info("SubstanceStore opened: \(self.allNames.count) substances, \(self.enabledSourceOrder.count) enabled sources")
        // Eager-prefill the `all` cache *off the main thread*: a synchronous
        // resolve of the whole catalog on the main actor costs ~660 ms,
        // which the first Library-tab tap — and, more visibly, the first
        // quick-log open — would otherwise pay. The batch loader is a
        // `nonisolated static` that does its SQL + struct building on this
        // background task; we only hop back to main to publish the finished
        // array into the cache.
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
            prewarmTask = Task.detached(priority: .userInitiated) {
                let resolved = SubstanceReadModel.loadAllSubstancesBatch(db: prewarmDB, order: prewarmOrder)
                await MainActor.run { [weak self] in
                    // Drop the prefill if the user reordered/toggled sources while
                    // it ran — `reloadSourceOrder()` nils `allCache`, so the nil
                    // check alone would publish a batch resolved with stale order.
                    guard let self, self.allCache == nil, self.enabledSourceOrder == prewarmOrder else { return }
                    self.allCache = resolved
                    self.batchByName = nil
                    self.batchByID = nil
                }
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

    // MARK: - User prefs schema + seed

    private func seedUserPrefsIfNeeded() {
        do {
            try userPrefsDB.write { db in
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS source_preferences (
                        source_slug TEXT PRIMARY KEY,
                        priority    INTEGER NOT NULL,
                        enabled     INTEGER NOT NULL DEFAULT 1
                    );
                    CREATE TABLE IF NOT EXISTS field_overrides (
                        id              INTEGER PRIMARY KEY,
                        substance_name  TEXT NOT NULL,
                        field_path      TEXT NOT NULL,
                        override_value  TEXT NOT NULL,
                        note            TEXT,
                        created_at      TEXT NOT NULL
                    );
                    CREATE INDEX IF NOT EXISTS idx_overrides_substance ON field_overrides(substance_name);
                """)
            }

            // Seed source_preferences from bundled defaults if empty.
            let needsSeed = try userPrefsDB.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM source_preferences") ?? 0
            } == 0

            if needsSeed {
                let defaults = try substancesDB.read { db in
                    try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources ORDER BY default_priority")
                }
                try userPrefsDB.write { db in
                    for row in defaults {
                        try db.execute(
                            sql: "INSERT INTO source_preferences(source_slug, priority, enabled) VALUES (?, ?, ?)",
                            arguments: [row["slug"] as String, row["default_priority"] as Int, row["default_enabled"] as Int],
                        )
                    }
                }
                Logger.substanceStore.info("Seeded source_preferences with \(defaults.count) defaults")
            }

            // Reconcile: a bundled-DB upgrade can introduce new sources (e.g.
            // pyrls/medtap/nps-datahub) or retire old ones. Insert any missing
            // slugs at their bundled default priority/enabled and remove slugs
            // no longer present in the bundled DB so retired rows do not linger.
            let bundledSources = try substancesDB.read { db in
                try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources ORDER BY default_priority")
            }
            let bundledSlugs = Set(bundledSources.map { $0["slug"] as String })
            try userPrefsDB.write { db in
                let known = try String.fetchAll(db, sql: "SELECT source_slug FROM source_preferences")
                let knownSet = Set(known)
                for row in bundledSources where !knownSet.contains(row["slug"] as String) {
                    try db.execute(
                        sql: "INSERT OR IGNORE INTO source_preferences(source_slug, priority, enabled) VALUES (?, ?, ?)",
                        arguments: [row["slug"] as String, row["default_priority"] as Int, row["default_enabled"] as Int],
                    )
                }
                for stale in known where !bundledSlugs.contains(stale) {
                    try db.execute(
                        sql: "DELETE FROM source_preferences WHERE source_slug = ?",
                        arguments: [stale],
                    )
                }
            }

            // One-time source-order migration. Source priority was never surfaced
            // prominently, so existing installs carry whatever order they first
            // seeded — often stale after the bundled defaults were reprioritized
            // (e.g. drug.community promoted above PsychonautWiki, which left
            // methamphetamine's dose resolving from the wrong source). Re-apply the
            // bundled default order + enabled once per migration version, so
            // everyone lands on the current recommendation without resetting by
            // hand. Bump `currentSourceOrderMigration` whenever the default order
            // changes and you want it re-applied to existing installs.
            if UserDefaults.standard.integer(forKey: Self.sourceOrderMigrationKey) < Self.currentSourceOrderMigration {
                try userPrefsDB.write { db in
                    for row in bundledSources {
                        try db.execute(
                            sql: "UPDATE source_preferences SET priority = ?, enabled = ? WHERE source_slug = ?",
                            arguments: [row["default_priority"] as Int, row["default_enabled"] as Int, row["slug"] as String],
                        )
                    }
                }
                UserDefaults.standard.set(Self.currentSourceOrderMigration, forKey: Self.sourceOrderMigrationKey)
                Logger.substanceStore.info("Applied source-order migration v\(Self.currentSourceOrderMigration)")
            }
        } catch {
            Logger.substanceStore.error("Failed to seed user prefs: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let sourceOrderMigrationKey = "piru.sourceOrderMigrationVersion"
    /// Bump this (and it re-applies bundled default source priority to every
    /// install on next launch) whenever the default `SOURCES` order changes.
    private static let currentSourceOrderMigration = 3

    // MARK: - Source priority

    private func reloadSourceOrder() {
        do {
            enabledSourceOrder = try userPrefsDB.read { db in
                try String.fetchAll(db, sql: "SELECT source_slug FROM source_preferences WHERE enabled = 1 ORDER BY priority ASC")
            }
        } catch {
            Logger.substanceStore.error("Failed to read source priority: \(error.localizedDescription, privacy: .public)")
            enabledSourceOrder = []
        }
        resolvedCache.removeAll(keepingCapacity: true)
        allCache = nil
        batchByName = nil
        batchByID = nil
        substancesByCategoryCache.removeAll(keepingCapacity: true)
        nonEmptyCategoriesCache = nil
        categorySummaryCache = nil
        tagSummaryCache = nil
        benzoEquivalenceCache = nil
        opioidEquivalenceCache = nil
        zeroOrderKineticsCache = nil
        pkInteractionsByID.removeAll(keepingCapacity: true)
        pharmacologyParamsByName.removeAll(keepingCapacity: true)
        InteractionChecker.invalidateClassCache()
    }

    /// Re-resolve everything cached in the previous app language. The new batch
    /// is built off the main actor first and swapped in with the caches
    /// cleared, so no reader between the two finds the catalog cold.
    func reloadForLanguageChange() async {
        let db = substancesBatchDB
        let order = enabledSourceOrder
        let resolved = await Task.detached(priority: .userInitiated) {
            SubstanceReadModel.loadAllSubstancesBatch(db: db, order: order)
        }.value
        reloadSourceOrder()
        guard enabledSourceOrder == order else { return }
        allCache = resolved
    }

    /// Set the user's source priority order (highest priority first). Cleared
    /// `resolvedCache` so the next lookup re-resolves with the new order.
    func setSourcePriority(orderedSlugs: [String]) {
        do {
            try userPrefsDB.write { db in
                for (idx, slug) in orderedSlugs.enumerated() {
                    try db.execute(
                        sql: "UPDATE source_preferences SET priority = ? WHERE source_slug = ?",
                        arguments: [idx + 1, slug],
                    )
                }
            }
            reloadSourceOrder()
        } catch {
            Logger.substanceStore.error("Failed to update source priority: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The sources shown in the user-facing priority screen — the ones that
    /// actually compete for the fields on a substance card (dose, duration,
    /// effects, category, mechanism). Identifier-only and niche sources (PubChem,
    /// Wikidata, NPS Data Hub, PDSP, DEA, pyrls, MedTAP, FreeOD Wiki — the last
    /// floats up on its own in Chinese) still resolve at their bundled priority
    /// but aren't user-reorderable: they rarely or never win a displayed field,
    /// so surfacing them only adds noise.
    nonisolated static let reorderableSourceSlugs: Set<String> = [
        "piru-curated", "peer-review-primary", "dosewiki", "drug.community",
        "psychonautwiki", "dailymed",
    ]

    /// ``sourceStates()`` limited to the reorderable primary sources, in the
    /// user's current priority order.
    func primarySourceStates() -> [SourceState] {
        sourceStates().filter { Self.reorderableSourceSlugs.contains($0.slug) }
    }

    /// Reorder just the primary sources; every other (hidden) source keeps its
    /// current relative order, slotted beneath the primaries. Keeps the priority
    /// space consistent without exposing the niche sources.
    func setPrimarySourcePriority(orderedPrimarySlugs: [String]) {
        let primary = Set(orderedPrimarySlugs)
        let others = sourceStates().map(\.slug).filter { !primary.contains($0) }
        setSourcePriority(orderedSlugs: orderedPrimarySlugs + others)
    }

    /// Reset every source to its bundled default priority + enabled state — the
    /// recommended order. Fixes prefs that went stale after a default changed
    /// (a source promoted in the defaults while an install kept its earlier rank).
    func resetSourcePriorityToDefaults() {
        do {
            let defaults = try substancesDB.read { db in
                try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources")
            }
            try userPrefsDB.write { db in
                for row in defaults {
                    try db.execute(
                        sql: "UPDATE source_preferences SET priority = ?, enabled = ? WHERE source_slug = ?",
                        arguments: [row["default_priority"] as Int, row["default_enabled"] as Int, row["slug"] as String],
                    )
                }
            }
            reloadSourceOrder()
        } catch {
            Logger.substanceStore.error("Failed to reset source priority: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// One row of the user's source-priority table.
    nonisolated struct SourcePreference: Hashable, Sendable {
        let slug: String
        let priority: Int
        let enabled: Bool
    }

    /// The user's source-priority table as stored, for a backup.
    func sourcePreferences() -> [SourcePreference] {
        do {
            return try userPrefsDB.read { db in
                try Row.fetchAll(db, sql: "SELECT source_slug, priority, enabled FROM source_preferences ORDER BY priority ASC")
                    .map { SourcePreference(slug: $0["source_slug"], priority: $0["priority"], enabled: ($0["enabled"] as Int) == 1) }
            }
        } catch {
            Logger.substanceStore.error("Failed to read source preferences: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Whether every source still sits at its bundled default priority and
    /// enabled state — the user has never reordered or toggled one.
    func sourcePreferencesAreDefault() -> Bool {
        do {
            let defaults = try substancesDB.read { db in
                try Row.fetchAll(db, sql: "SELECT slug, default_priority, default_enabled FROM sources")
            }
            let current = Dictionary(sourcePreferences().map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
            return defaults.allSatisfy { row in
                guard let pref = current[row["slug"] as String] else { return true }
                return pref.priority == row["default_priority"] as Int && pref.enabled == ((row["default_enabled"] as Int) == 1)
            }
        } catch {
            Logger.substanceStore.error("Failed to compare source preferences: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Writes a backed-up source-priority table over this one. Slugs this
    /// build's bundle does not know are skipped; sources the backup lacks
    /// keep their current rank. A table that changes nothing leaves the
    /// resolved caches warm.
    func restoreSourcePreferences(_ preferences: [SourcePreference]) {
        let current = Set(sourcePreferences())
        let known = Set(current.map(\.slug))
        guard preferences.contains(where: { known.contains($0.slug) && !current.contains($0) }) else { return }
        do {
            try userPrefsDB.write { db in
                for pref in preferences {
                    try db.execute(
                        sql: "UPDATE source_preferences SET priority = ?, enabled = ? WHERE source_slug = ?",
                        arguments: [pref.priority, pref.enabled ? 1 : 0, pref.slug],
                    )
                }
            }
            reloadSourceOrder()
        } catch {
            Logger.substanceStore.error("Failed to restore source preferences: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Enable or disable a specific source. Disabled sources never appear in
    /// resolved values; advanced search can still surface them with an
    /// `includeDisabled: true` flag.
    func setSource(_ slug: String, enabled: Bool) {
        do {
            try userPrefsDB.write { db in
                try db.execute(
                    sql: "UPDATE source_preferences SET enabled = ? WHERE source_slug = ?",
                    arguments: [enabled ? 1 : 0, slug],
                )
            }
            reloadSourceOrder()
        } catch {
            Logger.substanceStore.error("Failed to toggle source enabled state: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// All known sources (from the bundled DB) annotated with the user's
    /// current priority + enabled state. Settings UI uses this to render the
    /// reorderable list.
    struct SourceState: Identifiable, Hashable {
        let slug: String
        let displayName: String
        let description: String?
        let priority: Int
        let enabled: Bool
        var id: String {
            slug
        }
    }

    func sourceStates() -> [SourceState] {
        do {
            return try substancesDB.read { db -> [SourceState] in
                let rows = try Row.fetchAll(db, sql: "SELECT slug, display_name, description FROM sources")
                let prefs = try userPrefsDB.read { p in
                    try Row.fetchAll(p, sql: "SELECT source_slug, priority, enabled FROM source_preferences")
                }
                let prefBySlug = Dictionary(uniqueKeysWithValues: prefs.map { ($0["source_slug"] as String, ($0["priority"] as Int, ($0["enabled"] as Int) == 1)) })
                return rows.map { row in
                    let slug: String = row["slug"]
                    let (priority, enabled) = prefBySlug[slug] ?? (Int.max, true)
                    let name = AppSources.slugToName[slug] ?? (row["display_name"] as String)
                    return SourceState(slug: slug, displayName: name, description: row["description"], priority: priority, enabled: enabled)
                }.sorted { $0.priority < $1.priority }
            }
        } catch {
            Logger.substanceStore.error("Failed to read source states: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    // MARK: - Indexes

    private func buildIndexes() {
        do {
            let (names, aliases, aliasDisplay, aliasFacets, displayNames, uids, formTitles, defaultStereos, stubs):
                ([(String, Int64, String)], [(String, Int64)], [(String, String)], [(String, String?, String?, String?)], [(String, String)], [(Int64, String)], [(FormKey, String)], [(Int64, String)], Set<Int64>) = try substancesDB.read { db in
                    let nameRows = try Row.fetchAll(db, sql: "SELECT id, canonical_name, substance_uid, is_stub FROM substances ORDER BY canonical_name COLLATE NOCASE")
                    let names = nameRows.map { ($0["canonical_name"] as String, $0["id"] as Int64, ($0["canonical_name"] as String).lowercased()) }
                    // Rows the build flagged as carrying no dose data at all. Kept
                    // so their identifiers/aliases stay reachable, but demoted in
                    // name resolution (see `substanceID(forNameOrAlias:)`).
                    let stubs = Set(nameRows.compactMap { row -> Int64? in
                        (row["is_stub"] as Int64? ?? 0) != 0 ? row["id"] as Int64 : nil
                    })
                    let uids = nameRows.compactMap { row -> (Int64, String)? in
                        guard let uid = row["substance_uid"] as String? else { return nil }
                        return (row["id"] as Int64, uid)
                    }
                    // Only the rows whose substance a key resolves to: a contested key's other
                    // claimants keep their rows for display and search, never for resolution.
                    let aliasRows = try Row.fetchAll(db, sql: "SELECT substance_id, alias, alias_normalized, isomer, release_form, salt_form FROM aliases WHERE owns_key = 1")
                    // Localized titles (Ketamina, 氯胺酮) are searchable in every app language, so
                    // they join the search keys — after the aliases, so first-wins leaves every
                    // existing alias with its owner. They are kept out of the `aliases` table,
                    // which is what the header lists under the title. A DB built before
                    // `localized_names` existed fails this query and adds nothing.
                    let localizedRows = (try? Row.fetchAll(db, sql: "SELECT substance_id, name, name_normalized FROM localized_names")) ?? []
                    let japaneseNames = names.compactMap { row -> (key: String, name: String, id: Int64)? in
                        guard let japanese = JapaneseSubstanceNames.names[row.2] else { return nil }
                        return (Self.searchKey(japanese), japanese, row.1)
                    }
                    let japaneseKeys: [(String, Int64)] = japaneseNames.map { ($0.key, $0.id) }
                    let japaneseDisplay: [(String, String)] = japaneseNames.map { ($0.key, $0.name) }
                    let aliases = aliasRows.map { ($0["alias_normalized"] as String, $0["substance_id"] as Int64) }
                        + localizedRows.map { ($0["name_normalized"] as String, $0["substance_id"] as Int64) }
                        + japaneseKeys
                    let aliasDisplay = aliasRows.map { ($0["alias_normalized"] as String, $0["alias"] as String) }
                        + localizedRows.map { ($0["name_normalized"] as String, $0["name"] as String) }
                        + japaneseDisplay
                    // Only the facet-bearing rows — the vast majority of aliases name
                    // the plain/unspecified form and would just bloat both indexes.
                    let aliasFacets = aliasRows.compactMap { row -> (String, String?, String?, String?)? in
                        let iso = row["isomer"] as String?
                        let release = row["release_form"] as String?
                        let salt = row["salt_form"] as String?
                        guard iso != nil || release != nil || salt != nil else { return nil }
                        return (row["alias_normalized"] as String, iso, release, salt)
                    }
                    let sourceRows = try Row.fetchAll(db, sql: "SELECT slug, display_name FROM sources")
                    let displayNames = sourceRows.map { ($0["slug"] as String, $0["display_name"] as String) }
                    let formRows = try Row.fetchAll(db, sql: "SELECT substance_id, stereo, release, display_name, is_default FROM substance_forms WHERE salt = '0'")
                    let defaultStereos = formRows.compactMap { row -> (Int64, String)? in
                        (row["is_default"] as Int) == 1 ? (row["substance_id"] as Int64, row["stereo"] as String) : nil
                    }
                    let formTitles = formRows.map { row in
                        (
                            FormKey(
                                substanceID: row["substance_id"] as Int64,
                                stereo: row["stereo"] as String,
                                release: row["release"] as String,
                            ),
                            row["display_name"] as String,
                        )
                    }
                    return (names, aliases, aliasDisplay, aliasFacets, displayNames, uids, formTitles, defaultStereos, stubs)
                }
            self.stubIDs = stubs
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
            self.allNames = names.map(\.0)
            // `uniquingKeysWith` (not `uniqueKeysWithValues:`) so a duplicate
            // lowercased canonical name (`MDMA`/`mdma` from an imported DB, or an
            // unmerged custom) collapses to the first row instead of *trapping* at
            // launch — a trap here is an uncatchable cold-start crash.
            self.nameIndex = Dictionary(names.map { ($0.2, $0.1) }, uniquingKeysWith: { first, _ in first })
            if self.nameIndex.count != names.count {
                Logger.substanceStore.warning("buildIndexes: collapsed \(names.count - self.nameIndex.count) duplicate lowercased canonical name(s) in nameIndex")
            }
            var ax: [String: Int64] = [:]
            for (alias, sid) in aliases where ax[alias] == nil {
                ax[alias] = sid
            }
            self.aliasIndex = ax
            // First-wins, matching `aliasIndex`: two aliases normalizing to the same
            // key ("Biphentin"/"biphentin") resolve to one substance, so they must
            // resolve to one display form too.
            var adx: [String: String] = [:]
            for (normalized, display) in aliasDisplay where adx[normalized] == nil {
                adx[normalized] = display
            }
            self.aliasDisplayIndex = adx
            // First-wins per facet; every row read here belongs to the key's one owner.
            var aix: [String: String] = [:]
            var arx: [String: String] = [:]
            var asx: [String: String] = [:]
            for (alias, iso, release, salt) in aliasFacets {
                if let iso, aix[alias] == nil { aix[alias] = iso }
                if let release, arx[alias] == nil { arx[alias] = release }
                if let salt, asx[alias] == nil { asx[alias] = salt }
            }
            self.aliasIsomerIndex = aix
            self.aliasReleaseFormIndex = arx
            self.aliasSaltFormIndex = asx
            // `substance_forms`' PK already makes these unique; uniquing defensively
            // rather than trapping at launch, matching `nameIndex` above.
            self.formTitleIndex = Dictionary(formTitles, uniquingKeysWith: { first, _ in first })
            self.defaultStereoIndex = Dictionary(defaultStereos, uniquingKeysWith: { first, _ in first })
            // PSID FAMILY → its member row ids. One-to-many for co-familied-but-
            // unfolded rows (Etiracetam/Levetiracetam), else one row per uid.
            var ux: [String: [Int64]] = [:]
            var idux: [Int64: String] = [:]
            for (sid, uid) in uids {
                ux[uid, default: []].append(sid)
                idux[sid] = uid
            }
            self.uidIndex = ux
            self.idToUIDIndex = idux
            self.sourceDisplayNames = Dictionary(displayNames, uniquingKeysWith: { first, _ in first })
        } catch {
            Logger.substanceStore.error("Failed to build indexes: \(error.localizedDescription, privacy: .public)")
        }

        // Per-product tablet/capsule strengths (`product_strengths`), read
        // separately: it's a small table used only when the pill editor opens, and
        // its own do/catch means an older bundled DB that predates the table
        // degrades to "no pill chips" instead of failing the whole index build.
        do {
            let rows = try substancesDB.read { db in
                try Row.fetchAll(db, sql: "SELECT product_normalized, form, strengths_mg FROM product_strengths")
            }
            var index: [String: ProductStrengths] = [:]
            for row in rows {
                let strengths = (row["strengths_mg"] as String)
                    .split(separator: ",")
                    .compactMap { Double($0) }
                guard !strengths.isEmpty else { continue }
                index[row["product_normalized"] as String] = ProductStrengths(
                    strengths: strengths, form: row["form"] as String,
                )
            }
            self.productStrengthIndex = index
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_strengths unavailable (\(error.localizedDescription, privacy: .public)) — pill chips disabled")
        }

        // Per-product duration envelopes (`product_durations`), read separately for
        // the same reason: an older bundled DB predating the table degrades to the
        // base curve / timestamp marker rather than failing the whole index build.
        do {
            let rows = try substancesDB.read { db in
                try Row.fetchAll(db, sql: """
                SELECT product_normalized, route,
                       onset_min, onset_max, comeup_min, comeup_max,
                       peak_min, peak_max, offset_min, offset_max,
                       afterglow_min, afterglow_max, total_min, total_max
                  FROM product_durations
                """)
            }
            func range(_ row: Row, _ phase: String) -> DurationRange? {
                guard let lo = row["\(phase)_min"] as Double?,
                      let hi = row["\(phase)_max"] as Double? else { return nil }
                return DurationRange(min: lo, max: hi)
            }
            var index: [String: DurationProfile] = [:]
            for row in rows {
                index[row["product_normalized"] as String] = DurationProfile(
                    onset: range(row, "onset"), comeup: range(row, "comeup"),
                    peak: range(row, "peak"), offset: range(row, "offset"),
                    afterglow: range(row, "afterglow"), total: range(row, "total"),
                )
            }
            self.productDurationIndex = index
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_durations unavailable (\(error.localizedDescription, privacy: .public)) — extended-release curves fall back")
        }

        // Per-product release inputs (`product_release`), read separately for the same
        // degrade-gracefully reason: an older bundled DB predating the table leaves
        // every product on its envelope-fitted absorption. `SELECT *` because a DB
        // built before `absorption_half_life_min` or `relative_bioavailability` lacks
        // that column, and the read below takes its absence as NULL rather than
        // losing every product's release.
        do {
            let rows = try substancesDB.read { db in
                try Row.fetchAll(db, sql: """
                SELECT *
                  FROM product_release
                 ORDER BY product_normalized, input_index
                """)
            }
            var inputs: [String: [ProductRelease.Input]] = [:]
            var bioavailability: [String: Double] = [:]
            for row in rows {
                let kind: ProductRelease.Input.Kind
                switch row["kind"] as String {
                case "zero_order":
                    guard let minutes = row["duration_min"] as Double?, minutes > 0 else { continue }
                    kind = .zeroOrder(minutes: minutes)
                default:
                    if let minutes = row["absorption_half_life_min"] as Double?, minutes > 0 {
                        kind = .firstOrderHalfLife(minutes: minutes)
                    } else {
                        kind = .firstOrder(timeToPeakMinutes: row["tmax_min"] as Double?)
                    }
                }
                let product = row["product_normalized"] as String
                inputs[product, default: []].append(ProductRelease.Input(
                    fraction: row["fraction"] as Double,
                    lagMinutes: row["lag_min"] as Double? ?? 0,
                    kind: kind,
                ))
                if let value = row["relative_bioavailability"] as Double?, value > 0 {
                    bioavailability[product] = value
                }
            }
            self.productReleaseIndex = Dictionary(uniqueKeysWithValues: inputs.map { product, inputs in
                (product, ProductRelease(inputs: inputs, relativeBioavailability: bioavailability[product] ?? 1))
            })
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_release unavailable (\(error.localizedDescription, privacy: .public)) — extended-release body load uses the envelope fit")
        }

        // Per-product effect courses (`product_effect_course`), read separately for the
        // same reason: an older bundled DB predating the table leaves every product's
        // effect curve on its duration envelope.
        do {
            self.productEffectCourseIndex = try substancesDB.read { db in try SubstanceStore.loadEffectCourses(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: product_effect_course unavailable (\(error.localizedDescription, privacy: .public)) — extended-release effect curves use the envelope")
        }

        // Depot PK parameters for injectable hormone esters (`ester_pk`), read
        // separately for the same degrade-gracefully reason: a bundled DB predating
        // the table leaves the Injection Levels tool with no esters to offer rather
        // than failing the whole index build.
        do {
            let rows = try substancesDB.read { db in
                try Row.fetchAll(db, sql: """
                SELECT ester_id, analyte, parent, parent_uid, ester_label,
                       modelable, d, k1, k2, k3, confidence, provenance, routes, caution
                  FROM ester_pk
                """)
            }
            var index: [String: EsterPKRecord] = [:]
            for row in rows {
                let routes = ((try? JSONDecoder().decode(
                    [String].self,
                    from: Data((row["routes"] as String).utf8),
                )) ?? ["IM"])
                // A catalog-only ester (modelable=0) carries NULL rates — loggable,
                // but the tool draws no curve for it.
                let params: PKModel.DepotParameters? = if (row["modelable"] as Int) != 0,
                                                          let d = row["d"] as Double?, let k1 = row["k1"] as Double?,
                                                          let k2 = row["k2"] as Double?, let k3 = row["k3"] as Double? {
                    PKModel.DepotParameters(d: d, k1: k1, k2: k2, k3: k3)
                } else {
                    nil
                }
                index[row["ester_id"] as String] = EsterPKRecord(
                    esterID: row["ester_id"] as String,
                    analyte: row["analyte"] as String,
                    parent: row["parent"] as String,
                    parentUID: row["parent_uid"] as String?,
                    label: row["ester_label"] as String,
                    parameters: params,
                    confidence: row["confidence"] as String,
                    provenance: row["provenance"] as String,
                    routes: routes,
                    caution: row["caution"] as String?,
                )
            }
            self.esterPKIndex = index
        } catch {
            Logger.substanceStore.warning("buildIndexes: ester_pk unavailable (\(error.localizedDescription, privacy: .public)) — Injection Levels tool has no ester data")
        }

        // Per-route cited Tmax values (`pk_routes.tmax_min`), read separately so an
        // older bundled DB degrades to `PKModel.defaultKa` without failing load.
        do {
            self.pkRouteTmaxIndex = try substancesDB.read { db in try SubstanceStore.loadPKRouteTmax(db) }
        } catch {
            Logger.substanceStore.warning("buildIndexes: pk_routes tmax unavailable (\(error.localizedDescription, privacy: .public))")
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
        AppSources.slugToName[slug] ?? sourceDisplayNames[slug] ?? slug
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
        let slug = try? substancesDB.read { db in
            try String.fetchOne(db, sql: "SELECT dosewiki_slug FROM substances WHERE id = ?", arguments: [id])
        }
        guard let slug, !slug.isEmpty else { return nil }
        return slug
    }

    // MARK: - PSID resolution (see SubstanceStore+PSID.swift for the name→uid maps)

    /// The fully-resolved substances sharing the PSID FAMILY `uid`; empty when
    /// unknown. **Raw library rows** — bypass the custom overlay; app code resolves
    /// through ``SubstanceLibrary/substances(uid:)``.
    func substances(uid: String) -> [Substance] {
        substanceIDs(forUID: uid).compactMap { resolveSubstance(id: $0, canonicalName: nil) }
    }

    /// Test/diagnostic view over the FAMILY → ids index.
    var uidToID: [String: [Int64]] {
        uidIndex
    }

    /// All substances in the library. Lazily resolves on first access; the
    /// resolved array is *not* cached as a unit (resolvedCache caches per
    /// substance so partial fills still benefit from prior work).
    var all: [Substance] {
        // Register the observation dependency (on the reorder-able source order)
        // *before* the warm-cache early return — `allCache` is @ObservationIgnored,
        // so a body reading `all` would otherwise not re-render on a source reorder.
        let order = enabledSourceOrder
        if let cached = allCache { return cached }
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
        allCache = resolved
        batchByName = nil
        batchByID = nil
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
        allCache != nil
    }

    /// Await the off-main `allCache` prefill started in `init` (or, if the
    /// prewarm was disabled or already nilled, resolve it synchronously now).
    /// The journal calls this before deriving so its per-entry resolution lands
    /// on the batch cache (``timelineRow(_:)``) rather than ~50 cold heavy
    /// `resolveSubstance` reads on the main actor at launch.
    func ensureAllLoaded() async {
        if allCache != nil { return }
        if let prewarmTask {
            await prewarmTask.value
            if allCache != nil { return }
        }
        // Cold path — the prewarm was disabled, or it published under a source
        // order that's since changed (`reloadSourceOrder` nils `allCache`).
        // Resolve off-main on the batch connection and publish; never pay the
        // ~500 ms batch build synchronously on the main actor.
        let db = substancesBatchDB
        let order = enabledSourceOrder
        let resolved = await Task.detached(priority: .userInitiated) {
            SubstanceReadModel.loadAllSubstancesBatch(db: db, order: order)
        }.value
        guard allCache == nil, enabledSourceOrder == order else { return }
        allCache = resolved
        batchByName = nil
        batchByID = nil
    }

    /// The name/alias-keyed view over the batch cache, built lazily on first
    /// use and reused until `allCache` is invalidated.
    private func batchIndex() -> [String: Substance] {
        if let batchByName { return batchByName }
        let rows = all
        var index: [String: Substance] = [:]
        index.reserveCapacity(rows.count * 2)
        for row in rows {
            // Canonical name wins ties; aliases only fill gaps so a shared alias
            // never shadows a real substance's own row.
            index[row.name.lowercased()] = row
            let rowID = nameIndex[row.name.lowercased()]
            for alias in row.aliases {
                let key = alias.lowercased()
                // A key several substances claim belongs to the one `aliasIndex`
                // names, never to whichever claimant sorts first ("K" is Ketamine's,
                // though Clonazepam sorts ahead and also lists it).
                if let owner = aliasIndex[key], owner != rowID { continue }
                if index[key] == nil { index[key] = row }
            }
        }
        batchByName = index
        return index
    }

    /// Row id → lightweight `Substance`, built once from the batch cache and the
    /// `nameIndex` (canonical name → id). Lets ``search`` resolve ranked ids
    /// without SQL. Warms `all` via ``batchIndex()`` on first use.
    func batchByIDIndex() -> [Int64: Substance] {
        if let batchByID { return batchByID }
        let byName = batchIndex()
        var map: [Int64: Substance] = [:]
        map.reserveCapacity(nameIndex.count)
        for (key, id) in nameIndex where map[id] == nil {
            if let substance = byName[key] { map[id] = substance }
        }
        batchByID = map
        return map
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
        guard allCache != nil, nameIndex[name.lowercased()] != nil else { return nil }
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
        if let cached = categorySummaryCache { return cached }
        var counts: [SubstanceCategory: Int] = [:]
        for substance in all where substance.displayClass.surfacesInBrowse {
            counts[substance.category, default: 0] += 1
            for extra in substance.extraBrowseCategories where extra != substance.category {
                counts[extra, default: 0] += 1
            }
        }
        categorySummaryCache = counts
        return counts
    }

    /// Browse-surfacing substance count per metadata tag (`"common"`,
    /// `"research-chemical"`, …) — one bucketing sweep, so a tag card's count
    /// is a dict hit instead of an O(catalog) filter per body pass. Same
    /// warm-cache discipline as ``categorySummary()``.
    func tagSummary() -> [String: Int] {
        _ = enabledSourceOrder // observation dependency; see `categorySummary()`
        if let cached = tagSummaryCache { return cached }
        var counts: [String: Int] = [:]
        for substance in all where substance.displayClass.surfacesInBrowse {
            for tag in substance.tags {
                counts[tag, default: 0] += 1
            }
        }
        tagSummaryCache = counts
        return counts
    }

    /// Substances in a single category. Uses the per-substance category
    /// resolver, so a substance whose categories differ across sources lands
    /// in whichever category the highest-priority enabled source assigns.
    func substances(in category: SubstanceCategory) -> [Substance] {
        _ = enabledSourceOrder // observation dependency; see `categorySummary()`
        if let cached = substancesByCategoryCache[category] { return cached }
        // Non-recreational compounds (antibiotics, …) stay searchable for
        // medication tracking but are hidden from recreational category browse.
        // A substance lands here under its primary `category` OR any curated
        // `extraBrowseCategories` (intentional multi-class homes).
        let filtered = all.filter {
            ($0.category == category || $0.extraBrowseCategories.contains(category))
                && $0.displayClass.surfacesInBrowse
        }
        substancesByCategoryCache[category] = filtered
        return filtered
    }

    /// Every benzodiazepine carrying a cited diazepam-equivalence, name-sorted,
    /// for the equivalence converter tool. One batched window query picks the
    /// highest-priority enabled source per substance — the same resolution
    /// ``resolvedDiazepamEquivalent(db:substanceID:)`` does per detail, but
    /// without N+1-resolving every benzo's full record. Cached after first load.
    func benzoEquivalences() -> [BenzoEquivalence] {
        if let cached = benzoEquivalenceCache { return cached }
        let order = enabledSourceOrder
        guard !order.isEmpty else { return [] }
        let priorityCaseSQL = SubstanceReadModel.priorityCaseSQL(order)
        let enabledSourceListSQL = SubstanceReadModel.enabledSourceListSQL(order)
        let result: [BenzoEquivalence] = (try? substancesDB.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, s.display_name AS display_name,
                       d.dose_mg AS dose_mg, d.equivalent_diazepam_mg AS eq_mg,
                       d.display_text AS display_text, d.citation_id AS citation_id
                  FROM (
                    SELECT de.*, ROW_NUMBER() OVER (
                        PARTITION BY de.substance_id
                        ORDER BY \(priorityCaseSQL) ASC) AS rn
                      FROM diazepam_equivalents de
                      JOIN sources src ON src.id = de.source_id
                     WHERE src.slug IN (\(enabledSourceListSQL))
                  ) d
                  JOIN substances s ON s.id = d.substance_id
                 WHERE d.rn = 1
                 ORDER BY s.canonical_name COLLATE NOCASE
            """)
            return rows.map { row in
                BenzoEquivalence(
                    name: row["name"],
                    displayName: (row["display_name"] as String?) ?? row["name"],
                    equivalent: DiazepamEquivalent(
                        doseMg: row["dose_mg"],
                        equivalentDiazepamMg: row["eq_mg"],
                        displayText: row["display_text"],
                        isCited: (row["citation_id"] as Int64?) != nil,
                    ),
                )
            }
        }) ?? []
        benzoEquivalenceCache = result
        return result
    }

    /// Whether a substance carries one `substance_flags` flag, resolved by name or alias. Flags are
    /// model/logic gates rather than display vocabulary, which is why they are not projected onto
    /// ``Substance`` alongside `tags` — nothing renders one.
    func hasFlag(_ flag: String, forSubstanceName name: String) -> Bool {
        guard let id = substanceID(forNameOrAlias: name) else { return false }
        return SubstanceReadModel.hasFlag(flag, substanceID: id, db: substancesDB)
    }

    /// The lowercased canonical names carrying one `substance_flags` flag — the whole-table read for a
    /// gate that asks "which substances are in this set" rather than "does this one qualify".
    func namesWithFlag(_ flag: String) -> Set<String> {
        SubstanceReadModel.flaggedNames(flag, db: substancesDB)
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
        if let cached = opioidEquivalenceCache { return cached }
        let order = enabledSourceOrder
        guard !order.isEmpty else { return [] }
        let priorityCaseSQL = SubstanceReadModel.priorityCaseSQL(order)
        let enabledSourceListSQL = SubstanceReadModel.enabledSourceListSQL(order)
        let result: [OpioidEquivalence] = (try? substancesDB.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.canonical_name AS name, s.display_name AS display_name,
                       o.mme_per_mg AS mme_per_mg, o.convertibility AS convertibility
                  FROM (
                    SELECT om.*, ROW_NUMBER() OVER (
                        PARTITION BY om.substance_id
                        ORDER BY \(priorityCaseSQL) ASC) AS rn
                      FROM opioid_mme om
                      JOIN sources src ON src.id = om.source_id
                     WHERE src.slug IN (\(enabledSourceListSQL))
                  ) o
                  JOIN substances s ON s.id = o.substance_id
                 WHERE o.rn = 1
                 ORDER BY o.rank ASC
            """)
            return rows.compactMap { row -> OpioidEquivalence? in
                guard let raw: String = row["convertibility"],
                      let convertibility = OpioidEquivalence.Convertibility(rawValue: raw)
                else { return nil }
                let name: String = row["name"]
                return OpioidEquivalence(
                    // Lowercased so the identity the converter's picker persists is stable
                    // against a canonical-name recapitalization in the data.
                    name: name.lowercased(),
                    displayName: (row["display_name"] as String?) ?? name,
                    convertibility: convertibility,
                    // Read the factor only for a linear row, so a stray number on an
                    // un-convertible one can never reach the converter's arithmetic.
                    mmePerMg: convertibility == .linear ? row["mme_per_mg"] : nil,
                )
            }
        }) ?? []
        opioidEquivalenceCache = result
        return result
    }

    /// The curated metabolic-modulation rules — which drug or lifestyle context inhibits or induces
    /// which clearing enzyme. The substrate side is not stored: ``MetabolicModulation`` joins these
    /// against a substance's own `metabolism` rows, so one rule reaches every drug that enzyme clears.
    func enzymeModulators() -> [MetabolicModulation.Modulator] {
        if let cached = enzymeModulatorCache { return cached }
        let loaded = SubstanceReadModel.enzymeModulators(db: substancesDB)
        enzymeModulatorCache = loaded
        return loaded
    }

    /// Tag-derived enzyme interactions materialized by the pipeline: perpetrator→victim→interaction.
    /// Keyed by lowercased perpetrator name, then lowercased victim name for O(1) pair lookup.
    func tagEnzymeInteractions() -> [String: [String: TagEnzymeInteraction]] {
        if let cached = tagEnzymeInteractionCache { return cached }
        let loaded = SubstanceReadModel.tagEnzymeInteractions(db: substancesDB)
        tagEnzymeInteractionCache = loaded
        return loaded
    }

    /// The curated pair-generated active species (cocaethylene, ethylphenidate) with their precursor
    /// slots. Read once and held; ``CombinationMetabolite`` matches against them.
    func combinationMetabolites() -> [CombinationMetabolite.Definition] {
        if let cached = combinationMetaboliteCache { return cached }
        let loaded = SubstanceReadModel.combinationMetabolites(db: substancesDB)
        combinationMetaboliteCache = loaded
        return loaded
    }

    /// Whether a substance has at least one active metabolite in the `metabolism` table.
    func hasActiveMetabolite(_ canonicalName: String) -> Bool {
        if activeMetaboliteNamesCache == nil {
            let names: Set<String> = (try? substancesDB.read { db in
                let rows = try String.fetchAll(db, sql: """
                    SELECT DISTINCT lower(s.canonical_name)
                      FROM metabolism m
                      JOIN substances s ON s.id = m.substance_id
                     WHERE m.metabolite_active = 1
                """)
                return Set(rows)
            }) ?? []
            activeMetaboliteNamesCache = names
        }
        return activeMetaboliteNamesCache?.contains(canonicalName.lowercased()) == true
    }

    /// The substances whose clearing enzyme saturates across their dose range, keyed by lowercased
    /// canonical name and by every alias — the answer to "does this substance get the dose-scaled
    /// linear-decline curve, and with what parameters". Read once and held (see
    /// ``zeroOrderKineticsCache``).
    ///
    /// Each row is paired here with the substance's own resolved
    /// ``PharmacologyParameters/bioavailabilityFraction``: F is a `pk_routes` fact the resolver
    /// already picks a coherent row for, so the curve reads the same number the occupancy math does.
    func zeroOrderProfiles() -> [String: ZeroOrderProfile] {
        if let cached = zeroOrderKineticsCache { return cached }
        var out: [String: ZeroOrderProfile] = [:]
        for entry in SubstanceReadModel.zeroOrderKinetics(db: substancesDB, order: enabledSourceOrder) {
            let profile = ZeroOrderProfile(
                row: entry.row,
                bioavailability: pharmacologyParameters(forSubstanceName: entry.canonicalName)
                    .bioavailabilityFraction ?? 1,
            )
            for key in entry.lookupKeys {
                out[key] = profile
            }
        }
        zeroOrderKineticsCache = out
        return out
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
    func foodEffect(forSubstanceName name: String, product: String?) -> FoodEffect? {
        if foodEffectsCache == nil { foodEffectsCache = SubstanceReadModel.foodEffects(db: substancesDB) }
        let table = foodEffectsCache ?? .empty
        let nameKey = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let productKey = product.map(EffectSubstanceCatalog.profileKey)
        return productKey.flatMap { table.byProduct[$0] }
            ?? table.byProduct[EffectSubstanceCatalog.profileKey(nameKey)]
            ?? table.bySubstance[nameKey]
            ?? table.generic
    }

    /// The curated antidepressant subclass for a substance, from `substances.drug_class`.
    /// Read once and held (see ``drugClassCache``).
    func drugClass(forName name: String) -> CuratedDrugClass? {
        if drugClassCache == nil {
            let loaded = SubstanceReadModel.drugClasses(db: substancesDB)
            if !loaded.isEmpty { drugClassCache = loaded }
            return loaded[name.lowercased()]
        }
        return drugClassCache?[name.lowercased()]
    }

    /// The `class_reference_compounds` rungs of the benzodiazepine duration ladder, shortest-acting
    /// first. Read once and held (see ``benzoLadderReferenceCache``).
    func benzoLadderReferenceNames() -> [String] {
        if let cached = benzoLadderReferenceCache { return cached }
        let loaded = SubstanceReadModel.referenceCompounds(db: substancesDB, family: "benzodiazepine")
        if !loaded.isEmpty { benzoLadderReferenceCache = loaded }
        return loaded
    }

    /// `class_representatives` as substance id → the tolerance classes that substance stands in for.
    /// Read once and held (see ``classRepresentativeCache``).
    func classRepresentativeClasses() -> [Int64: Set<ReceptorClasses.ReceptorClass>] {
        if let cached = classRepresentativeCache { return cached }
        let loaded = SubstanceReadModel.classRepresentatives(db: substancesDB)
        classRepresentativeCache = loaded
        return loaded
    }

    /// `substance_interaction_classes` as lowercased name → the interaction classes that name carries,
    /// aliases included. Read once and held (see ``interactionClassCache``).
    ///
    /// An empty result is not held: every override the checker has comes from this one read, so
    /// memoizing a failed one would silently return every barbiturate and beta-blocker to the
    /// interaction-invisible `other` class for the rest of the process.
    func interactionClasses() -> [String: [DrugClass]] {
        if let cached = interactionClassCache { return cached }
        let loaded = reader.substanceInteractionClasses()
        if !loaded.isEmpty { interactionClassCache = loaded }
        return loaded
    }

    /// `category_interaction_classes` as category raw value → the interaction class it falls back to.
    /// Read once and held (see ``categoryInteractionClassCache``); an empty result is not held, for
    /// the same reason as ``interactionClasses()``.
    func categoryInteractionClasses() -> [String: DrugClass] {
        if let cached = categoryInteractionClassCache { return cached }
        let loaded = reader.categoryInteractionClasses()
        if !loaded.isEmpty { categoryInteractionClassCache = loaded }
        return loaded
    }

    /// `saturable_kinetics` in full, in curated display order — the substances whose dose does not map
    /// proportionally onto exposure. Read once and held (see ``saturableKineticsCache``).
    func saturableKinetics() -> [SaturableKineticsRow] {
        if let cached = saturableKineticsCache { return cached }
        let loaded = SubstanceReadModel.saturableKinetics(db: substancesDB)
        saturableKineticsCache = loaded
        return loaded
    }

    /// `bioavailability_by_dose` in full, keyed by lowercased canonical name and ascending by dose.
    /// Read once and held (see ``bioavailabilityByDoseCache``).
    func bioavailabilityByDose() -> [String: [BioavailabilityPoint]] {
        if let cached = bioavailabilityByDoseCache { return cached }
        let loaded = SubstanceReadModel.bioavailabilityByDose(db: substancesDB)
        bioavailabilityByDoseCache = loaded
        return loaded
    }

    /// The canonical names of every class representative, for the tolerance recompute's batch request:
    /// their pharmacology must be resolved alongside the logged substances so the missing-PK fallback
    /// has each representative's PK template in hand.
    func classRepresentativeNames() -> [String] {
        let ids = Set(classRepresentativeClasses().keys)
        guard !ids.isEmpty else { return [] }
        return (try? substancesDB.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT canonical_name FROM substances WHERE id IN (\(ids.map(String.init).joined(separator: ",")))",
            )
        }) ?? []
    }

    /// Categories that have at least one browsable substance after resolution.
    /// Derived from the ``categorySummary()`` histogram so it can never disagree
    /// with the cards' counts.
    var nonEmptyCategories: [SubstanceCategory] {
        _ = enabledSourceOrder // observation dependency; see `categorySummary()`
        if let cached = nonEmptyCategoriesCache { return cached }
        let summary = categorySummary()
        let result = SubstanceCategory.allCases.filter { (summary[$0] ?? 0) > 0 }
        nonEmptyCategoriesCache = result
        return result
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

    private let lock: OSAllocatedUnfairLock<State>

    init(db: DatabaseQueue, formTitles: Set<String>) {
        lock = OSAllocatedUnfairLock(initialState: .unread(db, formTitles: formTitles))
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
