import Foundation
import GRDB
import Observation
import os
import SwiftData

/// Single home for user *profile / physiology* state, persisted via SwiftData.
///
/// The disclosure tier, body weight, and the phenotype/context flags are user data, so they live in
/// one ``UserProfileRecord`` in the same SwiftData store as doses/colors/favorites: one store, one
/// backup and recovery path, typed fields, and lightweight migration. The extension-shared feature
/// flags stay in the app-group `UserDefaults` where widgets can read them.
///
/// Wraps the app's shared `ModelContainer` (set once at launch via ``configure(container:)``) and a
/// single ``UserProfileRecord`` row, created lazily on first write. On first launch it migrates the
/// disclosure tier out of the legacy GRDB `piru-user-prefs.sqlite`, so a user who set it there keeps
/// that choice.
@Observable @MainActor
final class UserProfileStore {
    static let shared = UserProfileStore()

    // MARK: - Body-weight constants (Foundation A)

    /// Population-default adult body weight (kg), used when no real value is known.
    /// Every number derived from it is flagged "estimated" until a real value exists.
    static let defaultWeightKg = 60.0

    /// Plausible manual-entry bounds (kg). Input outside this range is rejected as a typo.
    static let weightRangeKg = 20.0 ... 300.0

    /// Default usual wake time in minutes from midnight (07:00 / 7:00 AM).
    static let defaultWakeMinutes = 7 * 60

    /// Default usual bedtime in minutes from midnight (23:00 / 11:00 PM).
    static let defaultBedtimeMinutes = 23 * 60

    /// Provenance of the stored body weight — drives the "estimated" badge and Settings copy.
    enum WeightSource: String, Codable {
        case healthKit
        case manual
        /// No real value stored; ``effectiveWeightKg`` is the population default.
        case estimated
    }

    /// Provenance of the stored sleep schedule — controls whether Apple Health sleep history
    /// can update wake and bed times without overriding a user's manual schedule.
    enum SleepScheduleSource: String, Codable, Sendable {
        case healthKit
        case manual
        /// No custom schedule stored; ``effectiveWakeMinutes`` and ``effectiveBedtimeMinutes``
        /// fall back to the 07:00 / 23:00 population defaults.
        case estimated
    }

    // Persistence backing is deliberately `@ObservationIgnored`: a `ModelContext` / `@Model` stored as
    // an observation-tracked property of an `@Observable` type drags in SwiftData's SwiftUI observation
    // machinery, which traps (EXC_BREAKPOINT) when the graph is mutated outside a view update. View
    // observation is driven instead by the plain published value properties below; the record is just
    // the durable mirror.
    /// Retained so the context's coordinator stays alive for the store's lifetime. A `ModelContext`
    /// does not strongly own its container; dropping the container leaves an orphaned context that
    /// traps on the next mutation.
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var record: UserProfileRecord?

    /// `internal` (not `private`) so tests can build isolated instances against an in-memory
    /// container; production code uses ``shared``.
    init() {}

    // MARK: - Published state (the observed source of truth for views)

    /// The user's chosen disclosure tier (drives progressive-disclosure defaults in detail views).
    private(set) var disclosureTier: UserProfile = .curious

    /// The user's body weight in kg, or `nil` if never set (→ population default, estimated).
    private(set) var weightKg: Double?

    /// Provenance of ``weightKg`` (or `.estimated` when unset).
    private(set) var weightSource: WeightSource = .estimated

    /// Whether the per-dose "had grapefruit" toggle is shown in the dose logger (off by default).
    private(set) var grapefruitLoggingEnabled: Bool = false

    /// Whether the user carries an ALDH2 loss-of-function variant ("alcohol flush"). Self-reported,
    /// off by default; gates the acetaldehyde readout in the alcohol vertical.
    private(set) var aldh2Deficient: Bool = false

    /// How the Library, Search, and Quick Log frame the catalog (`.full` or `.medical`).
    private(set) var libraryMode: LibraryMode = .full

