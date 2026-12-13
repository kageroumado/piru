import Foundation
import Observation
import os
import SwiftData
import UserNotifications

// MARK: - Notification Type

/// Every kind of local notification the app can send — one case per
/// user-togglable row on the Notifications management screen.
///
/// The screen listing exactly these cases *is* the contract
/// (no hidden senders): anything a
/// scheduler can fire must have a case here, and its schedule path must gate
/// on ``NotificationPreferencesStore/allows(_:defaults:)``.
nonisolated enum NotificationType: String, CaseIterable, Identifiable {
    /// Timed hydration nudges during a session.
    case hydration
    /// Wind-down reminder after long stimulant/empathogen sessions.
    case sleep
    /// Onset / come-up / peak timing alerts.
    case phase
    /// Heads-up when a substance's rolling 12-hour total reaches a heavy range.
    case cumulative
    /// Daily repeating reminder per routine with "Remind Me" on.
    case routine
    /// Snooze-style re-ask a little after a routine reminder that hasn't
    /// been logged yet ("still need to log?").
    case routineFollowUp
    /// Low-stock / out-of-stock alert for tracked inventory items.
    case inventory
    /// "How is it going?" — the opt-in per-session note prompts at T+30 m,
    /// 1 h, 2 h… (or a fixed interval), landing on the note sheet.
    case checkIn

    var id: String {
        rawValue
    }

    /// Whether the type is on for a user who has never touched the screen.
    /// Mirrors shipped behavior: routine and inventory fired with no switch
    /// (so they default on); the session types were gated behind
    /// flags that defaulted off until onboarding enabled them.
    var defaultEnabled: Bool {
        switch self {
        // Follow-ups also default on: they fire only where the user explicitly
        // configured them (a routine's cadence), so the toggle is a kill switch.
        case .routine, .routineFollowUp, .inventory, .checkIn: true
        case .hydration, .sleep, .phase, .cumulative: false
        }
    }

    // MARK: Identifier grammar — `piru.notif.<type>.<anchor>[.<ordinal>]`

    /// The one identifier grammar every scheduler builds requests with
    /// (notifications spec §B). `<anchor>` is the *stable* anchor —
    /// `DoseEntry.id` for dose-anchored types, the routine name for routine
    /// types, `InventoryItem.id` for inventory — so a retime or delete
    /// cancels cleanly by the same key it scheduled under.
    ///
    /// A profile other than the owner adds its id after `piru.notif.`
    /// (``ProfileScope/notificationNamespace``), so one profile's syncs and
    /// sweeps never touch another's requests, and a tap knows whose it is.
    nonisolated var identifierPrefix: String {
        "piru.notif.\(ProfileScope.notificationNamespace)\(rawValue)."
    }

    /// Build a request identifier for this type. `ordinal` distinguishes
    /// members of a series (hydration 1/2, phase onset/comeup/peak,
    /// follow-up day+index).
    nonisolated func identifier(anchor: String, ordinal: String? = nil) -> String {
        let base = identifierPrefix + anchor
        guard let ordinal else { return base }
        return "\(base).\(ordinal)"
    }

    /// Types eligible for Time Sensitive delivery (breaking through Focus and
    /// the notification summary): the adherence set plus the safety net.
    /// Session nudges always deliver as ordinary notifications.
    var supportsTimeSensitive: Bool {
        switch self {
        case .routine, .routineFollowUp, .cumulative: true
        case .hydration, .sleep, .phase, .inventory, .checkIn: false
        }
    }

    /// Prefixes of the pending-request identifiers this type schedules —
    /// disabling a type cancels everything matching them. Each list is the
    /// current grammar's prefix plus the pre-grammar legacy prefixes; the
    /// legacy entries are the transition sweep (dose-anchored pending
    /// self-expires within ~2 days, routine repeats rebuild on first sync)
    /// and can be dropped a release or two after the grammar ships.
    /// The legacy prefixes are the owner's: requests scheduled before
    /// profiles existed all belong to it.
    var identifierPrefixes: [String] {
        guard ProfileScope.isOwner else { return [identifierPrefix] }
        return switch self {
        // No underscore on legacy hydration: covers `hydration_` and `hydration2_`.
        case .hydration: [identifierPrefix, SessionNotificationScheduler.hydrationCategoryID]
        case .sleep: [identifierPrefix, "\(SessionNotificationScheduler.sleepCategoryID)_"]
        case .phase: [identifierPrefix, "\(SessionNotificationScheduler.phaseCategoryID)_"]
        case .cumulative: [identifierPrefix, "\(SessionNotificationScheduler.cumulativeCategoryID)_"]
        case .routine: [identifierPrefix, DoseNotificationManager.legacyRoutineReminderPrefix]
        case .routineFollowUp: [identifierPrefix, DoseNotificationManager.legacyRoutineFollowUpPrefix]
        // Born under the current grammar — no legacy prefix to sweep.
        case .checkIn: [identifierPrefix]
        case .inventory: [identifierPrefix, DoseNotificationManager.legacyInventoryLowStockPrefix]
        }
    }
}

