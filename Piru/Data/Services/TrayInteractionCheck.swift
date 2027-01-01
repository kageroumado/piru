import Foundation
import SwiftData

/// A single-substance redose whose combined active load (estimated remaining
/// mass in the body plus the newly staged amount on the same route) reaches
/// or exceeds the substance's published heavy threshold.
struct TrayRedoseWarning: Equatable, Identifiable {
    let substanceName: String
    let displayName: String
    let route: RouteOfAdministration
    /// Estimated remaining active amount already in the body, in ``unit``.
    let activeAmount: Double
    /// Newly staged amount, in ``unit``.
    let stagedAmount: Double
    /// Combined estimated active load (`activeAmount + stagedAmount`), in ``unit``.
    let combinedAmount: Double
    /// Published heavy threshold on this route's ladder, in ``unit``.
    let heavyThreshold: Double
    let unit: String

    var id: String {
        "\(substanceName.lowercased())|\(route.rawValue)"
    }

    /// Headline shown in the Quick Log tray banner.
    var headline: String {
        let total = "\(combinedAmount.doseFormatted) \(unit.unitDisplay(for: combinedAmount))"
        return String(localized: "With active \(displayName), total reaches heavy range (~\(total))")
    }

    /// Secondary detail naming the estimated active load and the heavy bound.
    var detail: String {
        let active = "\(activeAmount.doseFormatted) \(unit.unitDisplay(for: activeAmount))"
        let heavy = "\(heavyThreshold.doseFormatted) \(unit.unitDisplay(for: heavyThreshold))"
        return String(localized: "est. \(active) active · heavy ≥ \(heavy)")
    }
}

/// A staged dose of something already logged close to the time it is being filed at:
/// the record, stated before Log is pressed, so one dose isn't entered twice.
struct TrayRecentLog: Equatable, Identifiable {
    let substanceName: String
    let displayName: String
    /// The logged amount with its unit ("36 mg"), or `nil` for a dose logged without one.
    let amount: String?
    let loggedAt: Date

    var id: String {
        substanceName.lowercased()
    }

    /// "Concerta: 36 mg logged 12 min ago".
    func line(now: Date = .now) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(loggedAt) / 60))
        let ago = minutes < 1 ? String(localized: "just now") : TrayTime.offsetLabel(minutes: minutes)
        if let amount {
            return String(localized: "\(displayName): \(amount) logged \(ago)")
        }
        return String(localized: "\(displayName): logged \(ago)")
    }
}

/// The interactions the quick-log tray states before Log is pressed.
///
/// Two kinds of pair, held to different floors. Doses staged together are
/// co-administered, so any pair among them at ``InteractionProminence/notable``
/// or above is stated. A staged dose against one already in the body is stated
/// by default only when it is `dangerous`: the tray is a place to record, the
/// journal is the place to review, and a logged dose is out of sight here — so
/// that row names the dose it means (``InteractionCounterpart/trayLine``). When
/// the user enables `DefaultsKey.warnMilderActiveInteractions` in Journal settings, milder active
/// interactions (`.unsafe` and `.caution`) also surface in the tray.
///
/// The gate itself is the checker's ``InteractionPolicy/warn``: a pair whose
/// curves never meet, or with a confidently trivial dose on either side, is
/// gone before either floor is applied.
enum TrayInteractionCheck {
    /// How long before the filed time a logged dose is read at all. Covers
    /// long-half-life compounds (such as fluoxetine's ~10-day clearance);
    /// ``InteractionChecker/activeEntries(from:at:)`` then keeps only doses
    /// still pharmacologically active at the filed time.
    static let lookback: TimeInterval = 14 * 86_400

    /// Current value of the opt-in milder active-interaction warning setting.
    static var warnMilderActive: Bool {
        Defaults[.warnMilderActiveInteractions]
    }

    /// - Parameters:
    ///   - names: The staged doses' substance names (amount unknown).
    ///   - history: Logged doses, in any order; only those in ``lookback``
    ///     before `time` are read.
    ///   - time: When the staged doses are being filed — the When chip, so a
    ///     backdated dose meets what was running then.
    ///   - includeMilderActive: When `true`, also surfaces `.unsafe` and
    ///     `.caution` interactions that pass ``InteractionPolicy/warn``.
    static func warnings(
        staged names: [String],
        history: [DoseEntry],
        at time: Date,
        includeMilderActive: Bool = TrayInteractionCheck.warnMilderActive,
    ) -> [InteractionResult] {
        warnings(
            stagedDoses: names.map { InteractionChecker.ProspectiveDose(substanceName: $0) },
            history: history,
            at: time,
            includeMilderActive: includeMilderActive,
        )
    }

