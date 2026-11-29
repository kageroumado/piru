import SwiftUI

/// A switch whose change asks for something before it takes effect: a
/// passcode, a confirmation.
///
/// The switch moves when it is tapped and the setting moves only if the
/// question is answered, so the two can disagree while the question is open.
/// A `Toggle` bound straight to the setting keeps the position it was tapped
/// into after a cancel, and the next tap then asks for the opposite change.
/// This one shows its own position and returns to the setting's whenever the
/// setting changes or the question closes.
struct AskingToggle<Label: View>: View {
    /// The setting as it stands.
    let isOn: Bool
    /// The question the last tap raised is still open.
    let isAsking: Bool
    /// The switch was tapped into this position.
    let change: (Bool) -> Void
    @ViewBuilder var label: Label

    @State private var shown = false

    var body: some View {
        Toggle(isOn: Binding(
            get: { shown },
            set: { position in
                shown = position
                change(position)
            },
        )) {
            label
        }
        .tint(Theme.accent)
        .onChange(of: isOn, initial: true) { _, setting in shown = setting }
        .onChange(of: isAsking) { _, asking in
            if !asking { shown = isOn }
        }
    }
}
