import Foundation

// The keys the widgets, the Live Activity or the intents read beside the app. Their types
// live in `Shared/` too. A key only the app reads belongs in `Piru/Defaults/AppDefaults.swift`.

extension Skin: DefaultsValue {}
extension SkinColorScheme: DefaultsValue {}
extension AppLanguage: DefaultsValue {}
extension TimelineCurveHeight: DefaultsValue {}
extension JournalLens: ChoiceValue {}

// MARK: - Journal

nonisolated extension DefaultsKey {
    /// The profile of the user's own journal that the app and the widgets open; absent for
    /// the owner.
    static var activeProfileID: DefaultsKey<String?> {
        .init("activeProfileID", default: nil, in: .appGroup)
    }

    /// The hour (0–12) at which one journal day ends and the next begins, read through
    /// `Calendar.sessionDayBoundaryHour`, which treats anything outside 0…12 as 4.
    static var dayBoundaryHour: DefaultsKey<Int> {
        .init("dayBoundaryHour", default: 4, in: .appGroup)
    }

    /// A count of commits the widget's Take button made to the journal, which the app
    /// compares on return to refresh its screens.
    static var outsideDoseWrites: DefaultsKey<Int> {
        .init("outsideDoseWrites", default: 0, in: .appGroup)
    }

    /// JSON of combination products to the med name and lead substance they log as,
    /// written by `CustomSubstanceStore` and read by `MedSchedule.productMeds` in the widgets.
    /// A JSON string because Android's `UserDefaults` stores no dictionaries.
    static var productMeds: DefaultsKey<String?> {
        .init("piru.productMeds.v1", default: nil, in: .appGroup)
    }

    /// Lowercased canonical substance name → the user's display name, written by
    /// `CustomSubstanceStore` for the Home Screen widgets.
    static var substanceDisplayNames: DefaultsKey<[String: String]> {
        .init("piru.substanceDisplayNames.v1", default: [:], in: .appGroup)
    }
}

// MARK: - Language

nonisolated extension DefaultsKey {
    /// The app's language choice mirrored into the App Group, which the widgets and the
    /// Live Activity apply before drawing any text; absent follows the system.
    static var appLanguage: DefaultsKey<AppLanguage?> {
        .init("appLanguage", default: nil, in: .appGroup)
    }

    /// The app's own language list, which Foundation reads at launch and iOS's per-app
    /// language page also edits; absent follows the device. Read from the persistent
    /// domain alone, never through the argument or global domains.
    static var appleLanguages: DefaultsKey<[String]?> {
        .init("AppleLanguages", default: nil)
    }
}

// MARK: - Timeline graphs

nonisolated extension DefaultsKey {
    /// Whether redoses of one substance stack into one curve on the timeline, the session
    /// graphs and the Live Activity.
    static var stackRedoses: DefaultsKey<Bool> {
        .init("stackRedoses", default: true, in: .appGroup)
    }

    /// How tall the session graphs draw each curve: by dose strength, or each
    /// substance to its own peak.
    static var sessionCurveHeight: DefaultsKey<TimelineCurveHeight> {
        .init("sessionCurveHeight", default: .doseStrength, in: .appGroup)
    }

    /// Whether a busy session graph splits into one lane per substance.
    static var stackedLanesEnabled: DefaultsKey<Bool> {
        .init("stackedLanesEnabled", default: LaneModeDefaults.enabledDefault, in: .appGroup)
    }

    /// How many substances a session graph needs before it splits into lanes, within
    /// `LaneModeDefaults.thresholdRange`.
    static var laneModeThreshold: DefaultsKey<Int> {
        .init("laneModeThreshold", default: LaneModeDefaults.thresholdDefault, in: .appGroup)
    }

    /// Whether the session detail shows its graph at the taller, expanded height.
    static var sessionGraphEnlarged: DefaultsKey<Bool> {
        .init("sessionGraphEnlarged", default: SessionGraphDefaults.enlargedDefault, in: .appGroup)
    }

    /// Whether a shared session's graph draws the other people's curves beside the owner's.
    static var sessionGraphEveryone: DefaultsKey<Bool> {
        .init("sessionGraphEveryone", default: SessionGraphDefaults.everyoneDefault, in: .appGroup)
    }
}

