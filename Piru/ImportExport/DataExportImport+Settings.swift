import Foundation

// MARK: - Import mode

/// How an import treats what the importing install already has.
nonisolated enum ImportMode: Equatable, Sendable {
    /// Add what is missing; never overwrite a choice made on this install.
    case merge
    /// The store was just emptied: restore the file exactly, settings included.
    case replace
}

// MARK: - Exported settings

/// Which `UserDefaults` suite a setting lives in.
nonisolated enum SettingsDomain: String, Sendable {
    case standard
    case appGroup
}

/// A setting's stored type, so export reads it with the matching getter and
/// import writes back the same type the app's readers expect.
nonisolated enum SettingKind: Sendable {
    case bool
    case int
    case double
    case string
    case strings
    case data
}

nonisolated struct ExportedSetting: Sendable {
    /// The key in an exported file: the registry key's stored name, the owner's copy of
    /// it when the key is kept per profile.
    let key: String
    let domain: SettingsDomain
    let kind: SettingKind
    /// Kept once per profile: the export carries the open journal's value.
    let perProfile: Bool

    /// The setting stored under `defaultsKey`, in the key's own suite. `kind` names the
    /// getter an export reads it with and the type an import writes back.
    init(_ defaultsKey: DefaultsKey<some DefaultsValue>, kind: SettingKind, perProfile: Bool = false) {
        key = defaultsKey.name
        domain = switch defaultsKey.suite {
        case .standard: .standard
        case .appGroup: .appGroup
        }
        self.kind = kind
        self.perProfile = perProfile
    }

    /// The key in `UserDefaults`, for the profile whose journal is open.
    var storedKey: String {
        perProfile ? ProfileScope.key(key) : key
    }

    /// The device-only file that keeps the open journal's copy in place of `defaults`, and
    /// its name there, for a key kept per profile while a profile the user's own journal does
    /// not list is open (``ProfileScope/deviceOnlyStore(for:beside:)``).
    func deviceOnlyPlace(beside defaults: UserDefaults) -> (store: DeviceOnlyDefaults, name: String)? {
        let id = ProfileScope.currentID
        guard perProfile, !ProfileRegistry.isOwner(id),
              let store = ProfileScope.deviceOnlyStore(for: id, beside: defaults) else { return nil }
        let suite: DefaultsSuite = switch domain {
        case .standard: .standard
        case .appGroup: .appGroup
        }
        return (store, ProfileScope.deviceOnlyName(storedKey, in: suite))
    }
}

/// The one list of `UserDefaults` keys a Piru-native export carries: choices
/// the person made about how the app looks, logs and models. Everything else
/// in `UserDefaults` stays on the device, and `ExportCoverageTests` fails on a
/// key found in the source that is in neither this list nor its excluded list.
///
/// Not exported, by design:
/// - caches and derived mirrors (`doseLogStoreGeneration`,
///   `piru.substanceDisplayNames.v1`, `piru.productMeds.v1`, the `notification*` mirrors of
///   ``NotificationPreferences``, `quickLogManifest`, `watchDosePayload`);
/// - migration and launch-pass bookkeeping (`psid.*`, `ester.*`,
///   `didRepairOverlongSessionsV2`, `piru.sourceOrderMigrationVersion`,
///   `journalResetGeneration`, `journalResetDate`, launch-pass tokens);
/// - onboarding, prompt and hint flags and counters (`hasCompletedOnboarding`,
///   `discordPrompt*`, `skinsPickerSeen`, `didOfferSessionVitals`,
///   `checkInOfferDeclines`, `appLaunchCount`, update-notice seen flags,
///   `myMedsMissedNoticeDismissedDays`);
/// - `skinOwnedProducts`, which StoreKit re-establishes on the new install;
/// - backup state (`backup.*`), which describes this device's backup;
/// - navigation state (`AppNavigator.selectedTab`) and debug launch arguments.
enum ExportedSettings {
    static let all: [ExportedSetting] = appGroup + standard

