import SwiftUI

extension View {
    /// Asks, once `overrides` is set, whether a plain file may show its own
    /// data in place of the library's for the substances it names. Hands the
    /// file to `onImport` when the user agrees and clears `overrides` either way.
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
            Text("This file has its own name, doses, duration or half-life for \(overrides.substances.formatted(.list(type: .and))). Piru will show those in place of the library's.")
        }
    }

    private var askingBinding: Binding<Bool> {
        Binding(get: { overrides != nil }, set: { if !$0 { overrides = nil } })
    }
}
