import SwiftUI

extension Image {
    /// Piru Pro's mark: Piru's capsule with the heart cut out of its top half.
    /// Drawn by `design-system/icons/piru_pro_symbol.py`.
    nonisolated static let piruProSymbol = "piru.pro"

    /// An SF Symbol, or one of Piru's own symbols in the asset catalog, whose
    /// names start with `piru.`.
    init(symbol name: String) {
        if name.hasPrefix("piru.") {
            self.init(name)
        } else {
            self.init(systemName: name)
        }
    }
}