    static let appGroup: [ExportedSetting] = [
        .init(.skin, kind: .string),
        .init(.skinColorScheme, kind: .string),
        .init(.skinDecorations, kind: .bool),
        .init(.skinKaleidoscope, kind: .data),
        .init(.piruOutfit, kind: .data),
        .init(.dockShortcuts, kind: .data),
        .init(.dockLabels, kind: .data),
        .init(.stackRedoses, kind: .bool),
        .init(.sessionCurveHeight, kind: .string),
        .init(.showSessionVitals, kind: .bool),
        .init(.checkInEverySession, kind: .bool),
        .init(.checkOnFriends, kind: .bool),
        .init(.timelineZoom, kind: .double),
        .init(.timelineCompression, kind: .bool),
        .init(.timelinePKCurves, kind: .bool),
        .init(.timelineCurveScale, kind: .string),
        .init(.timelineShowsAxis, kind: .bool),
        .init(.timelineBubbleStyle, kind: .string),
        .init(.journalGrouping, kind: .string),
        .init(.journalGroupKey, kind: .string),
        .init(.dayBoundaryHour, kind: .int),
        .init(.journalHidesSupplements, kind: .bool),
        .init(.journalHidesMeds, kind: .bool),
        .init(.timelineHiddenSubstances, kind: .string),
        .init(.stackedLanesEnabled, kind: .bool),
        .init(.laneModeThreshold, kind: .int),
        .init(.sessionGraphEnlarged, kind: .bool),
        .init(.sessionGraphEveryone, kind: .bool),
        .init(.doseTimeOffsetChoices, kind: .string),
        .init(.doseTimeDurationChoices, kind: .string),
        .init(.warnMilderActiveInteractions, kind: .bool),
        .init(.searchHistory, kind: .data, perProfile: true),
    ]