    /// Optional self-reported metabolizer phenotypes (readout highlights only;
    /// modeled curves remain unchanged).
    private(set) var cyp2d6Status: MetabolizerStatus?
    private(set) var cyp2c19Status: MetabolizerStatus?
    private(set) var cyp2c9Status: MetabolizerStatus?

    /// User's usual bedtime as minutes from midnight (`0...1439`), or `nil` for default (23:00).
    private(set) var bedtimeMinutes: Int?

    /// User's usual wake time as minutes from midnight (`0...1439`), or `nil` for default (07:00).
    private(set) var wakeMinutes: Int?

    /// Provenance of the stored sleep schedule (`.estimated` when using 07:00 / 23:00 defaults).
    private(set) var sleepScheduleSource: SleepScheduleSource = .estimated

    /// Effective bedtime in minutes from midnight (user choice, Health estimate, or 23:00 default).
    var effectiveBedtimeMinutes: Int {
        bedtimeMinutes ?? Self.defaultBedtimeMinutes
    }

    /// Effective bedtime in continuous 24h clock hours (e.g. `23.0` for 23:00).
    var effectiveBedtimeClockHour: Double {
        Double(effectiveBedtimeMinutes) / 60.0
    }

    /// Effective wake time in minutes from midnight (user choice, Health estimate, or 07:00 default).
    var effectiveWakeMinutes: Int {
        wakeMinutes ?? Self.defaultWakeMinutes
    }

    /// Effective wake time in continuous 24h clock hours (e.g. `7.0` for 07:00).
    var effectiveWakeClockHour: Double {
        Double(effectiveWakeMinutes) / 60.0
    }

    /// `true` when either wake time or bedtime differs from the unset default.
    var hasCustomSleepSchedule: Bool {
        bedtimeMinutes != nil || wakeMinutes != nil
    }

    /// `true` when no custom or Health-derived sleep schedule is stored.
    var isSleepScheduleEstimated: Bool {
        sleepScheduleSource == .estimated
    }

    /// Combined snapshot for pure pharmacogenetic row matching.
    var pharmacogeneticProfile: PharmacogeneticProfile {
        PharmacogeneticProfile(cyp2d6: cyp2d6Status, cyp2c19: cyp2c19Status, cyp2c9: cyp2c9Status)
    }

    // MARK: - Configuration

    /// Bind to the app's shared container. Call once at launch, before any view reads profile state.
    /// Idempotent. Loads the existing record (if any) and runs the one-time legacy-tier migration.
    func configure(container: ModelContainer, legacyPrefsDBURL: URL? = UserProfileStore.defaultLegacyPrefsDBURL) {
        self.container = container
        let ctx = container.mainContext
        context = ctx
        record = (try? ctx.fetch(FetchDescriptor<UserProfileRecord>()))?.first
        if record == nil, JournalResetGeneration.current() == 0 {
            migrateLegacyTier(into: ctx, from: legacyPrefsDBURL)
        }
        publishFromRecord()
    }