    /// - Parameters:
    ///   - doses: The staged doses with their entered amounts and routes, so
    ///     dose-graded rules weigh the actual staged dose.
    ///   - history: Logged doses, in any order; only those in ``lookback``
    ///     before `time` are read.
    ///   - time: When the staged doses are being filed — the When chip, so a
    ///     backdated dose meets what was running then.
    ///   - includeMilderActive: When `true`, also surfaces `.unsafe` and
    ///     `.caution` interactions that pass ``InteractionPolicy/warn``.
    static func warnings(
        stagedDoses doses: [InteractionChecker.ProspectiveDose],
        history: [DoseEntry],
        at time: Date,
        includeMilderActive: Bool = TrayInteractionCheck.warnMilderActive,
    ) -> [InteractionResult] {
        guard !doses.isEmpty else { return [] }
        let earliest = time.addingTimeInterval(-lookback)
        let window = history.filter { !$0.isDeleted && $0.timestamp >= earliest }
        let active = InteractionChecker.activeEntries(from: window, at: time)
        guard doses.count >= 2 || !active.isEmpty else { return [] }

        let stagedNames = Set(doses.map { $0.substanceName.lowercased() })
        return InteractionChecker.checkBatch(doses: doses, against: active, policy: .warn, at: time).filter { result in
            let isStagedPair = stagedNames.contains(result.substanceA.lowercased())
                && stagedNames.contains(result.substanceB.lowercased())
            if isStagedPair {
                return includeMilderActive ? true : result.prominence >= .notable
            }
            guard result.counterpart != nil else { return false }
            return includeMilderActive ? true : result.severity == .dangerous
        }
    }

    /// How close to the filed time a logged dose of the same substance counts as
    /// possibly the same dose. A med taken every few hours stays outside it.
    static let recentLogWindow: TimeInterval = 2 * 3600

    /// The staged doses whose substance already has a dose on record within
    /// ``recentLogWindow`` of `time`, each with its latest such dose. A dose
    /// planned for later is not on record yet and never counts.
    @MainActor
    static func recentLogs(
        staged: [StagedDose],
        history: [DoseEntry],
        at time: Date,
        now: Date = .now,
    ) -> [TrayRecentLog] {
        var seen: Set<String> = []
        return staged.compactMap { dose in
            let name = dose.substanceName.lowercased()
            guard seen.insert(name).inserted else { return nil }
            let latest = history
                .filter {
                    !$0.isDeleted && $0.substance.lowercased() == name && $0.timestamp <= now
                        && abs($0.timestamp.timeIntervalSince(time)) <= recentLogWindow
                }
                .max { $0.timestamp < $1.timestamp }
            guard let latest else { return nil }
            let amount: String? = latest.isUnknownDose || latest.amount <= 0
                ? nil
                : "\(latest.amount.doseFormatted) \(latest.unit.unitDisplay(for: latest.amount))"
            return TrayRecentLog(
                substanceName: dose.substanceName,
                displayName: dose.displayTitle.isEmpty ? dose.substanceName : dose.displayTitle,
                amount: amount,
                loggedAt: latest.timestamp,
            )
        }
    }