    static let standard: [ExportedSetting] = [
        .init(.skinsGridLayout, kind: .string),
        .init(.togetherQuestionEnabled, kind: .bool),
        .init(.injectionLevelsPersonalMultiplier, kind: .double),
        .init(.injectionLevelsAutoCalibrate, kind: .bool),
        .init(.injectionLevelsFitRates, kind: .bool),
        .init(.injectionLevelsVolumeConcentration("estradiol"), kind: .double),
        .init(.injectionLevelsVolumeConcentration("testosterone"), kind: .double),
        .init(.quickLogFixedOrder, kind: .bool),
        .init(.tabLayout, kind: .strings),
        .init(.tabNames, kind: .data),
        .init(.quickLogSuppressedRecents, kind: .strings),
        .init(.alcoholEditorByDrink, kind: .bool),
        .init(.caffeineEditorByVolume, kind: .bool),
        .init(.esterEditorByVolume, kind: .bool),
        .init(.byVolumePreferredVolumeUnit, kind: .string),
        .init(.liveActivityEnabled, kind: .bool),
        .init(.medAlarmSound, kind: .string),
        .init(.substanceNamesInEnglish, kind: .bool),
        .init(.adherenceSplitsDay, kind: .bool),
        .init(.diaryGoal, kind: .int),
        .init(.diaryQuestions, kind: .string),
        .init(.piruInJournal, kind: .bool),
        .init(.inventorySort, kind: .string),
        .init(.inventoryGrouped, kind: .bool),
        .init(.inventoryCollapsedCategories, kind: .strings),
        .init(.inventoryCategoryOrder, kind: .strings),
        .init(.usageSectionExpanded("coUse", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("doseLevels", expandedByDefault: false), kind: .bool),
        .init(.usageSectionExpanded("routes", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("hourRows", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("runs", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("dayStack", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("tags", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("meals", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("places", expandedByDefault: true), kind: .bool),
        .init(.usageSectionExpanded("sites", expandedByDefault: true), kind: .bool),
        .init(.usageSectionOrder, kind: .strings),
        .init(.usageSectionsHidden, kind: .strings),
        .init(.arcadeBestScore, kind: .int),
    ]
}

// MARK: - Wire types

/// One setting's value, tagged with its type: `{"bool": true}`,
/// `{"strings": ["a"]}`, `{"data": "<base64>"}`.
nonisolated enum PiruSettingValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case strings([String])
    case data(Data)

    private enum CodingKeys: String, CodingKey {
        case bool
        case int
        case double
        case string
        case strings
        case data
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try c.decodeIfPresent(Bool.self, forKey: .bool) {
            self = .bool(v)
        } else if let v = try c.decodeIfPresent(Int.self, forKey: .int) {
            self = .int(v)
        } else if let v = try c.decodeIfPresent(Double.self, forKey: .double) {
            self = .double(v)
        } else if let v = try c.decodeIfPresent(String.self, forKey: .string) {
            self = .string(v)
        } else if let v = try c.decodeIfPresent([String].self, forKey: .strings) {
            self = .strings(v)
        } else if let v = try c.decodeIfPresent(Data.self, forKey: .data) {
            self = .data(v)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "Unknown setting value type"))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .bool(v): try c.encode(v, forKey: .bool)
        case let .int(v): try c.encode(v, forKey: .int)
        case let .double(v): try c.encode(v, forKey: .double)
        case let .string(v): try c.encode(v, forKey: .string)
        case let .strings(v): try c.encode(v, forKey: .strings)
        case let .data(v): try c.encode(v, forKey: .data)
        }
    }

    var object: Any {
        switch self {
        case let .bool(v): v
        case let .int(v): v
        case let .double(v): v
        case let .string(v): v
        case let .strings(v): v
        case let .data(v): v
        }
    }
}

/// One data source's rank and switch in the user's source priority.
nonisolated struct PiruSourcePreferenceData: Codable, Equatable, Sendable {
    var slug: String
    var priority: Int
    var enabled: Bool
}

/// The settings section of a Piru-native file.
nonisolated struct PiruSettingsData: Codable, Equatable, Sendable {
    /// Keyed by domain, then key. Every key in ``ExportedSettings`` is written;
    /// `null` means it was unset on the exporting install. A key the exporting
    /// build did not know is absent, which an import leaves alone.
    var standard: [String: PiruSettingValue?]
    var appGroup: [String: PiruSettingValue?]
    /// The full source-priority table, or `nil` when none could be read.
    var sourcePreferences: [PiruSourcePreferenceData]?

    private enum CodingKeys: String, CodingKey {
        case standard
        case appGroup
        case sourcePreferences
    }

    init(standard: [String: PiruSettingValue?], appGroup: [String: PiruSettingValue?], sourcePreferences: [PiruSourcePreferenceData]?) {
        self.standard = standard
        self.appGroup = appGroup
        self.sourcePreferences = sourcePreferences
    }

    /// Hand-written because the synthesized coding drops the `null` entries a
    /// `[String: T?]` needs to say "unset".
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        standard = try Self.decodeValues(c, .standard)
        appGroup = try Self.decodeValues(c, .appGroup)
        sourcePreferences = try c.decodeIfPresent([PiruSourcePreferenceData].self, forKey: .sourcePreferences)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try Self.encodeValues(standard, into: &c, .standard)
        try Self.encodeValues(appGroup, into: &c, .appGroup)
        try c.encodeIfPresent(sourcePreferences, forKey: .sourcePreferences)
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? {
            nil
        }

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue _: Int) {
            nil
        }
    }

    private static func decodeValues(
        _ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys,
    ) throws -> [String: PiruSettingValue?] {
        guard c.contains(key) else { return [:] }
        let nested = try c.nestedContainer(keyedBy: Key.self, forKey: key)
        var values: [String: PiruSettingValue?] = [:]
        for k in nested.allKeys {
            if try nested.decodeNil(forKey: k) {
                values.updateValue(nil, forKey: k.stringValue)
            } else {
                values[k.stringValue] = try nested.decode(PiruSettingValue.self, forKey: k)
            }
        }
        return values
    }

    private static func encodeValues(
        _ values: [String: PiruSettingValue?], into c: inout KeyedEncodingContainer<CodingKeys>, _ key: CodingKeys,
    ) throws {
        var nested = c.nestedContainer(keyedBy: Key.self, forKey: key)
        for (k, value) in values {
            if let value {
                try nested.encode(value, forKey: Key(stringValue: k))
            } else {
                try nested.encodeNil(forKey: Key(stringValue: k))
            }
        }
    }
}

// MARK: - Export / import

extension DataExportImport {
    /// Where settings are read from and written to. Tests pass scratch suites
    /// and an isolated ``SubstanceStore``.
    struct SettingsScope {
        var standard: UserDefaults
        var appGroup: UserDefaults
        var sources: SubstanceStore?

        static var live: SettingsScope {
            SettingsScope(
                standard: .standard,
                appGroup: UserDefaults(suiteName: AppIdentity.appGroup) ?? .standard,
                sources: .shared,
            )
        }

        func defaults(_ domain: SettingsDomain) -> UserDefaults {
            switch domain {
            case .standard: standard
            case .appGroup: appGroup
            }
        }
    }

    static func exportSettings(from scope: SettingsScope) -> PiruSettingsData {
        func values(_ domain: SettingsDomain) -> [String: PiruSettingValue?] {
            let defaults = scope.defaults(domain)
            var result: [String: PiruSettingValue?] = [:]
            for setting in ExportedSettings.all where setting.domain == domain {
                result.updateValue(read(setting, from: defaults), forKey: setting.key)
            }
            return result
        }
        return PiruSettingsData(
            standard: values(.standard),
            appGroup: values(.appGroup),
            sourcePreferences: scope.sources?.sourcePreferences().map {
                PiruSourcePreferenceData(slug: $0.slug, priority: $0.priority, enabled: $0.enabled)
            },
        )
    }

    /// The source priority a Piru file carries at its top level, where an
    /// import reads app preferences from; empty for any other file and for one
    /// without the table.
    nonisolated static func sourcePreferences(in data: Data) -> [SubstanceStore.SourcePreference] {
        guard case .piruNative = try? classify(data),
              let file = try? JSONDecoder().decode(PiruFile.self, from: data) else { return [] }
        return sourcePreferences(of: file)
    }

    /// The source priority a Piru file carries.
    nonisolated static func sourcePreferences(of file: PiruFile) -> [SubstanceStore.SourcePreference] {
        (file.settings?.sourcePreferences ?? [])
            .map { SubstanceStore.SourcePreference(slug: $0.slug, priority: $0.priority, enabled: $0.enabled) }
    }

    /// Whether importing `table` could leave `sources` different. A merge takes
    /// it only over an untouched table and a replace over any table
    /// (``applySettings(_:mode:to:)``), so `mayReplace` counts a file the
    /// Merge or Replace question will be asked about. Each source the file
    /// does not name keeps its own rank and state
    /// (``SubstanceStore/restoreSourcePreferences(_:)``).
    static func sourcePriority(
        of sources: SubstanceStore = .shared, changedBy table: [SubstanceStore.SourcePreference], mayReplace: Bool = false,
    ) -> Bool {
        guard mayReplace || sources.sourcePreferencesAreDefault() else { return false }
        let current = sources.sourcePreferences()
        let named = Dictionary(table.map { ($0.slug, $0) }, uniquingKeysWith: { _, last in last })
        return current.map { named[$0.slug] ?? $0 } != current
    }

    /// Applies an exported settings section. A replace restores every listed
    /// key the file carries, removing the ones it records as unset, and takes
    /// the file's source priority. A merge only fills keys this install has
    /// never set, and takes the file's source priority only while this
    /// install's is still the bundled default — the same "never overwrite a
    /// choice made here" rule the store rows follow. Keys outside
    /// ``ExportedSettings`` are ignored whatever the file says.
    static func applySettings(_ settings: PiruSettingsData, mode: ImportMode, to scope: SettingsScope) {
        for setting in ExportedSettings.all {
            let defaults = scope.defaults(setting.domain)
            let fileValues = setting.domain == .standard ? settings.standard : settings.appGroup
            guard let entry = fileValues[setting.key] else { continue }
            if let place = setting.deviceOnlyPlace(beside: defaults) {
                if mode == .merge, place.store.object(forKey: place.name) != nil { continue }
                if let value = entry, value.matches(setting.kind) {
                    place.store.setPropertyList(value.object, forKey: place.name)
                } else if entry == nil, mode == .replace {
                    place.store.setPropertyList(nil, forKey: place.name)
                }
                continue
            }
            if mode == .merge, defaults.object(forKey: setting.storedKey) != nil { continue }
            if case let .strings(strings)? = entry, setting.kind == .strings {
                // Typed, so Android's `set(_: [String], forKey:)` stores it; as `Any` it is dropped.
                defaults.set(strings, forKey: setting.storedKey)
            } else if let value = entry, value.matches(setting.kind) {
                defaults.set(value.object, forKey: setting.storedKey)
            } else if entry == nil, mode == .replace {
                defaults.removeObject(forKey: setting.storedKey)
            }
        }
        if let sources = scope.sources, let preferences = settings.sourcePreferences,
           mode == .replace || sources.sourcePreferencesAreDefault() {
            sources.restoreSourcePreferences(preferences.map {
                SubstanceStore.SourcePreference(slug: $0.slug, priority: $0.priority, enabled: $0.enabled)
            })
        }
    }

    private static func read(_ setting: ExportedSetting, from defaults: UserDefaults) -> PiruSettingValue? {
        if let place = setting.deviceOnlyPlace(beside: defaults) {
            return PiruSettingValue(propertyList: place.store.object(forKey: place.name), as: setting.kind)
        }
        guard defaults.object(forKey: setting.storedKey) != nil else { return nil }
        switch setting.kind {
        case .bool: return .bool(defaults.bool(forKey: setting.storedKey))
        case .int: return .int(defaults.integer(forKey: setting.storedKey))
        case .double: return .double(defaults.double(forKey: setting.storedKey))
        case .string: return defaults.string(forKey: setting.storedKey).map(PiruSettingValue.string)
        case .strings: return defaults.stringArray(forKey: setting.storedKey).map(PiruSettingValue.strings)
        case .data: return defaults.data(forKey: setting.storedKey).map(PiruSettingValue.data)
        }
    }
}

private extension PiruSettingValue {
    /// A value kept in a device-only file, read as `kind`; `nil` when there is none of it.
    init?(propertyList: Any?, as kind: SettingKind) {
        let value: Self? = switch kind {
        case .bool: Bool(propertyList: propertyList).map(Self.bool)
        case .int: Int(propertyList: propertyList).map(Self.int)
        case .double: Double(propertyList: propertyList).map(Self.double)
        case .string: String(propertyList: propertyList).map(Self.string)
        case .strings: [String](propertyList: propertyList).map(Self.strings)
        case .data: Data(propertyList: propertyList).map(Self.data)
        }
        guard let value else { return nil }
        self = value
    }

    /// Whether the value has the type the key is read as — a hand-edited file
    /// cannot put a string where the app reads a bool.
    func matches(_ kind: SettingKind) -> Bool {
        switch (self, kind) {
        case (.bool, .bool), (.int, .int), (.double, .double), (.string, .string),
             (.strings, .strings), (.data, .data): true
        default: false
        }
    }
}
