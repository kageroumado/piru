import Foundation
import Testing
@testable import Piru

@Suite("Settings search index")
@MainActor
struct SettingsSearchTests {
    private let defaultEntries = SettingsSearchIndex.entries()

    @Test
    func `empty or whitespace query returns no matches`() {
        #expect(SettingsSearchIndex.matches(query: "", in: defaultEntries).isEmpty)
        #expect(SettingsSearchIndex.matches(query: "   \n ", in: defaultEntries).isEmpty)
    }

    @Test
    func `common setting keywords resolve to the right destinations`() {
        let expectations: [(query: String, target: SettingsSearchTarget)] = [
            ("backup", .screen(.devicesBackup)),
            ("sync", .screen(.devicesBackup)),
            ("export", .screen(.devicesBackup)),
            ("import", .screen(.devicesBackup)),
            ("health", .screen(.yourBody)),
            ("language", .language),
            ("theme", .skins),
            ("skin", .skins),
            ("lock", .screen(.privacy)),
            ("notifications", .screen(.notifications)),
            ("muted", .screen(.mutedInteractions)),
            ("units", .screen(.journal)),
        ]

        for (query, expected) in expectations {
            let results = SettingsSearchIndex.matches(query: query, in: defaultEntries)
            #expect(
                results.contains { $0.target == expected },
                "Query \"\(query)\" did not match expected target \(expected)",
            )
        }
    }

    @Test
    func `1.20 setting keywords resolve to Your Body, Notifications, Journal, Timeline, and Devices & Backup`() {
        let expectations: [(query: String, target: SettingsSearchTarget)] = [
            // Your Body (sleep schedule, horizon, and pharmacogenetics)
            ("bedtime", .screen(.yourBody)),
            ("wake", .screen(.yourBody)),
            ("wake time", .screen(.yourBody)),
            ("sleep", .screen(.yourBody)),
            ("sleep schedule", .screen(.yourBody)),
            ("sleep horizon", .screen(.yourBody)),
            ("cyp2d6", .screen(.yourBody)),
            ("cyp2c19", .screen(.yourBody)),
            ("cyp2c9", .screen(.yourBody)),
            ("pharmacogenetics", .screen(.yourBody)),
            ("genetics", .screen(.yourBody)),
            ("metabolizer", .screen(.yourBody)),
            // Notifications (AlarmKit)
            ("alarm", .screen(.notifications)),
            ("alarms", .screen(.notifications)),
            ("alarmkit", .screen(.notifications)),
            ("ring", .screen(.notifications)),
            // Journal (hidden classes, milder active interactions, over time)
            ("hide", .screen(.journal)),
            // Timeline (hidden timelines, curves, zoom)
            ("hide from timelines", .screen(.timeline)),
            ("curves", .screen(.timeline)),
            ("zoom", .screen(.timeline)),
            ("milder", .screen(.journal)),
            ("active interactions", .screen(.journal)),
            ("over time", .screen(.journal)),
            // Devices & Backup (self-hosted server / WebDAV)
            ("server", .screen(.devicesBackup)),
            ("webdav", .screen(.devicesBackup)),
            ("nextcloud", .screen(.devicesBackup)),
            ("nas", .screen(.devicesBackup)),
            ("own server", .screen(.devicesBackup)),
            // Piru Pro
            ("pro", .piruPro),
            ("piru pro", .piruPro),
            ("subscription", .piruPro),
            ("upgrade", .piruPro),
            ("forever", .piruPro),
            ("lifetime", .piruPro),
            ("trial", .piruPro),
            ("billing", .piruPro),
            ("restore", .piruPro),
            ("club", .piruPro),
        ]

        for (query, expected) in expectations {
            let results = SettingsSearchIndex.matches(query: query, in: defaultEntries)
            #expect(
                results.contains { $0.target == expected },
                "Query \"\(query)\" did not match expected target \(expected)",
            )
        }
    }

    @Test
    func `multi-token and case-insensitive queries match across title and keywords`() {
        let backup = SettingsSearchIndex.matches(query: "ICLOUD backup", in: defaultEntries)
        #expect(backup.first?.target == .screen(.devicesBackup))

        let quiet = SettingsSearchIndex.matches(query: "quiet hours", in: defaultEntries)
        #expect(quiet.first?.target == .screen(.notifications))

        let health = SettingsSearchIndex.matches(query: "apple health", in: defaultEntries)
        #expect(health.first?.target == .screen(.yourBody))
    }

    @Test
    func `visibility flags exclude unavailable settings`() {
        let androidEntries = SettingsSearchIndex.entries(
            showsPiruPro: false,
            showsLanguage: false,
            showsEnglishSubstanceNames: false,
            showsSkins: false,
            usesSharingInsteadOfProfiles: true,
            showsOwnRecords: false,
        )

        #expect(SettingsSearchIndex.matches(query: "piru pro", in: androidEntries).isEmpty)
        #expect(SettingsSearchIndex.matches(query: "subscription", in: androidEntries).isEmpty)
        #expect(SettingsSearchIndex.matches(query: "language", in: androidEntries).isEmpty)
        #expect(SettingsSearchIndex.matches(query: "skin", in: androidEntries).isEmpty)
        #expect(SettingsSearchIndex.matches(query: "backup", in: androidEntries).isEmpty)
        #expect(SettingsSearchIndex.matches(query: "muted", in: androidEntries).isEmpty)

        let sharing = SettingsSearchIndex.matches(query: "sharing", in: androidEntries)
        #expect(sharing.first?.target == .screen(.sharing))

        let iosEntries = SettingsSearchIndex.entries(showsAppIcons: true)
        #expect(SettingsSearchIndex.matches(query: "app icon", in: iosEntries).first?.target == .appIcons)
        #expect(SettingsSearchIndex.matches(query: "icon", in: iosEntries).contains { $0.target == .appIcons })
        #expect(SettingsSearchIndex.matches(query: "app icon", in: androidEntries).isEmpty)
    }
}
