import Foundation
import SwiftData

/// Single-row SwiftData record holding user *profile / physiology* state.
///
/// Lives alongside the other user-data models so all user-authored state shares one store (and one
/// backup/recovery path) instead of a separate database. Fields are deliberately primitive (String
/// raw values, `Double?`) so this model carries no dependency on Piru-only types and compiles into
/// every target that opens the store — including the widget, whose container schema must know every
/// entity present on disk or the open fails. The typed enum mapping (disclosure tier, weight source)
/// lives in ``UserProfileStore``.
///
/// Adding this entity is purely additive, so it migrates via automatic lightweight migration with no
/// migration plan (see the schema-migration policy in `StoreRecovery`). It is intentionally excluded
/// from the never-delete recovery row count — a lone profile row must not make an otherwise-empty
/// store look data-bearing.
@Model
final class UserProfileRecord {
    /// Disclosure-tier wire value (mirrors `UserProfile.rawValue`; "harm-reduction" is the default).
    var disclosureTierRaw: String

    /// Body weight in kg, or `nil` when the user hasn't provided one (→ population default).
    var bodyWeightKg: Double?

    /// Weight-source wire value (mirrors `UserProfileStore.WeightSource.rawValue`).
    var weightSourceRaw: String

    /// Whether the per-dose "had grapefruit" toggle is shown in the dose logger (off by default — it is
    /// niche, surfaced only on CYP3A4-heavy substrates when enabled). A presentation preference, not a
    /// physiological fact. Defaulted for lightweight migration.
    var grapefruitLoggingEnabled: Bool = false

    /// Whether the user carries an ALDH2 loss-of-function variant ("Asian flush") — self-reported via
    /// the alcohol-flush question. While set, the alcohol vertical surfaces an acetaldehyde-accumulation
    /// readout (the real toxic intermediate that ALDH2 clears slowly in carriers). Off by default;
    /// defaulted so the migration stays additive/lightweight. A genuine physiological flag, not a
    /// presentation preference.
    var aldh2Deficient: Bool = false
    /// Library browse mode wire value (`"standard"` or `"medical"`). Defaulted for lightweight migration.
    var libraryModeRaw: String = "standard"

    /// Self-reported pharmacogenetic metabolizer status wire values (`"poor"`,
    /// `"intermediate"`, `"normal"`, `"rapid"`, `"ultrarapid"`, or `nil` when
    /// unset). Reference-only highlights on substance Genetics sections; never
    /// alters modeled PK/PD curves. Defaulted to `nil` for lightweight migration.
    var cyp2d6StatusRaw: String?
    var cyp2c19StatusRaw: String?
    var cyp2c9StatusRaw: String?

    /// Usual bedtime as minutes from midnight (`0...1439`), or `nil` for the
    /// default (23:00 / 1380 min). Defaulted to `nil` for lightweight migration.
    var bedtimeMinutes: Int?

    /// Usual wake time as minutes from midnight (`0...1439`), or `nil` for the
    /// default (07:00 / 420 min). Defaulted to `nil` for lightweight migration.
    var wakeMinutes: Int?

    /// Sleep-schedule provenance wire value (mirrors `UserProfileStore.SleepScheduleSource.rawValue`:
    /// `"estimated"`, `"manual"`, or `"healthKit"`). Defaulted for lightweight migration.
    var sleepScheduleSourceRaw: String = "estimated"

    /// Which life of this record's key it is, counted by sync: it rises when the record is made again
    /// after a deletion, so the new one takes an id of its own (``SyncGenerational``).
    var syncGeneration: Int = 0

    init(
        disclosureTierRaw: String = "harm-reduction",
        bodyWeightKg: Double? = nil,
        weightSourceRaw: String = "estimated",
        grapefruitLoggingEnabled: Bool = false,
        aldh2Deficient: Bool = false,
        libraryModeRaw: String = "standard",
        cyp2d6StatusRaw: String? = nil,
        cyp2c19StatusRaw: String? = nil,
        cyp2c9StatusRaw: String? = nil,
        bedtimeMinutes: Int? = nil,
        wakeMinutes: Int? = nil,
        sleepScheduleSourceRaw: String = "estimated",
    ) {
        self.disclosureTierRaw = disclosureTierRaw
        self.bodyWeightKg = bodyWeightKg
        self.weightSourceRaw = weightSourceRaw
        self.grapefruitLoggingEnabled = grapefruitLoggingEnabled
        self.aldh2Deficient = aldh2Deficient
        self.libraryModeRaw = libraryModeRaw
        self.cyp2d6StatusRaw = cyp2d6StatusRaw
        self.cyp2c19StatusRaw = cyp2c19StatusRaw
        self.cyp2c9StatusRaw = cyp2c9StatusRaw
        self.bedtimeMinutes = bedtimeMinutes
        self.wakeMinutes = wakeMinutes
        self.sleepScheduleSourceRaw = sleepScheduleSourceRaw
    }
}
