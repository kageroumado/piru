import SwiftUI

/// The session's Recovery section: fold-open category rows scoped to the
/// substance categories in *this* session, plus a link into the full guide.
/// Uses a single button-backed fold rather than `DisclosureGroup` so VoiceOver
/// and UI inspection see one named row without a duplicate unlabeled chevron
/// button.
struct SessionRecoverySection: View {
    let categories: [SubstanceCategory]

    var body: some View {
        Section("Recovery Tips") {
            ForEach(categories, id: \.self) { category in
                SessionRecoveryRow(category: category)
            }
            RouteLink(PushRoute.comedownGuide) {
                // Matches the category rows above: a 24pt leading icon column and
                // the same body font, tinted to read as the "see everything" link.
                HStack(spacing: Spacing.lg) {
                    Image(systemName: "heart.text.clipboard")
                        .foregroundStyle(Theme.accent)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    Text("All recovery tips")
                        .font(.body)
                        .foregroundStyle(Theme.accent)
                }
            }
            .accessibilityIdentifier("session.recovery.allTips")
        }
    }
}

private struct SessionRecoveryRow: View {
    let category: SubstanceCategory
    @State private var isExpanded = false

    var body: some View {
        Button {
            withAnimation(.snappy) { isExpanded.toggle() }
        } label: {
            HStack(spacing: Spacing.lg) {
                Image(systemName: category.icon)
                    .foregroundStyle(category.labelColor)
                    .accessibilityHidden(true)
                    .frame(width: 24)
                Text(category.displayName)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("session.recovery.\(category.rawValue)")
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))

        if isExpanded {
            let guide = ComedownGuide.guide(for: category)
            VStack(alignment: .leading, spacing: Spacing.xl) {
                tipGroup("What's happening", items: guide.whatsHappening)
                tipGroup("Right now", items: guide.rightNow)
                tipGroup("Over the next hours", items: guide.nextHours)
                tipGroup("What to avoid", items: guide.avoid)
            }
            .font(.caption)
            .padding(.vertical, Spacing.md)
        }
    }

    private func tipGroup(_ title: LocalizedStringResource, items: [LocalizedStringResource]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: Spacing.sm) {
                    Text("\u{2022}")
                        .foregroundStyle(Theme.secondaryLabel)
                        .accessibilityHidden(true)
                    Text(item)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
