import Foundation
import os

/// Where the agent stores keep their files, and how those files are read and
/// written.
///
/// Each journal lens has a folder of its own, named by the id of the profile
/// that owns that lens, inside the App Group container's device-only folder:
/// `ThisDeviceOnly/Agent/<owner id>/`. That folder is left out of device
/// backups, is no part of sync, an export or a sealed backup, and is where the
/// decoy journal's own profile is already recorded, so a grant made in either
/// lens adds nothing a backup or the other lens could read. Nothing is kept in
/// UserDefaults.
nonisolated enum AgentFiles {
    static let folderName = "Agent"

    /// Every lens's agent folder in `container`.
    static func root(in container: URL = ProfileRegistry.containerURL) -> URL {
        ProfileRegistry.deviceOnlyFolder(in: container).appendingPathComponent(folderName, isDirectory: true)
    }

    /// The folder of the lens owned by profile `owner`.
    static func folder(forOwner owner: UUID, in container: URL = ProfileRegistry.containerURL) -> URL {
        root(in: container).appendingPathComponent(owner.uuidString, isDirectory: true)
    }

    /// The folder of `lens`, or `nil` when that lens has no journal on this
    /// device. Read from the registry on disk, so it answers for the lens that
    /// is hidden as well as the one that shows.
    static func folder(for lens: JournalLens, in container: URL = ProfileRegistry.containerURL) -> URL? {
        switch lens {
        case .real:
            return folder(forOwner: ProfileRegistry.ownerID(in: container), in: container)
        case .decoy:
            guard let decoy = ProfileRegistry.loadAll(from: container).first(where: \.isDecoy) else { return nil }
            return folder(forOwner: decoy.id, in: container)
        }
    }

    /// Delete what the agent stores kept for the lens owned by `owner`: the
    /// journal it belonged to is gone.
    static func forget(owner: UUID, in container: URL = ProfileRegistry.containerURL) {
        let folder = folder(forOwner: owner, in: container)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            Logger.agent.error("Could not remove an agent folder: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Reading and writing

    /// What reading a file came to.
    enum Loaded<Value> {
        /// There is no such file.
        case missing
        case value(Value)
        /// The file is there and could not be read or decoded.
        case unreadable
    }

    /// `file` decoded as `type`, telling a file that is not there from one
    /// that is there and cannot be read.
    static func load<Value: Decodable>(_ type: Value.Type, from file: URL) -> Loaded<Value> {
        guard FileManager.default.fileExists(atPath: file.path) else { return .missing }
        do {
            return try .value(decoder().decode(type, from: Data(contentsOf: file)))
        } catch {
            // The kind of failure alone: a decoding error's description can quote the file.
            Logger.agent.error("An agent file could not be read: \(error is DecodingError ? "undecodable" : "unreadable", privacy: .public)")
            return .unreadable
        }
    }

    /// Write `value` whole, sealed with the journal when Seal When Locked is on.
    @discardableResult
    static func write(_ value: some Encodable, to file: URL) -> Bool {
        do {
            try prepare(file)
            try encoder().encode(value).write(to: file, options: writingOptions())
            return true
        } catch {
            Logger.agent.error("Could not write an agent file: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// The rows of a file that holds one JSON value per line. A line that does
    /// not decode is skipped.
    static func readLines<Row: Decodable>(_ type: Row.Type, from file: URL) -> [Row] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = decoder()
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(type, from: Data($0)) }
    }

    /// Replace a line file with `rows`.
    @discardableResult
    static func writeLines(_ rows: [some Encodable], to file: URL) -> Bool {
        do {
            try prepare(file)
            let encoder = encoder()
            var data = Data()
            for row in rows {
                try data.append(encoder.encode(row))
                data.append(UInt8(ascii: "\n"))
            }
            try data.write(to: file, options: writingOptions())
            return true
        } catch {
            Logger.agent.error("Could not write an agent file: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Add one row to the end of a line file, making the file when it is missing.
    @discardableResult
    static func appendLine(_ row: some Encodable, to file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return writeLines([row], to: file) }
        do {
            var data = try encoder().encode(row)
            data.append(UInt8(ascii: "\n"))
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            return true
        } catch {
            Logger.agent.error("Could not append to an agent file: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private static func prepare(_ file: URL) throws {
        let folder = file.deletingLastPathComponent()
        // The exclusion flag sits on the device-only folder itself; a folder
        // made under it inherits being left out.
        try ProfileRegistry.prepareDeviceOnlyFolder(for: folder.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private static func writingOptions() -> Data.WritingOptions {
        StoreSeal.writingOptions(sealed: PrivacySettings.sealsWhenLocked())
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}
