import SwiftUI

/// One labeled cell in the Info / Chemistry two-column grids. Only the value
/// is selectable (long-press to select and copy), so a long-press never grabs
/// the neighboring cell's value. Shared by the Info and Chemistry disclosures.
struct GridCell: View {
    let label: LocalizedStringResource
    let value: String
    var mono = false
    /// The value is a molecular formula as the catalog writes it, for
    /// `ChemicalFormula.text` to set.
    var formula = false

    init(_ label: LocalizedStringResource, _ value: String, mono: Bool = false, formula: Bool = false) {
        self.label = label
        self.value = value
        self.mono = mono
        self.formula = formula
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .textCase(.uppercase)
            (formula ? ChemicalFormula.text(value, style: .subheadline) : Text(value).font(mono ? .footnote.monospaced() : .subheadline))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
