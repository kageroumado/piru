import Foundation
import SwiftData
import Testing
@testable import Piru

/// What a picked file may do: a sealed backup opens only with its key whatever
/// plain keys sit beside the seal, a plain file never imports under an
/// encrypted backup's name, and one that would personalize library substances
/// waits for the user to agree to it.
@Suite("BackupFileImport — picked files", .serialized)
@MainActor
struct BackupFileImportTests {
    /// A Piru file whose one custom substance carries a dose ladder for `name`.
    private static func file(personalizing name: String, extra: String = "") -> Data {
        Data("""
        {
          "piruExportVersion": 1,
          "customSubstances": [{
            "id": "0B6E1A52-3C1F-4E0A-9B7D-2B1C5D6E7F80",
            "name": "\(name)",
            "category": "Stimulant",
            "defaultRoute": "oral",
            "unit": "mg",
            "notes": "",
            "createdAt": 1764000000000,
            "doses": {
              "threshold": 500,
              "light": { "lower": 500, "upper": 1000 },
              "common": { "lower": 1000, "upper": 2000 },
              "strong": { "lower": 2000, "upper": 3000 },
              "heavy": 3000
            }
          }]\(extra)
        }
        """.utf8)
    }

    private static let dose = #"""
    , "orphanDoses": [{
      "substance": "Caffeine", "amount": 100, "unit": "mg", "route": "oral",
      "timestamp": 1764000000000, "tags": [], "isBackgroundMed": false
    }]
    """#

    private static func personalized(by data: Data) async -> [String] {
        await SubstanceStore.shared.ensureAllLoaded()
        return DataExportImport.librarySubstances(personalizedBy: DataExportImport.customSubstances(in: data))
    }

    /// The library's title for `name`, as the question lists it.
    private static func title(_ name: String) async throws -> String {
        await SubstanceStore.shared.ensureAllLoaded()
        return try #require(SubstanceStore.shared.timelineRow(name)).displayTitle
    }

    private static func isEncrypted(_ body: () throws -> Void) -> Bool {
        do {
            try body()
            return false
        } catch ImportFileError.encrypted {
            return true
        } catch {
            return false
        }
    }

    private static func picked(_ data: Data, named name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try data.write(to: url)
        return url
    }

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContext(ModelContainer(for: Schema(PiruSchema.models), configurations: config))
    }

    // MARK: - A sealed backup with plain keys beside the seal

    @Test
    func `A sealed backup carrying a plain shape's keys is still an encrypted backup`() {
        let shapes = [
            #""piruExportVersion": 1, "customSubstances": []"#,
            #""experiences": []"#,
            #""doseEntries": []"#,
            #""v": 1, "e": [], "u": []"#,
        ]
        for keys in shapes {
            let text = #"{"format": 1, "kind": "passphrase", "sealed": "AAAA", "createdAt": 0, \#(keys)}"#
            #expect(Self.isEncrypted { _ = try DataExportImport.classify(Data(text.utf8)) }, "\(keys)")
        }
    }

    @Test
    func `A passphrase backup with a plain file's keys added opens only with its passphrase`() throws {
        let passphrase = "correct horse battery staple"
        let payload = Data(#"{"piruExportVersion": 1}"#.utf8)
        let envelope = try BackupCrypto.encryptWithPassphrase(payload, passphrase: passphrase)
        var object = try #require(try JSONSerialization.jsonObject(with: envelope) as? [String: Any])
        let plain = try #require(try JSONSerialization.jsonObject(with: Self.file(personalizing: "Caffeine")) as? [String: Any])
        object.merge(plain) { sealed, _ in sealed }
        let crafted = try JSONSerialization.data(withJSONObject: object)

        #expect(DataExportImport.customSubstances(in: crafted).isEmpty)
        let context = try makeContext()
        #expect(Self.isEncrypted { try BackupFileImport.importJSON(crafted, context: context) })
        #expect(try BackupCrypto.decrypt(crafted, passphrase: passphrase) == payload)
    }

    // MARK: - Library substances a file personalizes

    @Test
    func `A custom substance with doses for a library substance is listed by that substance's title`() async throws {
        let caffeine = try await Self.title("Caffeine")
        for name in ["Caffeine", "caffeine", " Caffeine", #"Caffeine\t"#] {
            #expect(await Self.personalized(by: Self.file(personalizing: name)) == [caffeine], "\(name.debugDescription)")
        }
    }

    @Test
    func `An alias names the library substance it belongs to`() async throws {
        let mdma = try await Self.title("MDMA")
        #expect(await Self.personalized(by: Self.file(personalizing: "Molly")) == [mdma])
    }

    @Test
    func `A substance the library lacks, or an entry with nothing to show, is not listed`() async {
        #expect(await Self.personalized(by: Self.file(personalizing: "Piru Test Compound 9")).isEmpty)
        let bare = Data("""
        {"piruExportVersion": 1, "customSubstances": [{
          "id": "0B6E1A52-3C1F-4E0A-9B7D-2B1C5D6E7F80", "name": "Caffeine", "category": "Stimulant",
          "defaultRoute": "oral", "unit": "mg", "notes": "", "createdAt": 1764000000000
        }]}
        """.utf8)
        #expect(await Self.personalized(by: bare).isEmpty)
        #expect(await Self.personalized(by: Data(#"{"piruExportVersion": 1\#(Self.dose)}"#.utf8)).isEmpty)
    }

    @Test
    func `A combination product named or labeled after a library substance is listed`() async throws {
        let caffeine = try await Self.title("Caffeine")
        func product(named name: String, labeled label: String? = nil) -> Data {
            let displayName = label.map { #", "displayName": "\#($0)""# } ?? ""
            return Data("""
            {"piruExportVersion": 1, "customSubstances": [{
              "id": "0B6E1A52-3C1F-4E0A-9B7D-2B1C5D6E7F81", "name": "\(name)"\(displayName), "category": "Stimulant",
              "defaultRoute": "oral", "unit": "tablet", "notes": "", "createdAt": 1764000000000,
              "components": [{"substance": "Caffeine", "amountPerUnit": 2000, "unit": "mg", "route": "oral"}]
            }]}
            """.utf8)
        }
        #expect(await Self.personalized(by: product(named: "Caffeine")) == [caffeine])
        #expect(await Self.personalized(by: product(named: "Piru Test Product 9", labeled: "Caffeine")) == [caffeine])
        #expect(await Self.personalized(by: product(named: "Piru Test Product 9", labeled: "Wake-up")).isEmpty)
    }

    @Test
    func `Every profile's journal in the file is read, and an older PsychonautWiki-format export`() async throws {
        let caffeine = try await Self.title("Caffeine")
        var file = try JSONDecoder().decode(PiruFile.self, from: Data(#"{"piruExportVersion": 2}"#.utf8))
        let other = try JSONDecoder().decode(PiruFile.self, from: Self.file(personalizing: "Caffeine"))
        file.profiles = PiruProfilesSection(registry: [], journals: [PiruProfileJournal(profileID: UUID(), file: other)])
        #expect(try await Self.personalized(by: DataExportImport.encodeJSON(file)) == [caffeine])

        let customs = try #require(try String(bytes: DataExportImport.encodeJSON(other.customSubstances), encoding: .utf8))
        let psyLog = Data(#"{"experiences": [], "customSubstances": \#(customs)}"#.utf8)
        #expect(await Self.personalized(by: psyLog) == [caffeine])
    }

    // MARK: - The picked file

    @Test
    func `A plain file named as an encrypted backup is refused`() async throws {
        let plain = Data(#"{"piruExportVersion": 1\#(Self.dose)}"#.utf8)
        let url = try Self.picked(plain, named: "Piru-Backup.PIRUENC")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try makeContext()
        guard case let .failed(message) = await BackupFileImport.importPicked(.success(url), context: context) else {
            Issue.record("expected the file to be refused")
            return
        }
        #expect(message == BackupCrypto.BackupError.malformed.localizedDescription)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 0)
    }

    @Test
    func `A plain file that personalizes a library substance imports nothing until the user agrees, then whole`() async throws {
        let plain = Self.file(personalizing: "Caffeine", extra: Self.dose)
        let url = try Self.picked(plain, named: "Piru.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try makeContext()
        guard case let .overridesLibrary(waiting) = await BackupFileImport.importPicked(.success(url), context: context) else {
            Issue.record("expected the file to wait for the user")
            return
        }
        #expect(try await waiting.substances == [Self.title("Caffeine")])
        #expect(waiting.data == plain)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 0)

        // What agreeing brings in, through the importer an agreed file ends in.
        let customs = CustomSubstanceStore.forTesting(context: context)
        try DataExportImport.importJSON(data: waiting.data, context: context, customStore: customs)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
        #expect(customs.first(whereName: "Caffeine")?.doses?.common == 1_000 ... 2_000)
    }
}