// MARK: - Store

/// Single home for notification enablement: which of the app's notification
/// types the user has turned on, plus the master pause switch.
///
/// Follows the `UserProfileStore` pattern — an `@Observable` singleton
/// wrapping the app's shared container, configured once at launch. The
/// durable source of truth is the ``NotificationPreferences`` SwiftData
/// record (so the setup rides the backup path); a write-through
/// `UserDefaults` mirror lets the nonisolated schedulers gate synchronously
/// from any context via ``allows(_:defaults:)``.
///
/// On first launch the record is seeded from the legacy two-flag shape
/// (`wellnessNotificationsEnabled` gated hydration + sleep + cumulative;
/// `phaseNotificationsEnabled` gated phase), then the flags are abandoned —
/// a user who turned phase alerts off stays off.
@Observable @MainActor
final class NotificationPreferencesStore {
    static let shared = NotificationPreferencesStore()

    // Persistence backing is `@ObservationIgnored` for the same reason as
    // UserProfileStore: observation-tracked SwiftData handles trap when the
    // graph mutates outside a view update. Views observe the published
    // values below; the record is the durable mirror.
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var record: NotificationPreferences?
    @ObservationIgnored private var defaults: UserDefaults = .standard

    /// `internal` so tests can build isolated instances against an in-memory
    /// container and a scratch `UserDefaults` suite; production uses ``shared``.
    init() {}

    // MARK: - Published state

    /// Master posture — `false` pauses everything without losing per-type choices.
    private(set) var masterEnabled = true

    /// The user's per-type choice (independent of ``masterEnabled``).
    private(set) var typeEnabled: [NotificationType: Bool] = [:]

    /// The user's choice for one type — what the management screen's row shows.
    func isTypeEnabled(_ type: NotificationType) -> Bool {
        typeEnabled[type] ?? type.defaultEnabled
    }

    /// Whether the type may actually fire (per-type choice AND master posture).
    func isEffectivelyEnabled(_ type: NotificationType) -> Bool {
        masterEnabled && isTypeEnabled(type)
    }

    /// Quiet hours (minutes from midnight; window may wrap past midnight).
    private(set) var quietHoursEnabled = false
    private(set) var quietHoursStartMinutes = 23 * 60
    private(set) var quietHoursEndMinutes = 7 * 60

    /// The user's per-type Time Sensitive choice, for the eligible types.
    private(set) var timeSensitiveEnabled: [NotificationType: Bool] = [:]

    /// Whether the type delivers as Time Sensitive — what the screen's
    /// break-through toggles show.
    func isTimeSensitiveEnabled(_ type: NotificationType) -> Bool {
        guard type.supportsTimeSensitive else { return false }
        return timeSensitiveEnabled[type] ?? true
    }

