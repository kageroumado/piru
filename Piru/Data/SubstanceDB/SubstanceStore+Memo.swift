import Foundation

/// Values ``SubstanceStore`` reads from the bundled database, or derives from it, that hold still
/// until one of their inputs changes. A value that reads a setting keeps the setting's value beside
/// it and is rebuilt when that differs.
final class SubstanceStoreMemo {
    /// The last ``SubstanceStore/dataSignature`` and every setting it was built from.
    var dataSignature: (inputs: DataSignatureInputs, value: String)?

    /// What ``SubstanceStore/dataSignature`` reads besides the database file.
    struct DataSignatureInputs: Equatable {
        let sourceOrder: [String]
        let language: ContentLanguage
        let englishNames: Bool
        let brands: Bool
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
