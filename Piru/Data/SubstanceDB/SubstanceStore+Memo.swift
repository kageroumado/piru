import Foundation

/// Values ``SubstanceStore`` reads from the bundled database, or derives from it, that hold still
/// until one of their inputs changes. The bundled file is read-only for the life of the process, so a
/// fact of the file alone is read once and never dropped. A value ranked by source priority is dropped
/// by ``dropSourceRanked()``, which the store calls whenever it reloads its source order (a reorder, a
/// toggle, a restore, a language switch). A value that reads a setting keeps the setting's value
/// beside it and is rebuilt when that differs.
final class SubstanceStoreMemo {
    /// `substance_flags` flag → the substance ids carrying it. A fact of the file.
    var flaggedIDs: [String: Set<Int64>] = [:]

    /// The canonical names of the `class_representatives` rows. A fact of the file.
    var classRepresentativeNames: [String]?

    /// Substance id → its dose.wiki slug, `.some(nil)` for a substance with none. A fact of the file.
    var dosewikiSlugs: [Int64: String?] = [:]

    /// Lowercased substance name → the enzymes whose modulation changes its exposure
    /// (``MetabolicModulation/clearanceEnzymes(forSubstanceName:metabolism:store:)``). Ranked by source
    /// priority through the `metabolism` rows.
    var clearanceEnzymes: [String: Set<MetabolicModulation.Enzyme>] = [:]

    /// Logged name → its parameters as the off-main batch resolves them
    /// (``SubstanceStore/pharmacologyParametersBatchOffMain(forNames:)``). Ranked by source priority.
    var pharmacologyBatch: [String: PharmacologyParameters] = [:]

    /// Moves with every ``dropSourceRanked()``, so an off-main read that began before it holds
    /// nothing it read.
    private(set) var sourceRankedGeneration = 0

    /// The search keys over the batch projection (``SubstanceStore/searchIndex()``), and the build of
    /// them in flight. Dropped with the projection.
    var searchIndex: SubstanceSearchIndex?
    var searchIndexBuild: Task<SubstanceSearchIndex, Never>?

    /// The last ``SubstanceStore/dataSignature`` and every setting it was built from.
    var dataSignature: (inputs: DataSignatureInputs, value: String)?

    /// What ``SubstanceStore/dataSignature`` reads besides the database file.
    struct DataSignatureInputs: Equatable {
        let sourceOrder: [String]
        let language: ContentLanguage
        let englishNames: Bool
        let brands: Bool
    }

    /// Drops every value ranked by source priority.
    func dropSourceRanked() {
        clearanceEnzymes.removeAll(keepingCapacity: true)
        pharmacologyBatch.removeAll(keepingCapacity: true)
        sourceRankedGeneration &+= 1
        dropBatchDerived()
    }

    /// Drops every value built from the batch projection, which the store calls whenever it replaces
    /// the projection.
    func dropBatchDerived() {
        searchIndex = nil
        searchIndexBuild = nil
    }
}

extension SubstanceStore {
    /// Identity of the data every resolution reads: the substance database
    /// file in use (path, size, modification date), the enabled source order,
    /// the language titles and text resolve in, whether titles keep their
    /// English names, and whether a title is its local brand
    /// (``LibraryMode/medical``). Anything that keeps resolved values keys on
    /// this, so a database update, a source reorder, a language switch, a name
    /// setting or a Library Mode switch misses instead of serving stale rows.
    var dataSignature: String {
        let inputs = SubstanceStoreMemo.DataSignatureInputs(
            sourceOrder: enabledSourceOrder,
            language: ContentLanguage.current,
            englishNames: LocalizedSubstanceName.usesEnglishNames,
            brands: LocalBrandName.isActive,
        )
        if let held = memo.dataSignature, held.inputs == inputs { return held.value }
        let names = inputs.englishNames ? "en-names" : "local-names"
        let brands = inputs.brands ? "brands" : "generics"
        let value = "\(Self.databaseFileIdentity)|\(inputs.sourceOrder.joined(separator: ","))|\(inputs.language.rawValue)|\(names)|\(brands)"
        memo.dataSignature = (inputs, value)
        return value
    }

    /// The bundled database's name, size and modification date. The app bundle is read-only, so
    /// they are read once per process.
    private static let databaseFileIdentity: String = {
        let url = bundledSubstancesDBURL()
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        return "\(url.lastPathComponent)|\(size)|\(modified)"
    }()
}
