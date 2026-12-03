import SwiftUI

extension View {
    /// Asks, once `overrides` is set, whether a plain file may show its own
    /// data in place of the library's for the substances it names, and set
    /// the source priority. Hands the file to `onImport` when the user agrees
    /// and clears `overrides` either way.
    func libraryOverridesAlert(
        for overrides: Binding<BackupFileImport.LibraryOverrides?>,
        onImport: @escaping (BackupFileImport.LibraryOverrides) -> Void,
    ) -> some View {
        modifier(LibraryOverridesAlert(overrides: overrides, onImport: onImport))
    }
}

private struct LibraryOverridesAlert: ViewModifier {
    @Binding var overrides: BackupFileImport.LibraryOverrides?
    let onImport: (BackupFileImport.LibraryOverrides) -> Void

    func body(content: Content) -> some View {
        content.alert("Import This File?", isPresented: askingBinding, presenting: overrides) { overrides in
            Button("Import") { onImport(overrides) }
            Button("Cancel", role: .cancel) {}
        } message: { overrides in
            Text(message(for: overrides))
        }
    }

    /// One paragraph for each thing the file would change.
    private func message(for overrides: BackupFileImport.LibraryOverrides) -> String {
        var paragraphs: [String] = []
        if !overrides.substances.isEmpty {
            paragraphs.append(String(localized: "This file has its own name, doses, duration or half-life for \(overrides.substances.formatted(.list(type: .and))). Piru will show those in place of the library's."))
        }
        if overrides.changesSourcePriority {
            paragraphs.append(String(localized: "This file sets its own source priority. The doses, durations, classes and interactions Piru shows can change with it."))
        }
        return paragraphs.joined(separator: "\n\n")
    }

    private var askingBinding: Binding<Bool> {
        Binding(get: { overrides != nil }, set: { if !$0 { overrides = nil } })
    }
}
