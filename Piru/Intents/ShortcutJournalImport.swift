import Foundation
import SwiftData

/// Import Into Piru without Piru's screens. A file goes in when nothing about
/// it asks a question only those screens can put: a passphrase, whose
/// journal another person's doses go into, a library substance the file
/// would personalize, a profile already on this device, or a sheet's columns
/// and date order. Any of those refuses the file and names where to import
/// it instead. The import itself is the one Devices & Backup runs.
enum ShortcutJournalImport {
    /// What a file handed to the shortcut is read as.
    enum FileKind: Equatable {
        /// An encrypted Piru backup.
        case sealedBackup
        /// CSV or TSV, for the spreadsheet import.
        case spreadsheet
        /// A Piru, PsychonautWiki or other JSON export, or an encrypted
        /// backup under another name, which is JSON too.
        case json

        /// By the file's extension, then, for a name that says nothing (a
        /// `.txt` from another action, or none), by its first character.
        init(filename: String, data: Data) {
            let pathExtension = filename.lastIndex(of: ".").map { filename[filename.index(after: $0)...].lowercased() }
            switch pathExtension ?? "" {
            case BackupManager.fileExtension: self = .sealedBackup
            case "csv", "tsv", "tab": self = .spreadsheet
            case "json": self = .json
            default: self = Self.startsLikeJSON(data) ? .json : .spreadsheet
            }
        }

        /// The first character past a byte-order mark and white space opens
        /// an object or an array.
        private static func startsLikeJSON(_ data: Data) -> Bool {
            let skipped: Set<UInt8> = [0xEF, 0xBB, 0xBF, 0x20, 0x09, 0x0A, 0x0D]
            guard let first = data.prefix(Limits.sniffedBytes).first(where: { !skipped.contains($0) }) else { return false }
            return first == UInt8(ascii: "{") || first == UInt8(ascii: "[")
        }
    }

    /// An import read, checked and ready to run.
    struct Plan {
        enum Payload {
            /// A decrypted backup or a plain JSON file.
            case journal(Data, sealedWithOwnKey: Bool)
            /// A sheet's rows, converted by the columns Piru inferred.
            case spreadsheet(SpreadsheetConversion)
        }

        let payload: Payload
        let strategy: BackupRestore.Strategy
        /// A replace that reaches the owner's other devices: it turns Journal
        /// Sync off on this device first, as Replace on This Device Only does.
        let turnsSyncOff: Bool
    }

