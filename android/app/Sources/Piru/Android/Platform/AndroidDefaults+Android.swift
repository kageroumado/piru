import Foundation

// The keys only the Android app reads. Android keeps the app-group suite in `.standard`
// too (`substitutions.txt`, the app-group rule).

// MARK: - Launch

nonisolated extension DefaultsKey {
    /// Set as a process starts and cleared once its launch passes finish; still set at the
    /// next start means that launch died early (`CrashedTabRecovery`).
    static var crashedTabLaunchUnsettled: DefaultsKey<Bool> {
        .init("CrashedTabRecovery.launchUnsettled", default: false)
    }

    /// Whether the Support Piru sheet has shown, followed or closed; it shows once.
    static var supportPromptShown: DefaultsKey<Bool> {
        .init("supportPromptShown", default: false)
    }
}

// MARK: - Update check

nonisolated extension DefaultsKey {
    /// Settings ▸ Check for Updates: whether the app asks GitHub for the newest release.
    static var appUpdateCheckEnabled: DefaultsKey<Bool> {
        .init("appUpdate.checkEnabled", default: true)
    }

    /// When the app last asked GitHub, in seconds since 1970; 0 before the first ask.
    static var appUpdateLastChecked: DefaultsKey<Double> {
        .init("appUpdate.lastChecked", default: 0)
    }

    /// The tag of the newest Android release GitHub listed.
    static var appUpdateLatestTag: DefaultsKey<String?> {
        .init("appUpdate.latestTag", default: nil)
    }

    /// The release page of ``appUpdateLatestTag``.
    static var appUpdateLatestPage: DefaultsKey<String?> {
        .init("appUpdate.latestPage", default: nil)
    }

    /// The release whose launch sheet has shown, so each version announces itself once.
    static var appUpdateAnnouncedTag: DefaultsKey<String?> {
        .init("appUpdate.announcedTag", default: nil)
    }

    /// `-piruInstalledVersion 1.2` makes a debug build compare releases against that version,
    /// to see the sheet and the row on a current build.
    static var debugInstalledVersion: DefaultsKey<String?> {
        .init("piruInstalledVersion", default: nil)
    }
}

// MARK: - Folder backup

nonisolated extension DefaultsKey {
    /// The revision of the snapshot the backup folder holds, read by `BackupRevisionGate`.
    static var backupFolderWrittenRevision: DefaultsKey<String?> {
        .init("backup.folder.writtenRevision", default: nil, in: .appGroup)
    }
}

nonisolated extension ChoiceKey {
    /// The tree URI of the folder backups go into, kept once per journal; absent while folder
    /// backup is off.
    static var backupFolderURI: ChoiceKey<String?> {
        .init("backup.folder.uri", default: nil)
    }
}
