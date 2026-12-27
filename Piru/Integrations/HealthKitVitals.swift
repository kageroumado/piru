import Foundation
import HealthKit
import os

/// Reads heart rate, blood pressure, and workouts from HealthKit (read-only) for a session's
/// time window.
///
/// Mirrors ``HealthKitBodyMass`` and the same read-permission gotcha: iOS never reports whether an
/// app's *read* access to a type is granted (that would leak whether the data exists), so we never
/// trust a status — we just attempt the query. An empty result means "no access OR no data", which
/// callers treat as a soft, recoverable state and render as **nothing** on screen.
@MainActor
@Observable
final class HealthKitVitals {
    static let shared = HealthKitVitals()

    @ObservationIgnored private let store = HKHealthStore()

    private var heartRateType: HKQuantityType {
        HKQuantityType(.heartRate)
    }
    private var restingHeartRateType: HKQuantityType {
        HKQuantityType(.restingHeartRate)
    }
    private var systolicType: HKQuantityType {
        HKQuantityType(.bloodPressureSystolic)
    }
    private var diastolicType: HKQuantityType {
        HKQuantityType(.bloodPressureDiastolic)
    }
    private var bloodPressureType: HKCorrelationType {
        HKCorrelationType(.bloodPressure)
    }
    private var workoutType: HKSampleType {
        HKObjectType.workoutType()
    }
    private var sleepAnalysisType: HKCategoryType {
        HKCategoryType(.sleepAnalysis)
    }

    /// Outcome of syncing habitual sleep schedule from Apple Health sleep analysis.
    enum SleepSyncResult: Equatable {
        case updated(HabitualSleepSchedule)
        case noData
        case manualOverride
        case unavailable
    }