    // MARK: - Scheduler gate

    private nonisolated static let masterMirrorKey = "notificationMasterEnabled"

    private nonisolated static func mirrorKey(_ type: NotificationType) -> String {
        "notificationTypeEnabled_\(type.rawValue)"
    }

    /// Synchronous gate for the schedulers, readable from any isolation —
    /// backed by the `UserDefaults` write-through mirror, so it agrees with
    /// the SwiftData record after `configure` has run once.
    nonisolated static func allows(_ type: NotificationType, defaults: UserDefaults = .standard) -> Bool {
        let master = defaults.object(forKey: masterMirrorKey) as? Bool ?? true
        let enabled = defaults.object(forKey: mirrorKey(type)) as? Bool ?? type.defaultEnabled
        return master && enabled
    }

    private nonisolated static func timeSensitiveMirrorKey(_ type: NotificationType) -> String {
        "notificationTimeSensitive_\(type.rawValue)"
    }

    /// The interruption level a type should schedule with — Time Sensitive
    /// only for eligible types the user hasn't opted out of (the OS grant
    /// and Focus configuration still have the final word on delivery).
    nonisolated static func interruptionLevel(
        for type: NotificationType,
        defaults: UserDefaults = .standard,
    ) -> UNNotificationInterruptionLevel {
        guard type.supportsTimeSensitive,
              defaults.object(forKey: timeSensitiveMirrorKey(type)) as? Bool ?? true
        else { return .active }
        return .timeSensitive
    }

    private nonisolated static let quietEnabledMirrorKey = "notificationQuietHoursEnabled"
    private nonisolated static let quietStartMirrorKey = "notificationQuietHoursStart"
    private nonisolated static let quietEndMirrorKey = "notificationQuietHoursEnd"

    /// Whether a fire time falls inside the user's quiet window. Schedulers
    /// consult this for dose reminders and session nudges; cumulative safety
    /// warnings and the user-timed routine primaries never do (spec §B —
    /// a safety net is never silenced by accident, and an exact time the user
    /// chose is honored as chosen).
    nonisolated static func isInQuietHours(
        _ date: Date,
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current,
    ) -> Bool {
        guard defaults.bool(forKey: quietEnabledMirrorKey) else { return false }
        let start = defaults.object(forKey: quietStartMirrorKey) as? Int ?? 23 * 60
        let end = defaults.object(forKey: quietEndMirrorKey) as? Int ?? 7 * 60
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if start == end { return false }
        // A window that wraps midnight (23:00 → 07:00) is two half-ranges.
        if start < end { return minutes >= start && minutes < end }
        return minutes >= start || minutes < end
    }

    // MARK: - Configuration

    /// Bind to the app's shared container. Call once at launch, before any
    /// view reads notification state. Idempotent. Creates + seeds the record
    /// on first run, then refreshes the mirror.
    func configure(container: ModelContainer, defaults: UserDefaults = .standard) {
        self.container = container
        self.defaults = defaults
        let ctx = container.mainContext
        context = ctx
        record = (try? ctx.fetch(FetchDescriptor<NotificationPreferences>()))?.first
        if record == nil {
            record = seedRecord(into: ctx, from: defaults)
        }
        publishFromRecord()
        mirrorAll()
    }

    func resetAfterDeletion() {
        record = nil
        defaults.removeObject(forKey: "wellnessNotificationsEnabled")
        defaults.removeObject(forKey: "phaseNotificationsEnabled")
        publishFromRecord()
        mirrorAll()
    }

    /// One-time adoption of the legacy flag shape into a fresh record.
    private func seedRecord(into ctx: ModelContext, from defaults: UserDefaults) -> NotificationPreferences {
        let seeded = NotificationPreferences()
        let wellness = defaults.object(forKey: "wellnessNotificationsEnabled") as? Bool ?? false
        let phase = defaults.object(forKey: "phaseNotificationsEnabled") as? Bool ?? false
        seeded.hydrationEnabled = wellness
        seeded.sleepEnabled = wellness
        seeded.cumulativeEnabled = wellness
        seeded.phaseEnabled = phase
        ctx.insert(seeded)
        save()
        Logger.notificationPrefs.info("Seeded notification preferences (wellness=\(wellness), phase=\(phase))")
        return seeded
    }