    func resetAfterDeletion() throws {
        record = nil
        publishFromRecord()
        for suffix in ["", "-wal", "-shm"] {
            let url = URL(fileURLWithPath: Self.defaultLegacyPrefsDBURL.path + suffix)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    /// Mirror the durable record into the published value properties that views observe.
    private func publishFromRecord() {
        guard let record else {
            disclosureTier = .curious
            weightKg = nil
            weightSource = .estimated
            grapefruitLoggingEnabled = false
            aldh2Deficient = false
            libraryMode = .full
            cyp2d6Status = nil
            cyp2c19Status = nil
            cyp2c9Status = nil
            bedtimeMinutes = nil
            wakeMinutes = nil
            sleepScheduleSource = .estimated
            if self === Self.shared { LocalBrandName.setActive(false) }
            return
        }
        disclosureTier = UserProfile(wire: record.disclosureTierRaw) ?? .curious
        weightKg = record.bodyWeightKg
        weightSource = WeightSource(rawValue: record.weightSourceRaw)
            ?? (record.bodyWeightKg == nil ? .estimated : .manual)
        grapefruitLoggingEnabled = record.grapefruitLoggingEnabled
        aldh2Deficient = record.aldh2Deficient
        libraryMode = LibraryMode(rawValue: record.libraryModeRaw) ?? .full
        cyp2d6Status = record.cyp2d6StatusRaw.flatMap(MetabolizerStatus.init(rawValue:))
        cyp2c19Status = record.cyp2c19StatusRaw.flatMap(MetabolizerStatus.init(rawValue:))
        cyp2c9Status = record.cyp2c9StatusRaw.flatMap(MetabolizerStatus.init(rawValue:))
        let parsedBed = record.bedtimeMinutes.flatMap { (0 ..< 1_440).contains($0) ? $0 : nil }
        let parsedWake = record.wakeMinutes.flatMap { (0 ..< 1_440).contains($0) ? $0 : nil }
        bedtimeMinutes = parsedBed
        wakeMinutes = parsedWake
        let parsedSource = SleepScheduleSource(rawValue: record.sleepScheduleSourceRaw)
        if parsedBed == nil, parsedWake == nil {
            sleepScheduleSource = .estimated
        } else if let parsedSource, parsedSource != .estimated {
            sleepScheduleSource = parsedSource
        } else {
            // Preserve user-configured bedtime from installs migrated before provenance existed.
            sleepScheduleSource = .manual
        }
        if self === Self.shared { LocalBrandName.setActive(libraryMode == .medical) }
    }

    private static var defaultLegacyPrefsDBURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        return docs.appendingPathComponent("piru-user-prefs.sqlite")
    }

    /// Persist the chosen catalog mode (`.full` or `.medical`).
    func setLibraryMode(_ mode: LibraryMode) {
        guard mode != libraryMode else { return }
        libraryMode = mode
        if self === Self.shared { LocalBrandName.setActive(mode == .medical) }
        ensureRecord().libraryModeRaw = mode.rawValue
        save()
    }

    // MARK: - Disclosure tier

    /// Persist a new disclosure tier. Immediate and `@Observable`, so detail views re-render with the
    /// new defaults.
    func setDisclosureTier(_ tier: UserProfile) {
        guard tier != disclosureTier else { return }
        disclosureTier = tier
        ensureRecord().disclosureTierRaw = tier.rawValue
        save()
    }

    // MARK: - Metabolic context flags (Stage 4c)

    /// Persist whether the per-dose grapefruit toggle is shown in the dose Logger.userProfileStore.
    func setGrapefruitLoggingEnabled(_ value: Bool) {
        guard value != grapefruitLoggingEnabled else { return }
        grapefruitLoggingEnabled = value
        ensureRecord().grapefruitLoggingEnabled = value
        save()
    }

    /// Persist the self-reported ALDH2 ("alcohol flush") phenotype flag.
    func setALDH2Deficient(_ value: Bool) {
        guard value != aldh2Deficient else { return }
        aldh2Deficient = value
        ensureRecord().aldh2Deficient = value
        save()
    }

    // MARK: - Pharmacogenetic metabolizer status

    func metabolizerStatus(for enzyme: PharmacogeneticEnzyme) -> MetabolizerStatus? {
        switch enzyme {
        case .cyp2d6: cyp2d6Status
        case .cyp2c19: cyp2c19Status
        case .cyp2c9: cyp2c9Status
        }
    }

    func setCYP2D6Status(_ status: MetabolizerStatus?) {
        guard status != cyp2d6Status else { return }
        cyp2d6Status = status
        ensureRecord().cyp2d6StatusRaw = status?.rawValue
        save()
    }

    func setCYP2C19Status(_ status: MetabolizerStatus?) {
        guard status != cyp2c19Status else { return }
        cyp2c19Status = status
        ensureRecord().cyp2c19StatusRaw = status?.rawValue
        save()
    }

    func setCYP2C9Status(_ status: MetabolizerStatus?) {
        guard status != cyp2c9Status else { return }
        cyp2c9Status = status
        ensureRecord().cyp2c9StatusRaw = status?.rawValue
        save()
    }

    func setMetabolizerStatus(_ status: MetabolizerStatus?, for enzyme: PharmacogeneticEnzyme) {
        switch enzyme {
        case .cyp2d6: setCYP2D6Status(status)
        case .cyp2c19: setCYP2C19Status(status)
        case .cyp2c9: setCYP2C9Status(status)
        }
    }

    // MARK: - Sleep schedule (unified wake time + usual bedtime)

    /// Persist usual bedtime in minutes from midnight (`0...1439`), or `nil` to clear it.
    /// Setting a non-nil bedtime records manual provenance so Apple Health sync will not overwrite it.
    func setBedtimeMinutes(_ minutes: Int?) {
        if let minutes, !(0 ..< 1_440).contains(minutes) { return }
        let nextSource: SleepScheduleSource = if minutes != nil {
            .manual
        } else if wakeMinutes != nil {
            sleepScheduleSource == .healthKit ? .healthKit : .manual
        } else {
            .estimated
        }
        guard minutes != bedtimeMinutes || nextSource != sleepScheduleSource else { return }
        bedtimeMinutes = minutes
        sleepScheduleSource = nextSource
        let r = ensureRecord()
        r.bedtimeMinutes = minutes
        r.sleepScheduleSourceRaw = nextSource.rawValue
        save()
    }

    /// Persist usual wake time in minutes from midnight (`0...1439`), or `nil` to clear it.
    /// Setting a non-nil wake time records manual provenance so Apple Health sync will not overwrite it.
    func setWakeMinutes(_ minutes: Int?) {
        if let minutes, !(0 ..< 1_440).contains(minutes) { return }
        let nextSource: SleepScheduleSource = if minutes != nil {
            .manual
        } else if bedtimeMinutes != nil {
            sleepScheduleSource == .healthKit ? .healthKit : .manual
        } else {
            .estimated
        }
        guard minutes != wakeMinutes || nextSource != sleepScheduleSource else { return }
        wakeMinutes = minutes
        sleepScheduleSource = nextSource
        let r = ensureRecord()
        r.wakeMinutes = minutes
        r.sleepScheduleSourceRaw = nextSource.rawValue
        save()
    }

    /// Record a habitual sleep schedule estimated from Apple Health sleep analysis.
    /// Ignored when the user has already set a manual schedule, or when values are unchanged.
    func setHealthKitSleepSchedule(wakeMinutes wake: Int, bedtimeMinutes bed: Int) {
        guard (0 ..< 1_440).contains(wake), (0 ..< 1_440).contains(bed) else { return }
        guard sleepScheduleSource != .manual else { return }
        if sleepScheduleSource == .healthKit, wakeMinutes == wake, bedtimeMinutes == bed { return }
        wakeMinutes = wake
        bedtimeMinutes = bed
        sleepScheduleSource = .healthKit
        let r = ensureRecord()
        r.wakeMinutes = wake
        r.bedtimeMinutes = bed
        r.sleepScheduleSourceRaw = SleepScheduleSource.healthKit.rawValue
        save()
    }

    /// Clear both wake time and bedtime, reverting to the 07:00 / 23:00 defaults (estimated).
    func clearSleepSchedule() {
        guard wakeMinutes != nil || bedtimeMinutes != nil || sleepScheduleSource != .estimated else { return }
        wakeMinutes = nil
        bedtimeMinutes = nil
        sleepScheduleSource = .estimated
        let r = ensureRecord()
        r.wakeMinutes = nil
        r.bedtimeMinutes = nil
        r.sleepScheduleSourceRaw = SleepScheduleSource.estimated.rawValue
        save()
    }

    // MARK: - Body weight

    /// Weight to use in calculations — the user's value, or the population default when unset.
    var effectiveWeightKg: Double {
        weightKg ?? Self.defaultWeightKg
    }

    /// `true` when no real weight is known, so downstream numbers should carry an "estimated" badge.
    var isWeightEstimated: Bool {
        weightKg == nil
    }

    /// Record a weight the user typed in. Non-finite or out-of-range values are ignored.
    func setManualWeight(_ kg: Double) {
        guard kg.isFinite, Self.weightRangeKg.contains(kg) else { return }
        persistWeight(kg, source: .manual)
    }

    /// Record a weight read from HealthKit. Non-finite or out-of-range values are ignored.
    func setHealthKitWeight(_ kg: Double) {
        guard kg.isFinite, Self.weightRangeKg.contains(kg) else { return }
        // An unchanged reading is not written: the launch-time sync would
        // otherwise save the main context every launch, and that save makes
        // every `@Query` in the app re-evaluate its results (~150 ms on the
        // main thread for the Journal's dose log alone).
        if weightSource == .healthKit, weightKg == kg { return }
        persistWeight(kg, source: .healthKit)
    }

    /// Clear the stored weight, reverting to the population default (estimated).
    func clearWeight() {
        weightKg = nil
        weightSource = .estimated
        let r = ensureRecord()
        r.bodyWeightKg = nil
        r.weightSourceRaw = WeightSource.estimated.rawValue
        save()
    }

    private func persistWeight(_ kg: Double, source: WeightSource) {
        weightKg = kg
        weightSource = source
        let r = ensureRecord()
        r.bodyWeightKg = kg
        r.weightSourceRaw = source.rawValue
        save()
    }

    // MARK: - Record lifecycle

    private func ensureRecord() -> UserProfileRecord {
        if let record { return record }
        let r = UserProfileRecord()
        if let context {
            context.insert(r)
        } else {
            // A setter ran before configure(container:). The published value still updates so the UI
            // is correct this session, but nothing would persist — fail loudly in debug rather than
            // dropping the write silently. In production configure() runs at launch before any view.
            Logger.userProfileStore.fault("UserProfileStore mutated before configure(container:); write will not persist")
            assertionFailure("UserProfileStore.configure(container:) must run before any mutation")
        }
        record = r
        return r
    }

    private func save() {
        do {
            try context?.save()
        } catch {
            Logger.userProfileStore.error("Failed to save user profile: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Legacy migration

    /// One-time copy of the disclosure tier from the legacy GRDB `piru-user-prefs.sqlite`
    /// `user_profile` table into a fresh SwiftData record. Runs only when no record exists yet and the
    /// legacy file/table is present, so existing users keep their chosen tier across the storage move.
    ///
    /// LEGACY — plan to remove. Bridges installs still carrying a GRDB-stored disclosure tier to the
    /// SwiftData store exactly once on first launch. Once ASC confirms all installs have launched a
    /// SwiftData-tier build, delete this method and stop reading the GRDB prefs DB (the
    /// `legacyPrefsDBURL` plumbing in ``configure(container:)`` goes with it). See the legacy-removal
    /// tracking note.
    private func migrateLegacyTier(into ctx: ModelContext, from legacyURL: URL?) {
        guard let legacyURL, FileManager.default.fileExists(atPath: legacyURL.path) else { return }
        do {
            var config = Configuration()
            config.readonly = true
            config.label = "piru-user-prefs-legacy"
            config.observesSuspensionNotifications = true
            let legacy = try DatabaseQueue(path: legacyURL.path, configuration: config)
            let raw = try legacy.read { db -> String? in
                let hasTable = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM sqlite_master WHERE type='table' AND name='user_profile'",
                ) != nil
                guard hasTable else { return nil }
                return try String.fetchOne(
                    db,
                    sql: "SELECT value FROM user_profile WHERE key = 'profile'",
                )
            }
            guard let raw, let tier = UserProfile(wire: raw) else { return }
            let migrated = UserProfileRecord(disclosureTierRaw: tier.rawValue)
            ctx.insert(migrated)
            record = migrated
            try ctx.save()
            Logger.userProfileStore.info("Migrated legacy disclosure tier '\(raw, privacy: .public)' into SwiftData")
        } catch {
            Logger.userProfileStore.error("Legacy disclosure-tier migration failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