    /// Why the shortcut leaves a file for Piru's own import, or could not
    /// read it.
    enum Failure: Error, Equatable, CustomLocalizedStringResourceConvertible {
        case locked
        case needsPassphrase
        case otherPeople
        case changesLibrary
        case profiles
        case mergeOnly
        /// A replace asked of a profile besides this device's own, whose copy Saved Copies would
        /// not list.
        case replaceOtherProfile
        case notText
        case noColumns
        case sheetNeedsReview
        /// A message already in the user's language.
        case message(String)

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .locked:
                "Unlock Piru to import a file."
            case .needsPassphrase:
                "This backup is sealed with a passphrase. Import it in Piru, under Devices & Backup, to enter it."
            case .otherPeople:
                "This file holds other people's doses. Import it in Piru, under Devices & Backup, to choose whose journal each person's doses go into."
            case .changesLibrary:
                "This file changes how Piru shows library substances or its source priority. Import it in Piru, under Devices & Backup, to review the change first."
            case .profiles:
                "This backup holds profiles that need a choice. Import it in Piru, under Devices & Backup, to choose where each goes."
            case .mergeOnly:
                "Only a Piru backup can replace your journal. Choose Merge to add this file's entries to it."
            case .replaceOtherProfile:
                "A shortcut can replace only this device's own profile. Choose Merge, or replace this profile's journal in Piru, under Devices & Backup."
            case .notText:
                "This file isn't text Piru can read. Export the sheet as CSV and try again."
            case .noColumns:
                "This file has no columns Piru can read. Export the sheet as CSV, with one dose per row."
            case .sheetNeedsReview:
                "Piru can't tell this sheet's columns, date order or decimal mark on its own. Import it in Piru, under Devices & Backup, to check them."
            case let .message(text):
                LocalizedStringResource(stringLiteral: text)
            }
        }
    }

    // MARK: - Reading the file

    /// Reads `data`, a file of `kind`, for an import by `strategy`, or
    /// refuses it.
    static func plan(_ data: Data, kind: FileKind, strategy: BackupRestore.Strategy) async throws -> Plan {
        // Every import resolves substances, and a shortcut can run before Piru has opened.
        await SubstanceStore.loaded()
        switch kind {
        case .sealedBackup:
            return try await sealedPlan(data, strategy: strategy)
        case .spreadsheet:
            guard strategy == .merge else { throw Failure.mergeOnly }
            let rows = try await conversion(of: data)
            return Plan(payload: .spreadsheet(rows), strategy: .merge, turnsSyncOff: false)
        case .json:
            let picked = await BackupFileImport.examineOffMain(data)
            if picked.isSealed { return try await sealedPlan(data, strategy: strategy) }
            return try await plainPlan(picked, strategy: strategy)
        }
    }

    /// Refuses a replace from a file that is no whole journal: only a Piru
    /// export can stand in for the journal the replace deletes.
    static func checkReplace(_ strategy: BackupRestore.Strategy, isPiruNative: Bool) throws {
        guard strategy == .merge || isPiruNative else { throw Failure.mergeOnly }
    }

    /// An encrypted backup this device opens without a passphrase typed: one
    /// sealed with its backup key, or an automatic backup sealed with the
    /// passphrase it keeps.
    private static func sealedPlan(_ envelope: Data, strategy: BackupRestore.Strategy) async throws -> Plan {
        let opened: BackupFileImport.Unlocked
        do {
            opened = try await BackupFileImport.unlock(.init(envelope: envelope, needsPassphrase: false), passphrase: nil)
        } catch BackupCrypto.BackupError.emptyPassphrase {
            throw Failure.needsPassphrase
        }
        // Its payload is a Piru journal, so it may replace.
        return try journalPlan(opened.plaintext, strategy: strategy, sealedWithOwnKey: opened.sealedWithOwnKey)
    }

    /// A plain JSON file. Anyone can write one, so the substances it would
    /// personalize and the source priority it would set are the user's to
    /// accept first, as the import in Devices & Backup asks.
    private static func plainPlan(_ picked: BackupFileImport.Picked, strategy: BackupRestore.Strategy) async throws -> Plan {
        if picked.people != nil { throw Failure.otherPeople }
        if strategy == .replace, !picked.isPiruNative {
            // A file that does not read at all says so, rather than that it only merges.
            let data = picked.data
            do {
                try await offMain { _ = try DataExportImport.classify(data) }
            } catch {
                throw Failure.message(DataExportImport.importErrorMessage(for: error))
            }
        }
        try checkReplace(strategy, isPiruNative: picked.isPiruNative)
        let personalizes = !DataExportImport.librarySubstances(personalizedBy: picked.customs).isEmpty
        let setsSources = DataExportImport.sourcePriority(changedBy: picked.table, mayReplace: strategy == .replace)
        if personalizes || setsSources { throw Failure.changesLibrary }
        return try journalPlan(picked.data, strategy: strategy, sealedWithOwnKey: false)
    }

    /// A Piru journal, once no profile in it needs a choice.
    private static func journalPlan(_ plaintext: Data, strategy: BackupRestore.Strategy, sealedWithOwnKey: Bool) throws -> Plan {
        guard BackupRestore.profileConflicts(in: plaintext).isEmpty else { throw Failure.profiles }
        return Plan(
            payload: .journal(plaintext, sealedWithOwnKey: sealedWithOwnKey),
            strategy: strategy,
            turnsSyncOff: strategy == .replace && BackupRestore.replaceReachesOtherDevices(of: plaintext),
        )
    }

    /// Whether `plan`'s replace reaches the owner's other devices as things
    /// stand now, to check against what the person confirmed.
    static func turnsSyncOff(_ plan: Plan) -> Bool {
        guard plan.strategy == .replace, case let .journal(plaintext, _) = plan.payload else { return false }
        return BackupRestore.replaceReachesOtherDevices(of: plaintext)
    }

    /// The sheet's rows by the columns, date order and decimal mark Piru
    /// infers, when it can infer each one without asking.
    private static func conversion(of data: Data) async throws -> SpreadsheetConversion {
        guard let table = await offMain({ DelimitedText.read(data) }) else { throw Failure.notText }
        guard !table.records.isEmpty, table.columnCount >= 2 else { throw Failure.noColumns }
        let analysis = await SpreadsheetInference.analyzeOffMain(table, resolver: SpreadsheetSubstanceMatch.library)
        let mapping = analysis.suggestedMapping
        guard mapping.column(for: .date) != nil, mapping.column(for: .substance) != nil,
              !analysis.dateOrderIsAmbiguous(mapping), analysis.dateOrderConflict(mapping) == nil,
              analysis.ambiguousNumberSample(mapping) == nil
        else { throw Failure.sheetNeedsReview }
        return SpreadsheetConverter.convert(analysis, mapping: mapping, resolver: SpreadsheetSubstanceMatch.library)
    }

    // MARK: - Importing

    /// Runs `plan` into the journal `context` holds and answers with what it
    /// added.
    static func run(_ plan: Plan, context: ModelContext) async throws -> String {
        switch plan.payload {
        case let .spreadsheet(conversion):
            let outcome = try DataExportImport.importSpreadsheet(conversion.drafts, context: context)
            return report(entries: outcome.imported, alreadyInJournal: outcome.duplicates, skipped: conversion.skipped.count)
        case let .journal(plaintext, sealedWithOwnKey):
            let summary: ImportSummary?
            do {
                summary = try await BackupRestore.restoreWithSummary(
                    plaintext: plaintext, strategy: plan.strategy, context: context, turningSyncOff: plan.turnsSyncOff,
                    sealedWithOwnKey: sealedWithOwnKey,
                )
            } catch {
                throw Failure.message(DataExportImport.importErrorMessage(for: error))
            }
            guard let summary else { throw Failure.profiles }
            if plan.turnsSyncOff {
                await SyncDevicesModel.shared.load()
                await SyncPeopleModel.shared.load()
            }
            DataExportImport.refreshLiveStores(container: context.container)
            return report(for: summary)
        }
    }

    // MARK: - The answer

    /// "Imported 42 entries, 3 already in your journal." Custom substances
    /// and scheduled meds are counted only when the file brought nothing else.
    static func report(for summary: ImportSummary) -> String {
        let entries = summary.dosesImported + summary.notesImported
        let others = [
            summary.customSubstancesImported > 0
                ? String(inflecting: "^[\(summary.customSubstancesImported) custom substance](inflect: true)") : nil,
            summary.dailyMedsImported > 0
                ? String(inflecting: "^[\(summary.dailyMedsImported) scheduled med](inflect: true)") : nil,
        ].compactMap(\.self)
        guard entries == 0, summary.duplicatesSkipped == 0, !others.isEmpty else {
            return report(entries: entries, alreadyInJournal: summary.duplicatesSkipped, skipped: summary.invalidSkipped)
        }
        return String(localized: "Imported \(others.joined(separator: ", ")).")
    }

    /// The answer from counts: entries added, entries the journal already
    /// held, and rows or entries that could not be read.
    static func report(entries: Int, alreadyInJournal: Int, skipped: Int) -> String {
        var sentences: [String] = []
        if entries > 0, alreadyInJournal > 0 {
            sentences.append(String(inflecting: "Imported ^[\(entries) entry](inflect: true), \(alreadyInJournal) already in your journal."))
        } else if entries > 0 {
            sentences.append(String(inflecting: "Imported ^[\(entries) entry](inflect: true)."))
        } else if alreadyInJournal > 0 {
            sentences.append(String(inflecting: "No new entries imported. ^[\(alreadyInJournal) duplicate dose](inflect: true) already in your journal."))
        } else {
            sentences.append(String(localized: "No new entries found in this file."))
        }
        if skipped > 0 {
            sentences.append(String(inflecting: "Skipped ^[\(skipped) entry](inflect: true) Piru couldn't read."))
        }
        return sentences.joined(separator: " ")
    }

    private enum Limits {
        /// How far into a nameless file its first character is looked for.
        static let sniffedBytes = 4_096
    }
}