    /// Single-substance redose check: warns when staging a dose of a substance
    /// that already has active remaining mass on the same route pushes the
    /// combined active load to or past the substance's published heavy bound.
    ///
    /// Respects ``CompoundDisplayClass/showsDoseLadder`` and
    /// ``Substance/tierLadder(for:saltForm:isomer:releaseForm:)`` so medical
    /// compounds without a dose ladder and unmodeled extended-release forms
    /// never fire.
    @MainActor
    static func heavyRedoseWarnings(
        staged: [StagedDose],
        history: [DoseEntry],
        at time: Date,
    ) -> [TrayRedoseWarning] {
        let validStaged = staged.filter { !$0.isUnknownAmount && $0.totalAmount > 0 }
        guard !validStaged.isEmpty else { return [] }

        let validHistory = history.filter {
            !$0.isDeleted && !$0.isUnknownDose && $0.amount > 0 && $0.timestamp <= time
        }
        guard !validHistory.isEmpty else { return [] }

        struct BucketKey: Hashable {
            let canonicalLower: String
            let route: RouteOfAdministration
            let saltForm: String?
            let isomer: String?
            let releaseForm: String?
        }

        struct StagedBucket {
            let substance: Substance
            let displayName: String
            let route: RouteOfAdministration
            let ladder: DoseLadder
            let heavy: Double
            var stagedAmount: Double
        }

        var buckets: [BucketKey: StagedBucket] = [:]
        var bucketOrder: [BucketKey] = []

        for dose in validStaged {
            guard let substance = dose.librarySubstance ?? SubstanceLibrary.lookup(dose.substanceName),
                  substance.displayClass.showsDoseLadder,
                  let ladder = substance.tierLadder(
                      for: dose.route,
                      saltForm: dose.saltForm,
                      isomer: dose.isomer,
                      releaseForm: dose.releaseForm,
                  ),
                  let heavy = ladder.range.heavy, heavy > 0,
                  let stagedReading = ladder.reading(of: substance.quantity(dose.totalAmount, unit: dose.unit)),
                  stagedReading > 0
            else { continue }

            let key = BucketKey(
                canonicalLower: substance.name.lowercased(),
                route: dose.route,
                saltForm: dose.saltForm,
                isomer: dose.isomer,
                releaseForm: dose.releaseForm,
            )
            if var existing = buckets[key] {
                existing.stagedAmount += stagedReading
                buckets[key] = existing
            } else {
                bucketOrder.append(key)
                buckets[key] = StagedBucket(
                    substance: substance,
                    displayName: dose.displayTitle.isEmpty ? substance.displayTitle : dose.displayTitle,
                    route: dose.route,
                    ladder: ladder,
                    heavy: heavy,
                    stagedAmount: stagedReading,
                )
            }
        }

        guard !bucketOrder.isEmpty else { return [] }

        var canonicalCache: [String: String] = [:]
        func canonicalLower(of name: String) -> String {
            let lower = name.lowercased()
            if let cached = canonicalCache[lower] { return cached }
            let resolved = (SubstanceLibrary.lookup(name)?.name ?? name).lowercased()
            canonicalCache[lower] = resolved
            return resolved
        }

        var warnings: [TrayRedoseWarning] = []
        for key in bucketOrder {
            guard let bucket = buckets[key] else { continue }
            let matchingHistory = validHistory.filter {
                $0.route == bucket.route && canonicalLower(of: $0.substance) == key.canonicalLower
            }
            guard !matchingHistory.isEmpty else { continue }

            let activeSubstances = ActiveSubstanceCalculator.compute(
                from: matchingHistory,
                colorMap: [:],
                now: time,
            )
            let activeReading = activeSubstances
                .filter { $0.name.lowercased() == key.canonicalLower && $0.totalRemaining > 0 }
                .compactMap { active in
                    bucket.ladder.reading(of: bucket.substance.quantity(active.totalRemaining, unit: active.unit))
                }
                .reduce(0, +)

            guard activeReading > 0 else { continue }
            let combined = activeReading + bucket.stagedAmount
            guard combined >= bucket.heavy else { continue }
            let meaningfulResidual = activeReading >= bucket.heavy * ActiveSubstanceState.minimumIntensity
            guard bucket.stagedAmount < bucket.heavy || meaningfulResidual else { continue }

            warnings.append(TrayRedoseWarning(
                substanceName: bucket.substance.name,
                displayName: bucket.displayName,
                route: bucket.route,
                activeAmount: activeReading,
                stagedAmount: bucket.stagedAmount,
                combinedAmount: combined,
                heavyThreshold: bucket.heavy,
                unit: bucket.ladder.unit,
            ))
        }

        return warnings.sorted { lhs, rhs in
            let ratioL = lhs.combinedAmount / lhs.heavyThreshold
            let ratioR = rhs.combinedAmount / rhs.heavyThreshold
            if ratioL != ratioR { return ratioL > ratioR }
            return lhs.substanceName < rhs.substanceName
        }
    }
}

extension InteractionCounterpart {
    /// The logged dose a tray warning is about, as one line: "with Alcohol
    /// 20 g · 1h ago". Elapsed time is counted to now, like the When chip.
    var trayLine: String {
        let ago = Date.now.timeIntervalSince(timestamp).durationHM
        guard !isUnknownAmount else {
            return String(localized: "with \(title) · \(ago) ago")
        }
        let dose = "\(amount.doseFormatted) \(unit.unitDisplay(for: amount))"
        return String(localized: "with \(title) \(dose) · \(ago) ago")
    }
}
