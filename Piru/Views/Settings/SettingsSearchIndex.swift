import SwiftUI

/// Destinations reachable from Settings search results.
nonisolated enum SettingsSearchTarget: Hashable, Sendable {
    case piruPro
    case language
    case detailLevel
    case libraryMode
    case englishSubstanceNames
    case menuBar
    case screen(SettingsScreen)
    case skins
    case appIcons
    case community
}

/// One searchable Settings entry carrying its localized title/subtitle plus
/// keywords for nested controls inside each screen.
nonisolated struct SettingsSearchEntry: Identifiable, Sendable {
    let target: SettingsSearchTarget
    /// Base English title so English queries still match when the UI runs in
    /// another locale.
    let baseTitle: String
    let title: LocalizedStringResource
    let subtitle: LocalizedStringResource
    let systemImage: String
    let keywords: [String]
    let ownRecordsOnly: Bool

    var id: SettingsSearchTarget {
        target
    }
}

/// Pure, platform-aware search index and matcher for ``SettingsView``.
nonisolated enum SettingsSearchIndex {
    // swiftlint:disable:next function_body_length
    static func entries(
        showsPiruPro: Bool = true,
        showsLanguage: Bool = true,
        showsEnglishSubstanceNames: Bool = true,
        showsSkins: Bool = true,
        showsAppIcons: Bool = false,
        showsMenuBar: Bool = false,
        showsAgents: Bool = false,
        usesSharingInsteadOfProfiles: Bool = false,
        showsOwnRecords: Bool = true,
    ) -> [SettingsSearchEntry] {
        var list: [SettingsSearchEntry] = []

        if showsPiruPro {
            list.append(.init(
                target: .piruPro,
                baseTitle: "Piru Pro",
                title: "Piru Pro",
                subtitle: "Curves fitted to you, 7-Day Effects, comparisons, and Everything, Forever",
                systemImage: Image.piruProSymbol,
                keywords: [
                    "pro", "piru pro", "subscription", "upgrade", "forever", "lifetime", "trial", "billing", "restore", "club",
                ],
                ownRecordsOnly: false,
            ))
        }

        if showsLanguage {
            list.append(.init(
                target: .language,
                baseTitle: "Language",
                title: "Language",
                subtitle: "App display language and widgets",
                systemImage: "globe",
                keywords: ["language", "locale", "translation", "system", "english", "chinese", "japanese", "french", "spanish", "korean"],
                ownRecordsOnly: false,
            ))
        }

        list.append(.init(
            target: .detailLevel,
            baseTitle: "Detail Level",
            title: "Detail Level",
            subtitle: "Pharmacology depth on substance pages and Tolerance",
            systemImage: "slider.horizontal.3",
            keywords: ["detail", "level", "pharmacology", "casual", "curious", "pharmacologist", "disclosure", "tier", "tolerance"],
            ownRecordsOnly: false,
        ))

        list.append(.init(
            target: .libraryMode,
            baseTitle: "Substance Catalog",
            title: "Substance Catalog",
            subtitle: "Switch between Full catalog and Medical mode",
            systemImage: "books.vertical",
            keywords: ["catalog", "library", "medical", "medicines", "supplements", "brand", "recreational", "research"],
            ownRecordsOnly: false,
        ))

        if showsEnglishSubstanceNames {
            list.append(.init(
                target: .englishSubstanceNames,
                baseTitle: "English Substance Names",
                title: "English Substance Names",
                subtitle: "Show substances by their English names",
                systemImage: "character.book.closed",
                keywords: ["english", "substance", "names", "localized", "translation"],
                ownRecordsOnly: false,
            ))
        }

        if showsMenuBar {
            list.append(.init(
                target: .menuBar,
                baseTitle: "Show Piru in Menu Bar",
                title: "Show Piru in Menu Bar",
                subtitle: "The session's phase in the menu bar, and opening at login",
                systemImage: "menubar.rectangle",
                keywords: ["menu bar", "menubar", "status", "login", "open at login", "startup", "launch", "background", "quit"],
                ownRecordsOnly: false,
            ))
        }

        if showsSkins {
            list.append(.init(
                target: .skins,
                baseTitle: "Skins & Appearance",
                title: "Skins & Appearance",
                subtitle: "Theme, light or dark mode, skins, and decorations",
                systemImage: "paintbrush",
                keywords: ["skin", "skins", "theme", "appearance", "dark", "light", "color", "decorations", "kaleidoscope"],
                ownRecordsOnly: false,
            ))
        }

        if showsAppIcons {
            list.append(.init(
                target: .appIcons,
                baseTitle: "App Icon",
                title: "App Icon",
                subtitle: "Choose an alternate Piru icon for your Home Screen",
                systemImage: "app",
                keywords: [
                    "app icon", "icon", "icons", "home screen", "alternate", "coral", "honey", "mint", "sky",
                    "lilac", "berry", "midnight", "snow",
                ],
                ownRecordsOnly: false,
            ))
        }

        if usesSharingInsteadOfProfiles {
            list.append(.init(
                target: .screen(.sharing),
                baseTitle: "Sharing",
                title: "Sharing",
                subtitle: "People added from their own devices and shared sessions",
                systemImage: "person.2",
                keywords: ["sharing", "people", "friends", "together", "invite", "pair", "sessions"],
                ownRecordsOnly: false,
            ))
        } else {
            list.append(.init(
                target: .screen(.profiles),
                baseTitle: "Profiles",
                title: "Profiles",
                subtitle: "Local profiles and people sharing journals",
                systemImage: "person.crop.circle",
                keywords: ["profiles", "people", "sharing", "friends", "together", "invite", "pair", "sessions", "avatar"],
                ownRecordsOnly: false,
            ))
        }

        list.append(contentsOf: [
            .init(
                target: .screen(.notifications),
                baseTitle: "Notifications",
                title: "Notifications",
                subtitle: "Reminders, follow-ups, phase alerts, Live Activity, and quiet hours",
                systemImage: "bell.badge",
                keywords: [
                    "notifications", "alerts", "reminders", "quiet hours", "follow-up", "hydration",
                    "sleep", "phase", "cumulative", "check-in", "live activity", "low stock", "time sensitive", "pause",
                    "alarm", "alarms", "alarmkit", "ring",
                ],
                ownRecordsOnly: true,
            ),
            .init(
                target: .screen(.mutedInteractions),
                baseTitle: "Muted Interaction Warnings",
                title: "Muted Interaction Warnings",
                subtitle: "Unmute recurring My Meds interaction warning pairs",
                systemImage: "bell.slash",
                keywords: ["muted", "interaction", "interactions", "warnings", "silence", "meds", "pair", "unmute"],
                ownRecordsOnly: true,
            ),
            .init(
                target: .screen(.journal),
                baseTitle: "Journal",
                title: "Journal",
                subtitle: "Day start hour, entry times, hidden classes, and adherence",
                systemImage: "book",
                keywords: [
                    "journal", "day starts", "boundary", "entry times", "supplements", "hidden", "hide",
                    "milder", "active interactions", "over time", "meds", "adherence", "noon", "units",
                ],
                ownRecordsOnly: false,
            ),
            .init(
                target: .screen(.timeline),
                baseTitle: "Timeline",
                title: "Timeline",
                subtitle: "Zoom, curves, hour axis, compact entries, and hidden substances",
                systemImage: "timeline.selection",
                keywords: [
                    "timeline", "zoom", "curves", "effect", "amount in body", "body load", "pk", "width",
                    "axis", "hours", "compact", "compress", "empty time", "gaps", "lanes", "stack", "redoses",
                    "combine", "session graph", "hide from timelines",
                ],
                ownRecordsOnly: false,
            ),
            .init(
                target: .screen(.privacy),
                baseTitle: "Privacy",
                title: "Privacy",
                subtitle: "App Lock, passcode, biometrics, Decoy Journal, and hidden details",
                systemImage: "hand.raised",
                keywords: [
                    "privacy", "lock", "app lock", "passcode", "face id", "touch id", "biometrics",
                    "decoy", "hide details", "blur", "app switcher", "seal", "protect files", "security",
                ],
                ownRecordsOnly: true,
            ),
            .init(
                target: .screen(.devicesBackup),
                baseTitle: "Devices & Backup",
                title: "Devices & Backup",
                subtitle: "iCloud backup, sync, export, import, saved copies, and delete data",
                systemImage: "laptopcomputer.and.iphone",
                keywords: [
                    "devices", "backup", "icloud", "sync", "relay", "server", "webdav", "nextcloud", "nas", "own server",
                    "export", "import", "json", "csv", "spreadsheet", "pdf", "psylog", "restore", "recovery", "snapshots",
                    "storage", "delete", "share server", "public link", "web link", "piruapp", "piru-shares",
                    "journal tools", "duplicates", "fix units", "shift times", "split out", "piru-tools",
                ],
                ownRecordsOnly: true,
            ),
            .init(
                target: .screen(.tabs),
                baseTitle: "Tabs",
                title: "Tabs",
                subtitle: "Reorder, hide, add, or rename tabs in the tab bar",
                systemImage: "dock.rectangle",
                keywords: ["tabs", "tab bar", "layout", "navigation", "pin", "rename", "search tab", "customize"],
                ownRecordsOnly: false,
            ),
            .init(
                target: .screen(.yourBody),
                baseTitle: "Your Body",
                title: "Your Body",
                subtitle: "Body weight, Apple Health, heart data, grapefruit, and alcohol flush",
                systemImage: "scalemass",
                keywords: [
                    "body", "weight", "health", "apple health", "healthkit", "heart rate", "blood pressure",
                    "vitals", "grapefruit", "cyp3a4", "alcohol", "flush", "aldh2", "metabolism", "units", "kg", "lbs",
                    "bedtime", "wake", "wake time", "sleep", "sleep schedule", "sleep horizon",
                    "cyp", "cyp2d6", "cyp2c19", "cyp2c9", "genetics", "pharmacogenetics", "metabolizer", "enzyme",
                ],
                ownRecordsOnly: true,
            ),
            .init(
                target: .screen(.sourcePriority),
                baseTitle: "Source Priority",
                title: "Source Priority",
                subtitle: "Rank substance data sources and browse the bundled database",
                systemImage: "list.number",
                keywords: ["source", "priority", "sources", "database", "sqlite", "substance.wiki", "psychonautwiki", "dailymed", "dose.wiki", "rank"],
                ownRecordsOnly: false,
            ),
            .init(
                target: .community,
                baseTitle: "Community",
                title: "Community",
                subtitle: "Discord, GitHub, and feedback links",
                systemImage: "bubble.left.and.bubble.right.fill",
                keywords: ["community", "discord", "github", "rate", "review", "feedback", "support", "kageroumado"],
                ownRecordsOnly: false,
            ),
            .init(
                target: .screen(.about),
                baseTitle: "About Piru",
                title: "About Piru",
                subtitle: "Disclaimer, data sources, open-source licenses, and privacy",
                systemImage: "info.circle",
                keywords: ["about", "disclaimer", "sources", "licenses", "open source", "ai", "privacy", "version"],
                ownRecordsOnly: false,
            ),
        ])

        if showsAgents {
            list.append(.init(
                target: .screen(.agents),
                baseTitle: "AI & Agents",
                title: "AI & Agents",
                subtitle: "What agents and Shortcuts may read, changes waiting for you, and activity",
                systemImage: "point.3.connected.trianglepath.dotted",
                keywords: [
                    "ai", "agents", "agent", "mcp", "claude", "chatgpt", "llm", "assistant", "token", "shortcuts",
                    "automation", "pause", "approve", "activity", "log", "access",
                ],
                ownRecordsOnly: false,
            ))
        }

        return showsOwnRecords ? list : list.filter { !$0.ownRecordsOnly }
    }

    /// Filters and ranks `entries` against a user search query. Every whitespace-
    /// separated token must appear across the entry's title, subtitle, or keywords.
    static func matches(
        query: String,
        in entries: [SettingsSearchEntry],
        localizedText: (LocalizedStringResource) -> String = { String(localized: $0) },
    ) -> [SettingsSearchEntry] {
        let tokens = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return [] }

        var scored: [(entry: SettingsSearchEntry, score: Int, order: Int)] = []
        for (order, entry) in entries.enumerated() {
            let foldedTitle = fold(localizedText(entry.title))
            let foldedBaseTitle = fold(entry.baseTitle)
            let foldedSubtitle = fold(localizedText(entry.subtitle))
            let foldedKeywords = entry.keywords.map(fold)
            let combined = ([foldedTitle, foldedBaseTitle, foldedSubtitle] + foldedKeywords).joined(separator: " ")

            guard tokens.allSatisfy({ combined.contains($0) }) else { continue }

            var score = 0
            for token in tokens {
                if foldedTitle.hasPrefix(token) || foldedBaseTitle.hasPrefix(token) {
                    score += 30
                } else if foldedTitle.contains(token) || foldedBaseTitle.contains(token) {
                    score += 20
                } else if foldedKeywords.contains(where: { $0.hasPrefix(token) }) {
                    score += 12
                } else if foldedSubtitle.contains(token) {
                    score += 8
                } else {
                    score += 5
                }
            }
            scored.append((entry, score, order))
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.order < rhs.order
            }
            .map(\.entry)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}
