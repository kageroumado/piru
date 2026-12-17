import SwiftData
import SwiftUI

/// The Journal's "Is your current session with…?" (``TogetherQuestion``), as
/// ``TogetherQuestion/Current`` holds it.
struct TogetherQuestionBanner: View {
    @Environment(\.profileDirectory) private var directory
    @Environment(\.modelContext) private var modelContext
    @State private var error: String?

    var body: some View {
        if let ask = TogetherQuestion.Current.shared.ask {
            content(ask)
                .alert("Couldn't Add", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(verbatim: error ?? "")
                }
        }
    }

    private func content(_ ask: TogetherQuestion.Ask) -> some View {
        HStack(spacing: Spacing.lg) {
            ProfileAvatarView(ask.person.profile, diameter: 28)
                .accessibilityHidden(true)
            Text("Is your current session with \(ask.person.profile.name)?")
                .multilineTextAlignment(.leading)
            Spacer(minLength: Spacing.md)
            Button("No") {
                TogetherQuestion.decline(ask)
                withAnimation(.smooth(duration: 0.25)) { TogetherQuestion.Current.shared.answered() }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.secondaryLabel)
            Button("Yes") {
                do {
                    try TogetherQuestion.accept(ask, in: modelContext, directory: directory)
                    withAnimation(.smooth(duration: 0.25)) { TogetherQuestion.Current.shared.answered() }
                } catch {
                    self.error = error.localizedDescription
                }
            }
            .buttonStyle(.borderless)
            .fontWeight(.semibold)
            .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.md)
        .themeCard()
    }
}