// MARK: - Skins

nonisolated extension DefaultsKey {
    /// The skin the person chose; `Skin.current` reads a shelved or unowned one as the
    /// default.
    static var skin: DefaultsKey<Skin?> {
        .init("skin", default: nil, in: .appGroup)
    }

    /// The skin product IDs this person owns, mirrored from StoreKit for the extensions.
    static var skinOwnedProducts: DefaultsKey<[String]> {
        .init("skinOwnedProducts", default: [], in: .appGroup)
    }

    /// Whether Piru Pro is open here, mirrored by the app so the extensions can draw a Pro skin.
    static var proOpen: DefaultsKey<Bool> {
        .init("proOpen", default: false, in: .appGroup)
    }

    /// Whether the skin follows the system appearance or forces light or dark.
    static var skinColorScheme: DefaultsKey<SkinColorScheme> {
        .init("skinColorScheme", default: SkinDefaults.colorSchemeDefault, in: .appGroup)
    }

    /// Whether the skin's decorations are drawn.
    static var skinDecorations: DefaultsKey<Bool> {
        .init("skinDecorations", default: SkinDefaults.decorationsDefault, in: .appGroup)
    }

    /// The Kaleidoscope skin's tint settings, as JSON of `KaleidoscopeSettings`.
    static var skinKaleidoscope: DefaultsKey<Data?> {
        .init("skinKaleidoscope", default: nil, in: .appGroup)
    }

    /// What Piru wears in the wardrobe, as JSON of `Outfit`: pieces, colors, capsule,
    /// scenery and saved outfits.
    static var piruOutfit: DefaultsKey<Data?> {
        .init("piruOutfit", default: nil, in: .appGroup)
    }

    /// The encoded outfit the widget's Piru pictures were last drawn for, so launch redraws
    /// them only when it changed.
    static var mascotWidgetStamp: DefaultsKey<Data?> {
        .init("mascotWidgetStamp", default: nil, in: .appGroup)
    }
}

// MARK: - Privacy

nonisolated extension DefaultsKey {
    /// Whether App Lock is on, mirroring the passcode's presence in the Keychain for the
    /// targets and launch paths that can't read it.
    static var appLockEnabled: DefaultsKey<Bool> {
        .init("privacy.appLock.enabled", default: false, in: .appGroup)
    }

    /// Whether every store uses complete file protection (Seal When iPhone Locks), which
    /// also forces hidden details outside the app.
    static var sealsWhenLocked: DefaultsKey<Bool> {
        .init("privacy.sealsWhenLocked", default: false, in: .appGroup)
    }
}

nonisolated extension ChoiceKey {
    /// Which journal the device shows, the user's own or the decoy, kept in the device-only
    /// file alone. An unreadable file or an unknown value reads as the decoy, which
    /// `PrivacySettings` decides; this key reads only what is stored.
    static var privacyLens: ChoiceKey<JournalLens?> {
        .init("privacy.lens", default: nil)
    }

    /// The decoy journal's open profile, kept in the device-only file under the name
    /// `activeProfileID` has in the App Group, where the user's own journal's is kept.
    static var deviceOnlyActiveProfileID: ChoiceKey<String?> {
        .init("activeProfileID", default: nil)
    }

    /// Set in a fresh device-only file that replaced one that did not decode, until a
    /// passcode says which journal shows.
    static var deviceOnlyChoicesLost: ChoiceKey<Bool> {
        .init("deviceOnly.choicesLost", default: false)
    }

    /// Whether notifications, widgets and the Live Activity show only "Piru" and a time,
    /// kept once per journal. Absent follows App Lock; Seal When iPhone Locks forces it on.
    static var hidesDetails: ChoiceKey<Bool?> {
        .init("privacy.hidesDetails", default: nil)
    }

    /// Whether the app-switcher card is blurred, kept once per journal.
    static var blursAppSwitcher: ChoiceKey<Bool> {
        .init("privacy.blursAppSwitcher", default: true)
    }

    /// Whether medication reminders read "Time for your dose" without the medication or
    /// amount, kept once per journal.
    static var hidesReminderNames: ChoiceKey<Bool> {
        .init("privacy.hidesReminderNames", default: false)
    }
}
