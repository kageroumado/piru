import Foundation

/// Who the first run is talking to, read from its answers: what they log, which
/// catalog, whether they share, and which look they picked. It decides the demo
/// journal's contents, which tour steps run, and which screens the tour opens.
nonisolated struct OnboardingAudienceProfile: Equatable, Sendable {
    /// The demo journal a person is shown: the closest of five to what they log.
    enum Persona: String, CaseIterable, Sendable {
        /// Daily prescription meds: a stimulant in the morning, coffee beside it.
        case dailyMeds
        /// Supplements and nootropics, or the dark instrument look with meds.
        case biohacker
        /// Hormones without other medication.
        case hrt
        /// Coffee, tea and drinks, nothing else.
        case drinks
        /// Everything Else in the full catalog.
        case explorer
    }

    /// The two looks the first run offers.
    enum Look: String, CaseIterable, Identifiable, Sendable {
        /// The Piru skin, following the system's light or dark.
        case classic
        /// The Graphite skin, always dark.
        case instrument

        var id: String {
            rawValue
        }

        var skin: Skin {
            switch self {
            case .classic: .piru
            case .instrument: .graphite
            }
        }

        var colorScheme: SkinColorScheme {
            switch self {
            case .classic: .system
            case .instrument: .dark
            }
        }
    }

    let kinds: Set<LogKind>
    let libraryMode: LibraryMode
    let sharesSessions: Bool
    let look: Look

    /// The closest demo journal, by the first rule that matches: hormones
    /// without medication; drinks alone; Everything Else in the full catalog;
    /// supplements without medication, or the instrument look; else daily meds.
    var persona: Persona {
        if kinds.contains(.hormones), !kinds.contains(.medication) { return .hrt }
        if !kinds.isEmpty, kinds.isSubset(of: [.drinks, .hotDrinks]) { return .drinks }
        if libraryMode == .full, kinds.contains(.everythingElse) { return .explorer }
        if look == .instrument || (kinds.contains(.supplements) && !kinds.contains(.medication)) { return .biohacker }
        return .dailyMeds
    }

    /// Whether Inventory belongs in the tour and stays the dock's first
    /// shortcut: something that comes in a box or a bottle is logged.
    var usesInventory: Bool {
        !kinds.isDisjoint(with: [.medication, .supplements, .hormones, .everythingElse])
    }

    /// Whether something logged here comes in a box the scanner reads.
    /// Hormones come in vials and patches.
    var logsBoxedMeds: Bool {
        !kinds.isDisjoint(with: [.medication, .supplements])
    }

    /// The canonical substance the tour stages in the quick log.
    var quickLogSubstance: String {
        switch persona {
        case .dailyMeds: "Acetaminophen"
        case .biohacker: "Caffeine"
        case .hrt: "Progesterone"
        case .drinks: kinds.contains(.drinks) ? "Alcohol" : "Caffeine"
        case .explorer: "Caffeine"
        }
    }

    /// The canonical substance the tour searches for on the Search tab: one the
    /// demo journal holds, so both the entries and the reference come up.
    var searchSubstance: String {
        switch persona {
        case .dailyMeds: "Methylphenidate"
        case .biohacker: "Lisdexamfetamine"
        case .hrt: "Estradiol"
        case .drinks: kinds.contains(.drinks) ? "Alcohol" : "Caffeine"
        case .explorer: "Caffeine"
        }
    }

    /// The Insights screen the tour opens.
    var heroInsight: PushRoute {
        switch persona {
        case .dailyMeds: .diaryReview
        case .biohacker: .insight(.effectInsights)
        case .hrt: .insight(.hormoneLevels)
        case .drinks, .explorer: .insightGroup(.inYourBody)
        }
    }

    /// Whether the person picked categories that are taken on a schedule, so
    /// the first run offers to set one up once the demo ends.
    var schedulesMeds: Bool {
        !kinds.isDisjoint(with: [.medication, .hormones, .supplements])
    }

    /// The category My Meds setup opens on after the demo: Medication, then
    /// Hormones, then Supplements.
    var setupKind: LogKind? {
        [LogKind.medication, .hormones, .supplements].first { kinds.contains($0) }
    }

    // MARK: - Replay

    private enum Keys {
        static let kinds = "onboardingAudience.kinds"
        static let sharesSessions = "onboardingAudience.sharesSessions"
    }

    /// Keeps what the first run was told for Settings ▸ Replay Tour. The
    /// catalog and the look are read back from the app as it is then.
    static func remember(_ profile: Self, in defaults: UserDefaults = .standard) {
        defaults.set(profile.kinds.map(\.rawValue).sorted(), forKey: Keys.kinds)
        defaults.set(profile.sharesSessions, forKey: Keys.sharesSessions)
    }

    /// The audience a replayed tour is for: what the first run was told, the
    /// catalog in use, and the look worn. A journal begun before the tour kept
    /// nothing, and replays as daily meds.
    @MainActor
    static func remembered(in defaults: UserDefaults = .standard) -> Self {
        let kinds = Set((defaults.stringArray(forKey: Keys.kinds) ?? []).compactMap(LogKind.init(rawValue:)))
        return Self(
            kinds: kinds.isEmpty ? [.medication] : kinds,
            libraryMode: UserProfileStore.shared.libraryMode,
            sharesSessions: defaults.bool(forKey: Keys.sharesSessions),
            look: SkinStore.shared.current == .graphite ? .instrument : .classic,
        )
    }
}