    private func publishFromRecord() {
        guard let record else {
            masterEnabled = true
            typeEnabled = [:]
            quietHoursEnabled = false
            quietHoursStartMinutes = 23 * 60
            quietHoursEndMinutes = 7 * 60
            timeSensitiveEnabled = [:]
            return
        }
        masterEnabled = record.masterEnabled
        typeEnabled = Dictionary(uniqueKeysWithValues: NotificationType.allCases.map {
            ($0, record[keyPath: $0.recordKeyPath])
        })
        quietHoursEnabled = record.quietHoursEnabled
        quietHoursStartMinutes = record.quietHoursStartMinutes
        quietHoursEndMinutes = record.quietHoursEndMinutes
        timeSensitiveEnabled = Dictionary(uniqueKeysWithValues: NotificationType.allCases.compactMap { type in
            type.timeSensitiveKeyPath.map { (type, record[keyPath: $0]) }
        })
    }

    private func mirrorAll() {
        defaults.set(masterEnabled, forKey: Self.masterMirrorKey)
        for type in NotificationType.allCases {
            defaults.set(isTypeEnabled(type), forKey: Self.mirrorKey(type))
            if type.supportsTimeSensitive {
                defaults.set(isTimeSensitiveEnabled(type), forKey: Self.timeSensitiveMirrorKey(type))
            }
        }
        mirrorQuietHours()
    }

    private func mirrorQuietHours() {
        defaults.set(quietHoursEnabled, forKey: Self.quietEnabledMirrorKey)
        defaults.set(quietHoursStartMinutes, forKey: Self.quietStartMirrorKey)
        defaults.set(quietHoursEndMinutes, forKey: Self.quietEndMirrorKey)
    }

    // MARK: - Mutations

    /// Persist a per-type choice. Disabling cancels the type's pending
    /// notifications; re-enabling re-arms only what repeats (routine
    /// reminders) — dose-anchored types re-arm on future doses, never
    /// retroactively.
    func setEnabled(_ type: NotificationType, _ value: Bool) {
        guard value != isTypeEnabled(type) else { return }
        typeEnabled[type] = value
        ensureRecord()[keyPath: type.recordKeyPath] = value
        save()
        defaults.set(value, forKey: Self.mirrorKey(type))
        reconcilePending(for: type, enabled: value)
    }

    /// Persist the master posture. Pausing cancels everything pending;
    /// resuming re-arms the repeating types.
    func setMasterEnabled(_ value: Bool) {
        guard value != masterEnabled else { return }
        masterEnabled = value
        ensureRecord().masterEnabled = value
        save()
        defaults.set(value, forKey: Self.masterMirrorKey)
        for type in NotificationType.allCases {
            reconcilePending(for: type, enabled: value && isTypeEnabled(type))
        }
    }

    /// Persist a per-type Time Sensitive choice. Repeating routine requests
    /// bake the level in at schedule time, so the routine family resyncs to
    /// apply it immediately; dose-anchored types pick it up on future doses.
    func setTimeSensitive(_ type: NotificationType, _ value: Bool) {
        guard type.supportsTimeSensitive, value != isTimeSensitiveEnabled(type) else { return }
        timeSensitiveEnabled[type] = value
        if let keyPath = type.timeSensitiveKeyPath {
            ensureRecord()[keyPath: keyPath] = value
        }
        save()
        defaults.set(value, forKey: Self.timeSensitiveMirrorKey(type))
        if type == .routine || type == .routineFollowUp {
            resyncRoutineReminders()
        }
    }