    /// Whether HealthKit exists on this device at all (false on iPad, etc.),
    /// and the open journal is the device owner's: the heart rate and blood
    /// pressure Health holds are the owner's, never another profile's.
    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable() && ProfileScope.isOwner
    }

    /// The `@AppStorage` key of the switch that puts Health heart data on sessions. Every view
    /// that asks whether Apple Health is on reads this key from ``settingsStore`` and passes the
    /// value to ``isOn(overlay:)``.
    static let overlayKey = "showSessionVitals"
    /// The app-group suite ``overlayKey`` lives in, shared with the widgets.
    static var settingsStore: UserDefaults? {
        UserDefaults(suiteName: AppIdentity.appGroup)
    }

    /// The one answer to "is Apple Health on": the user switched the overlay on, and this device
    /// can read Health for the open journal. The session offer, the profile list and every
    /// vitals read go through here, so no two screens disagree.
    func isOn(overlay: Bool) -> Bool {
        #if DEBUG
            // The screenshot tour's synthetic vitals stand in for a connected Health.
            if Self.usesFakeVitals { return true }
        #endif
        return overlay && isAvailable
    }

    #if DEBUG
        /// `-piruFakeVitals`: synthetic heart rate and blood pressure for on-simulator checks.
        static var usesFakeVitals: Bool {
            ProcessInfo.processInfo.arguments.contains("-piruFakeVitals")
        }
    #endif

    private init() {}

    /// The read set every request/status check uses. Blood pressure is requested
    /// via its two **component** quantity types (systolic + diastolic), never the
    /// correlation type: HealthKit aborts with "Authorization to read the
    /// following types is disallowed: HKCorrelationTypeIdentifierBloodPressure"
    /// if a correlation type is put in a read-authorization request. The
    /// permission sheet still groups the two components under one "Blood Pressure"
    /// row, and the correlation type is only used to build the query.
    /// Workouts are read for exactly one purpose: to know which heart-rate samples to set
    /// aside. A run raises heart rate past anything in the substance library, so without them
    /// a workout inside a dose's window reads as that dose's response.
    /// Sleep analysis is read for two purposes: estimating habitual wake/bedtime when the
    /// user has not entered a manual schedule, and providing observed post-session sleep onset
    /// for on-device ``PersonalPKUpdater`` calibration.
    private var readTypes: Set<HKObjectType> {
        [heartRateType, restingHeartRateType, systolicType, diastolicType, workoutType, sleepAnalysisType]
    }

    /// Request read access to the whole Health integration — body weight, heart
    /// rate, blood pressure, and workouts — in a **single** system prompt. This is
    /// the only authorization entry point: every opt-in surface (onboarding, the Apple
    /// Health settings screen, the session discovery banner) calls it, so the user
    /// only ever sees one combined Health sheet listing them all, never a
    /// weight-only or vitals-only prompt. Prompts only for still-undetermined types;
    /// a thrown error is a request failure (not a denial), so already-granted access
    /// keeps working. No-op when HealthKit is unavailable.
    func requestFullAccess() async {
        guard isAvailable else { return }
        let read = readTypes.union([HKQuantityType(.bodyMass)])
        let store = store
        // HealthKit validates the request *synchronously* and raises an ObjC
        // `NSException` (not a Swift error) when it's unhappy — a device-specific
        // failure mode a `try`/`catch` can't reach, so it would terminate the app.
        // Drive the completion-based API and
        // wrap the throwing synchronous call in the ObjC catcher; a raised
        // exception degrades to "access not granted" instead of a crash.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var thrown: NSError?
            let started = PiruCatchNSException({
                store.requestAuthorization(toShare: [], read: read) { _, error in
                    if let error {
                        Logger.healthKitVitals.error("Combined authorization request failed: \(error.localizedDescription, privacy: .public)")
                    }
                    continuation.resume()
                }
            }, &thrown)
            if !started {
                Logger.healthKitVitals.error("HealthKit authorization raised an exception: \(thrown?.localizedDescription ?? "unknown", privacy: .public)")
                continuation.resume()
            }
        }
    }

    /// Whether tapping "Connect" would actually surface a prompt — i.e. weight, heart
    /// rate, resting heart rate, or workouts is still undetermined. Once the user has
    /// answered them all, requesting only flashes an empty sheet that immediately
    /// dismisses, so callers hide the Connect affordance when this returns false.
    ///
    /// Workouts are in this set precisely so someone who granted the earlier types is
    /// offered Connect once more — there is genuinely something new to grant, and without
    /// it their workouts would stay undetermined and never be set aside.
    ///
    /// **Blood pressure is deliberately excluded from this check.** On iOS 26.5 its
    /// read status is stuck at `.shouldRequest` forever (FB22735935), which would
    /// keep Connect visible permanently even after everything grantable is granted;
    /// BP recovery is handled by the Settings ▸ Privacy ▸ Health guidance instead.
    func connectWouldPrompt() async -> Bool {
        guard isAvailable else { return false }
        let store = store
        let promptable: Set<HKObjectType> = [
            heartRateType, restingHeartRateType, workoutType, sleepAnalysisType, HKQuantityType(.bodyMass),
        ]
        // Same synchronous-`NSException` hazard as `requestFullAccess()` — this is
        // what crashed on merely opening Settings ▸ Apple Health. Treat a raised
        // exception as "nothing to prompt for" so the Connect affordance just hides.
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            var thrown: NSError?
            let started = PiruCatchNSException({
                store.getRequestStatusForAuthorization(toShare: [], read: promptable) { status, _ in
                    continuation.resume(returning: status == .shouldRequest)
                }
            }, &thrown)
            if !started {
                Logger.healthKitVitals.error("HealthKit status check raised an exception: \(thrown?.localizedDescription ?? "unknown", privacy: .public)")
                continuation.resume(returning: false)
            }
        }
    }

    /// All vitals for a session window. Returns ``SessionVitals/empty`` when nothing is readable;
    /// the four reads run concurrently.
    func vitals(from start: Date, to end: Date) async -> SessionVitals {
        guard isAvailable, end > start else { return .empty }
        async let hr = heartRateSamples(from: start, to: end)
        async let bp = bloodPressureReadings(from: start, to: end)
        async let resting = latestRestingHeartRate()
        async let workouts = workoutIntervals(from: start, to: end)
        return await SessionVitals(
            heartRate: Self.marking(hr, asWorkout: workouts),
            bloodPressure: bp,
            restingHeartRate: resting,
        )
    }

    /// Silently estimate habitual wake/bedtime from the last 14–30 days (default 28 days) of
    /// asleep sleep-analysis samples and push into `profileStore` only when the user has not
    /// set a manual schedule. Never prompts, so safe to call on launch and after Connect.
    @discardableResult
    func syncHabitualSleepSchedule(
        lookbackDays: Int = 28,
        now: Date = .now,
        profileStore: UserProfileStore = .shared,
    ) async -> SleepSyncResult {
        guard isAvailable else { return .unavailable }
        guard profileStore.sleepScheduleSource != .manual else { return .manualOverride }
        let generation = JournalResetGeneration.current()
        let start = now.addingTimeInterval(-Double(max(14, min(30, lookbackDays))) * 86_400)
        let intervals = await asleepSleepIntervals(from: start, to: now)
        guard generation == JournalResetGeneration.current() else { return .noData }
        guard profileStore.sleepScheduleSource != .manual else { return .manualOverride }
        guard let schedule = VitalsSleepAnalysis.habitualSchedule(from: intervals) else { return .noData }
        profileStore.setHealthKitSleepSchedule(
            wakeMinutes: schedule.wakeMinutes,
            bedtimeMinutes: schedule.bedtimeMinutes,
        )
        return .updated(schedule)
    }

    /// Fetch workout-filtered downsampled delta-HR points and post-session sleep onset for prior
    /// calibration sessions. Fetches resting HR once and queries every session window concurrently.
    func calibrationObservations(
        for sessions: [(id: UUID, startDate: Date, windowHours: Double)],
        wakeClockHour: Double,
        habitualBedClockHour: Double,
    ) async -> [UUID: HealthKitCalibrationObservation] {
        guard isAvailable, !sessions.isEmpty else { return [:] }
        let restingHR = await latestRestingHeartRate()
        return await withTaskGroup(of: (UUID, HealthKitCalibrationObservation).self) { group in
            for item in sessions {
                group.addTask {
                    let hrEnd = item.startDate.addingTimeInterval(item.windowHours * 3_600)
                    let sleepEnd = item.startDate.addingTimeInterval(34.0 * 3_600)
                    async let hr = self.heartRateSamples(from: item.startDate, to: hrEnd)
                    async let workouts = self.workoutIntervals(from: item.startDate, to: hrEnd)
                    async let sleep = self.asleepSleepIntervals(from: item.startDate, to: sleepEnd)
                    let markedHR = await Self.marking(hr, asWorkout: workouts)
                    let deltaHR = VitalsAnalysis.calibrationDeltaHR(
                        from: markedHR,
                        restingHeartRate: restingHR,
                        sessionStart: item.startDate,
                        windowHours: item.windowHours,
                    )
                    let sleepOnset = await VitalsSleepAnalysis.postSessionSleepOnsetClockHour(
                        from: sleep,
                        sessionStart: item.startDate,
                        wakeClockHour: wakeClockHour,
                        habitualBedClockHour: habitualBedClockHour,
                    )
                    return (
                        item.id,
                        HealthKitCalibrationObservation(
                            deltaHR: deltaHR,
                            sleepOnsetClockContinuousHour: sleepOnset,
                        ),
                    )
                }
            }
            var out: [UUID: HealthKitCalibrationObservation] = [:]
            for await (id, obs) in group where !obs.isEmpty {
                out[id] = obs
            }
            return out
        }
    }

    /// Flag every heart-rate sample recorded inside a workout. Unreadable workouts (denied, or
    /// simply none recorded) leave the series untouched, which is the pre-workout behavior —
    /// the same soft-failure every read here degrades to.
    private static func marking(_ samples: [HeartRateSample], asWorkout workouts: [DateInterval]) -> [HeartRateSample] {
        guard !workouts.isEmpty else { return samples }
        return samples.map { sample in
            var marked = sample
            marked.isWorkout = workouts.contains { $0.contains(sample.date) }
            return marked
        }
    }

    // MARK: - Queries

    //
    // Each completion handler runs on HealthKit's own serial queue, not the main actor — so it
    // captures only the Sendable `continuation`, never `self`, and rebuilds any HKUnit /
    // HKQuantityType it needs inside the handler (those are not Sendable) rather than capturing them.

    private func heartRateSamples(from start: Date, to end: Date) async -> [HeartRateSample] {
        let type = heartRateType
        return await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: [sort],
            ) { _, samples, error in
                if let error {
                    Logger.healthKitVitals.error("Heart-rate query failed: \(error.localizedDescription, privacy: .public)")
                }
                let unit = HKUnit.count().unitDivided(by: .minute())
                let out = (samples as? [HKQuantitySample])?.map {
                    HeartRateSample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: unit))
                } ?? []
                continuation.resume(returning: out)
            }
            store.execute(query)
        }
    }

    private func bloodPressureReadings(from start: Date, to end: Date) async -> [BloodPressureReading] {
        let type = bloodPressureType
        return await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
            let query = HKCorrelationQuery(
                type: type, predicate: predicate, samplePredicates: nil,
            ) { _, correlations, error in
                if let error {
                    Logger.healthKitVitals.error("Blood-pressure query failed: \(error.localizedDescription, privacy: .public)")
                }
                let systolicType = HKQuantityType(.bloodPressureSystolic)
                let diastolicType = HKQuantityType(.bloodPressureDiastolic)
                let mmHg = HKUnit.millimeterOfMercury()
                let out: [BloodPressureReading] = (correlations ?? []).compactMap { correlation in
                    guard
                        let sys = (correlation.objects(for: systolicType).first as? HKQuantitySample)?
                            .quantity.doubleValue(for: mmHg),
                        let dia = (correlation.objects(for: diastolicType).first as? HKQuantitySample)?
                            .quantity.doubleValue(for: mmHg)
                    else { return nil }
                    return BloodPressureReading(date: correlation.startDate, systolic: sys, diastolic: dia)
                }
                .sorted { $0.date < $1.date }
                continuation.resume(returning: out)
            }
            store.execute(query)
        }
    }

    /// Every workout overlapping the window. The predicate deliberately carries no strict
    /// option: a run that started before the session still covers the samples inside it.
    private func workoutIntervals(from start: Date, to end: Date) async -> [DateInterval] {
        let type = workoutType
        return await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: nil,
            ) { _, samples, error in
                if let error {
                    Logger.healthKitVitals.error("Workout query failed: \(error.localizedDescription, privacy: .public)")
                }
                let out = (samples ?? [])
                    .filter { $0.endDate > $0.startDate }
                    .map { DateInterval(start: $0.startDate, end: $0.endDate) }
                continuation.resume(returning: out)
            }
            store.execute(query)
        }
    }

    /// Most-recent resting-heart-rate sample in bpm, or nil if none is readable.
    private func latestRestingHeartRate() async -> Double? {
        let type = restingHeartRateType
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort],
            ) { _, samples, error in
                if let error {
                    Logger.healthKitVitals.error("Resting-HR query failed: \(error.localizedDescription, privacy: .public)")
                }
                let unit = HKUnit.count().unitDivided(by: .minute())
                let bpm = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit)
                continuation.resume(returning: bpm)
            }
            store.execute(query)
        }
    }

    /// Asleep sleep-analysis intervals overlapping `[start, end]`, excluding `.inBed` and `.awake`.
    private func asleepSleepIntervals(from start: Date, to end: Date) async -> [SleepInterval] {
        guard end > start else { return [] }
        let type = sleepAnalysisType
        return await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(
                sampleType: type, predicate: predicate,
                limit: HKObjectQueryNoLimit, sortDescriptors: [sort],
            ) { _, samples, error in
                if let error {
                    Logger.healthKitVitals.error("Sleep-analysis query failed: \(error.localizedDescription, privacy: .public)")
                }
                let asleepValues: Set<Int> = [
                    HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                    HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                    HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                    HKCategoryValueSleepAnalysis.asleepREM.rawValue,
                ]
                let out: [SleepInterval] = (samples as? [HKCategorySample])?.compactMap { sample in
                    guard asleepValues.contains(sample.value), sample.endDate > sample.startDate else { return nil }
                    return SleepInterval(start: sample.startDate, end: sample.endDate)
                } ?? []
                continuation.resume(returning: out)
            }
            store.execute(query)
        }
    }
}
