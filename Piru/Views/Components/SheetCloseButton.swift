import SwiftUI

/// A sheet's ✕. With something to lose (`discardTitle` set) it asks first:
/// the destructive discard comes up in a confirmation dialog anchored to the
/// button, which opens below the toolbar and leaves the sheet's title clear.
/// Never a Menu here: it opens beside the button as a capsule over the title.
struct SheetCloseButton: View {
    let discardTitle: LocalizedStringKey?
    var accessibilityLabel: LocalizedStringKey = "Close"
    let onClose: () -> Void

    @State private var confirmingDiscard = false

    var body: some View {
        Button {
            if discardTitle == nil {
                onClose()
            } else {
                confirmingDiscard = true
            }
        } label: {
            Image(systemName: "xmark")
        }
        .accessibilityLabel(Text(accessibilityLabel))
        .confirmationDialog(Text(discardTitle ?? accessibilityLabel), isPresented: $confirmingDiscard, titleVisibility: .hidden) {
            if let discardTitle {
                Button(discardTitle, role: .destructive, action: onClose)
            }
        }
    }
}