    /// Persist the quiet-hours window. Affects future scheduling only —
    /// already-pending requests aren't retroactively silenced (they re-derive
    /// on the next dose/sync anyway).
    func setQuietHours(enabled: Bool, startMinutes: Int? = nil, endMinutes: Int? = nil) {
        quietHoursEnabled = enabled
        if let startMinutes { quietHoursStartMinutes = startMinutes }
        if let endMinutes { quietHoursEndMinutes = endMinutes }
        let record = ensureRecord()
        record.quietHoursEnabled = quietHoursEnabled
        record.quietHoursStartMinutes = quietHoursStartMinutes
        record.quietHoursEndMinutes = quietHoursEndMinutes
        save()
        mirrorQuietHours()
        // Re-derive the one repeating family so pending follow-ups respect
        // the new window immediately.
        resyncRoutineReminders()
    }

    // MARK: - Pending-queue reconciliation

    private func reconcilePending(for type: NotificationType, enabled: Bool) {
        // Friend reminders are check-ins: off clears them (and stops a sync still
        // adding), on brings back what the shared sessions ask for.
        if type == .checkIn { FriendCheckInScheduler.enabledChanged() }
        if enabled {
            // Only the repeating type has anything to re-arm; everything else
            // schedules off future dose/stock events.
            if type == .routine || type == .routineFollowUp { resyncRoutineReminders() }
        } else {
            var prefixes = type.identifierPrefixes
            // Follow-ups exist only in service of an enabled routine
            // reminder — turning the primary off silences the already-
            // materialized re-asks immediately, not on the next sync.
            if type == .routine { prefixes += NotificationType.routineFollowUp.identifierPrefixes }
            // A check-in replacement still adding would land after the removal.
            if type == .checkIn { CheckInScheduler.cancelAll(defaults: defaults) }
            Self.removePending(withPrefixes: prefixes)
        }
    }

    private func resyncRoutineReminders() {
        guard let context else { return }
        DoseNotificationManager.syncMedReminders(in: context)
    }

    private nonisolated static func removePending(withPrefixes prefixes: [String]) {
        Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            let ids = pending.map(\.identifier).filter { id in
                prefixes.contains { id.hasPrefix($0) }
            }
            guard !ids.isEmpty else { return }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    // MARK: - Record lifecycle

    private func ensureRecord() -> NotificationPreferences {
        if let record { return record }
        let fresh = NotificationPreferences()
        if let context {
            context.insert(fresh)
        } else {
            Logger.notificationPrefs.fault("NotificationPreferencesStore mutated before configure(container:); write will not persist")
            assertionFailure("NotificationPreferencesStore.configure(container:) must run before any mutation")
        }
        record = fresh
        return fresh
    }

    private func save() {
        do {
            try context?.save()
        } catch {
            Logger.notificationPrefs.error("Failed to save notification preferences: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Type ↔ record field mapping

private extension NotificationType {
    var recordKeyPath: ReferenceWritableKeyPath<NotificationPreferences, Bool> {
        switch self {
        case .hydration: \.hydrationEnabled
        case .sleep: \.sleepEnabled
        case .phase: \.phaseEnabled
        case .cumulative: \.cumulativeEnabled
        case .routine: \.routineEnabled
        case .routineFollowUp: \.routineFollowUpEnabled
        case .inventory: \.inventoryEnabled
        case .checkIn: \.checkInEnabled
        }
    }

    /// Backing field for the per-type Time Sensitive choice; `nil` for types
    /// that never deliver time-sensitively.
    var timeSensitiveKeyPath: ReferenceWritableKeyPath<NotificationPreferences, Bool>? {
        switch self {
        case .routine: \.routineTimeSensitive
        case .routineFollowUp: \.routineFollowUpTimeSensitive
        case .cumulative: \.cumulativeTimeSensitive
        case .hydration, .sleep, .phase, .inventory, .checkIn: nil
        }
    }
}
