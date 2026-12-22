import SwiftUI

/// The switch that makes a medication reminder read "Time for your dose".
/// Settings and the first run's reminder preview show the same one.
struct HideReminderNamesToggle<Label: View>: View {
    @State private var privacy = PrivacyStore.shared
    @ViewBuilder let label: Label

    var body: some View {
        Toggle(isOn: Binding(
            get: { privacy.hidesReminderNames || privacy.hidesDetails },
            set: { privacy.setHidesReminderNames($0) },
        )) { label }
            .tint(Theme.accent)
            // Hide Details already leaves the name out.
            .disabled(privacy.hidesDetails)
    }
}
